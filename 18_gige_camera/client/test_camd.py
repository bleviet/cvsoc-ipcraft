#!/usr/bin/env python3
"""camd protocol tests in --sim mode, on 127.0.0.1 (no board, no Aravis).

Covers discovery, the GenICam XML and its register map, control-channel
privilege, heartbeat expiry, parameter validation, and GVSP streaming checked
pixel-for-pixel against the test-pattern model. Run via `make test`.
"""

import os
import pathlib
import re
import shutil
import socket
import struct
import subprocess
import tempfile
import time
import unittest
import xml.etree.ElementTree as ET

import camera_files
import color_table
import firmware
import genicam
import gev
import viewer
from golden import tpg_model

PROJECT = pathlib.Path(__file__).resolve().parent.parent
CAMD = PROJECT / "build" / "host" / "camd"
XML_FILE = PROJECT / "build" / "host" / "camd_genicam.xml"      # with the FPGA cores
CAMERA_H = PROJECT / "software" / "camd" / "camera.h"
PORT = 39561
SENSOR_W, SENSOR_H = 640, 480
NS = "{http://www.genicam.org/GenApi/Version_1_1}"


class CamdTest(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        cls.proc = subprocess.Popen(
            [str(CAMD), "--sim", "-p", str(PORT), "-W", str(SENSOR_W), "-H", str(SENSOR_H)],
            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        line = cls.proc.stderr.readline()
        if "GVCP on UDP" not in line:
            cls.proc.kill()
            raise RuntimeError(f"camd did not start: {line!r}")

    @classmethod
    def tearDownClass(cls):
        cls.proc.terminate()
        cls.proc.wait(timeout=5)

    def setUp(self):
        self.cam = gev.Gvcp("127.0.0.1", PORT)
        self.cam.take_control()
        self.cam.write_reg(gev.BS_HEARTBEAT, 3000)

    def tearDown(self):
        try:
            gev.stop_stream(self.cam)
            # Offsets first: Width/Height may only grow once the offsets are 0.
            for reg, value in (("PIXEL_FORMAT", gev.BAYER_GR8),   # digital binning off
                               ("BINNING", 1), ("BINNING_SKIP_ROWS", 0),
                               ("COLOR_CORRECTION", 1), ("GAMMA_SRGB", 1),
                               ("COLUMN_CORRECTION", 1),
                               ("OFFSET_X", 0), ("OFFSET_Y", 0), ("WIDTH", SENSOR_W),
                               ("HEIGHT", SENSOR_H),
                               ("TEST_PATTERN", 1), ("EXPOSURE_AUTO", 1),
                               ("EXPOSURE_AUTO_TARGET", 110), ("BALANCE_WHITE_AUTO", 1),
                               ("HDMI_MODE", 0), ("HDMI_LINEAR", 0), ("HDMI_MIRROR", 0),
                               ("FOCUS_AID", 0)):
                self.cam.write_reg(gev.REG[reg], value)
            self.cam.write_float(gev.REG["FRAME_RATE"], 10.0)
        finally:
            try:
                self.cam.release()
            finally:
                self.cam.close()

    def assertStatus(self, status, fn, *args):
        with self.assertRaises(gev.GevError) as ctx:
            fn(*args)
        self.assertEqual(ctx.exception.status, status)

    # ── Discovery and identity ────────────────────────────────────────────
    def test_discovery_identity(self):
        info = self.cam.discover()
        self.assertEqual(info["version"], "1.2")
        self.assertEqual(info["manufacturer"], "cvsoc")
        self.assertEqual(info["model"], "DE10-Nano GigE Camera")
        self.assertEqual(info["serial"], "CVSOC-SIM")
        self.assertEqual(info["ip"], "127.0.0.1")
        self.assertTrue(info["device_mode"] & 0x80000000, "big-endian device mode bit")

    def test_user_name_writemem(self):
        self.cam.write_mem(0xE8, b"bench-cam".ljust(16, b"\0"))
        self.assertEqual(self.cam.discover()["user_name"], "bench-cam")
        self.cam.write_mem(0xE8, b"\0" * 16)

    # ── GenICam XML ───────────────────────────────────────────────────────
    def test_xml_served_matches_source(self):
        name, data = self.cam.xml()
        self.assertEqual(name, "cvsoc_camera.xml")
        self.assertEqual(data, XML_FILE.read_bytes())

    def test_xml_features_present(self):
        root = ET.fromstring(XML_FILE.read_bytes())
        names = {n.get("Name") for n in root.iter()}
        for feature in ("Root", "SensorWidth", "SensorHeight", "Width", "Height",
                        "OffsetX", "OffsetY", "PixelFormat", "BinningHorizontal",
                        "BinningVertical", "BinningSkipRows", "DigitalBinning",
                        "ColorCorrectionEnable", "GammaSRGB", "ColumnCorrection", "NoiseReduction",
                        "PayloadSize", "AcquisitionMode", "AcquisitionStart",
                        "AcquisitionStop", "AcquisitionFrameRate", "TestPattern",
                        "CaptureOverflows", "CaptureBadFrames", *gev.FEATURES,
                        "FileSelector", "FileOperationSelector", "FileOperationExecute",
                        "FileOpenMode", "FileAccessBuffer", "FileAccessOffset",
                        "FileAccessLength", "FileOperationStatus", "FileOperationResult",
                        "FileSize", "FirmwareInstall",
                        "GevSCPSPacketSize", "TLParamsLocked", "DeviceVendorName",
                        "DeviceModelName", "DeviceSerialNumber", "Device"):
            self.assertIn(feature, names)
        # Every pValue / pFeature / pVariable / pMax must name a node.
        for el in root.iter():
            tag = el.tag.replace(NS, "")
            if tag in ("pValue", "pFeature", "pVariable", "pMax", "pPort"):
                self.assertIn(el.text, names, f"{tag} -> {el.text}")

    def test_xml_validates_against_genapi_1_1(self):
        """Schema check with the GenApi 1.1 XSD (from GENAPI_XSD, or the copy
        bundled in Aravis's arv-test). Skipped when neither is available."""
        xsd = os.environ.get("GENAPI_XSD")
        tmp = None
        if not xsd and shutil.which("gresource") and shutil.which("arv-test-0.8"):
            tmp = tempfile.NamedTemporaryFile(suffix=".xsd", delete=False)
            subprocess.run(["gresource", "extract", shutil.which("arv-test-0.8"),
                            "/org/aravis/GenApiSchema_Version_1_1.xsd"],
                           stdout=tmp, check=True)
            tmp.close()
            xsd = tmp.name
        if not xsd or not shutil.which("xmllint"):
            self.skipTest("needs xmllint and GENAPI_XSD or Aravis's arv-test-0.8")
        try:
            res = subprocess.run(["xmllint", "--noout", "--schema", xsd, str(XML_FILE)],
                                 capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, res.stderr)
        finally:
            if tmp:
                os.unlink(tmp.name)

    def test_xml_addresses_match_camera_h(self):
        header = CAMERA_H.read_text()
        defined = {int(v, 16) for v in re.findall(r"#define REG_\w+\s+(0x[0-9A-Fa-f]+)", header)}
        root = ET.fromstring(XML_FILE.read_bytes())
        for node in root:
            addr = node.find(f"{NS}Address")
            if addr is None:                 # those of FPGA cores: test_fpga_registers
                continue
            a = int(addr.text, 16)
            if a >= 0x10000:
                self.assertIn(a, defined, f"{node.get('Name')} at 0x{a:x} not in camera.h")
            if node.find(f"{NS}AccessMode").text != "WO":
                length = int(node.find(f"{NS}Length").text)
                self.cam.read_mem(a, length)   # must not raise

    def test_fpga_registers(self):
        """The description has every core, at its address in the FPGA design."""
        cores = {c["name"]: c for c in genicam.fpga_cores(XML_FILE.read_bytes())}
        system = (PROJECT / "qsys" / "system.tcl").read_text()
        base = int(re.search(r"#define FPGA_ADDR\s+(\w+)", CAMERA_H.read_text())[1], 16)
        design = {core: base + int(addr, 16) for core, addr in
                  re.findall(r"^add_core\s+\w+\s+(\w+)\s+(0x\w+)", system, re.M)}
        self.assertEqual({name: c["registers"][0]["address"] for name, c in cores.items()}, design)

        class Fpga:                          # every register reads as its address
            def read_mem(self, addr, count):
                return b"".join(struct.pack(">I", a) for a in range(addr, addr + count, 4))
        for core in genicam.with_values(Fpga(), list(cores.values())):
            for r in core["registers"]:
                self.assertEqual(r["value"], r["address"])
                for f in r["fields"]:
                    self.assertEqual(f["value"], (r["value"] >> f["low"]) % (1 << f["width"]))

        # The simulated camera has no FPGA and says so.
        self.assertEqual(self.cam.fpga_cores(), [])
        self.assertStatus(gev.INVALID_ADDRESS, self.cam.read_reg, base)
        self.assertStatus(gev.WRITE_PROTECT, self.cam.write_reg, base + 4, 1)

    # ── Control channel privilege and heartbeat ───────────────────────────
    def test_write_requires_control(self):
        other = gev.Gvcp("127.0.0.1", PORT)
        try:
            self.assertStatus(gev.ACCESS_DENIED, other.write_reg, gev.REG["WIDTH"], 320)
            self.assertStatus(gev.ACCESS_DENIED, other.take_control)
            self.assertEqual(other.read_reg(gev.REG["WIDTH"]), SENSOR_W)   # reads allowed
        finally:
            other.close()

    def test_release_lets_another_client_take_control(self):
        self.cam.release()
        other = gev.Gvcp("127.0.0.1", PORT)
        try:
            other.take_control()
            self.assertStatus(gev.ACCESS_DENIED, self.cam.take_control)
            other.release()
        finally:
            other.close()
        self.cam.take_control()

    def test_heartbeat_expiry_releases_control(self):
        self.cam.write_reg(gev.BS_HEARTBEAT, 500)
        time.sleep(0.9)
        other = gev.Gvcp("127.0.0.1", PORT)
        try:
            other.take_control()
            other.release()
        finally:
            other.close()
        self.cam.take_control()

    # ── Parameter validation ──────────────────────────────────────────────
    def test_validation(self):
        reg = gev.REG
        self.assertStatus(gev.INVALID_PARAMETER, self.cam.write_reg, reg["WIDTH"], 100)
        self.assertStatus(gev.INVALID_PARAMETER, self.cam.write_reg, reg["WIDTH"], SENSOR_W + 8)
        self.assertStatus(gev.INVALID_PARAMETER, self.cam.write_reg, reg["OFFSET_Y"], 1)
        self.assertStatus(gev.INVALID_PARAMETER, self.cam.write_reg, reg["PIXEL_FORMAT"], 0x1234)
        self.assertStatus(gev.INVALID_PARAMETER, self.cam.write_float, reg["FRAME_RATE"], 500.0)
        self.assertStatus(gev.WRITE_PROTECT, self.cam.write_reg, reg["PAYLOAD_SIZE"], 1)
        self.assertStatus(gev.BAD_ALIGNMENT, self.cam.write_reg, reg["WIDTH"] + 1, 1)
        self.assertStatus(gev.INVALID_ADDRESS, self.cam.read_reg, 0x20000)

    def test_frame_rate_max_and_capture_counters(self):
        """--sim has no sensor: test patterns run up to 60 fps, and the
        capture diagnostics stay at zero."""
        self.assertEqual(self.cam.read_float(gev.REG["FRAME_RATE_MAX"]), 60.0)
        self.cam.write_float(gev.REG["FRAME_RATE"], 60.0)
        self.assertEqual(self.cam.read_reg(gev.REG["CAPTURE_OVERFLOWS"]), 0)
        self.assertEqual(self.cam.read_reg(gev.REG["CAPTURE_BAD_FRAMES"]), 0)
        self.assertStatus(gev.WRITE_PROTECT, self.cam.write_float,
                          gev.REG["FRAME_RATE_MAX"], 10.0)

    def test_binning_scales_the_largest_image(self):
        reg = gev.REG
        size = lambda: self.cam.read_regs(reg["WIDTH_MAX"], reg["HEIGHT_MAX"], reg["WIDTH"],
                                          reg["HEIGHT"], reg["OFFSET_X"], reg["OFFSET_Y"])
        self.cam.write_reg(reg["WIDTH"], 320)
        self.cam.write_reg(reg["OFFSET_X"], 160)
        self.cam.write_reg(reg["BINNING"], 2)            # back to the full field of view
        self.assertEqual(size(), [SENSOR_W // 2, SENSOR_H // 2, SENSOR_W // 2, SENSOR_H // 2, 0, 0])
        self.assertEqual(self.cam.read_reg(reg["PAYLOAD_SIZE"]), SENSOR_W * SENSOR_H // 4)
        self.assertStatus(gev.INVALID_PARAMETER, self.cam.write_reg, reg["WIDTH"], SENSOR_W)
        # Binning 4 gives up two rows (the MT9P001's binned readout needs them).
        self.cam.write_reg(reg["BINNING"], 4)
        self.assertEqual(size()[:4], [SENSOR_W // 4, SENSOR_H // 4 - 2] * 2)
        self.assertEqual(self.cam.read_regs(reg["SENSOR_WIDTH"], reg["SENSOR_HEIGHT"]),
                         [SENSOR_W, SENSOR_H])
        for bad in (0, 3, 8):
            self.assertStatus(gev.INVALID_PARAMETER, self.cam.write_reg, reg["BINNING"], bad)
        self.cam.write_reg(reg["BINNING_SKIP_ROWS"], 1)
        self.assertEqual(self.cam.read_reg(reg["BINNING_SKIP_ROWS"]), 1)
        self.assertStatus(gev.INVALID_PARAMETER, self.cam.write_reg, reg["BINNING_SKIP_ROWS"], 2)
        f = self.grab(1)[0]
        self.assertTrue(f["complete"])
        self.assertEqual((f["width"], f["height"]), (SENSOR_W // 4, SENSOR_H // 4 - 2))

    def test_digital_binning_and_pipeline_switches(self):
        """The image pipeline's binning needs a pipeline format, multiplies
        with the sensor's binning, and Bayer turns it off again."""
        reg = gev.REG
        size = lambda: self.cam.read_regs(reg["WIDTH_MAX"], reg["HEIGHT_MAX"],
                                          reg["WIDTH"], reg["HEIGHT"])
        self.assertStatus(gev.INVALID_PARAMETER, self.cam.write_reg, reg["DIGITAL_BINNING"], 2)
        self.cam.write_reg(reg["PIXEL_FORMAT"], gev.RGB8)
        self.cam.write_reg(reg["DIGITAL_BINNING"], 2)
        self.assertEqual(size(), [SENSOR_W // 2, SENSOR_H // 2] * 2)
        self.assertEqual(self.cam.read_reg(reg["PAYLOAD_SIZE"]), SENSOR_W * SENSOR_H // 4 * 3)
        self.cam.write_reg(reg["BINNING"], 2)
        self.assertEqual(size(), [SENSOR_W // 4, SENSOR_H // 4] * 2)
        for bad in (0, 3, 8):
            self.assertStatus(gev.INVALID_PARAMETER, self.cam.write_reg,
                              reg["DIGITAL_BINNING"], bad)
        self.cam.write_reg(reg["PIXEL_FORMAT"], gev.BAYER_GR8)
        self.assertEqual(self.cam.read_reg(reg["DIGITAL_BINNING"]), 1)
        self.assertEqual(size(), [SENSOR_W // 2, SENSOR_H // 2] * 2)
        for name in ("COLOR_CORRECTION", "GAMMA_SRGB", "COLUMN_CORRECTION"):
            self.assertEqual(self.cam.read_reg(reg[name]), 1)
            self.cam.write_reg(reg[name], 0)
            self.assertEqual(self.cam.read_reg(reg[name]), 0)
            self.assertStatus(gev.INVALID_PARAMETER, self.cam.write_reg, reg[name], 2)
        self.assertEqual(self.cam.read_reg(reg["NOISE_REDUCTION"]), 0)
        for frames in (4, 12, 0):
            self.cam.write_reg(reg["NOISE_REDUCTION"], frames)
            self.assertEqual(self.cam.read_reg(reg["NOISE_REDUCTION"]), frames)
        self.assertStatus(gev.INVALID_PARAMETER, self.cam.write_reg, reg["NOISE_REDUCTION"], 16)

    def test_stream_rgb8(self):
        self.cam.write_reg(gev.REG["WIDTH"], 320)
        self.cam.write_reg(gev.REG["HEIGHT"], 120)
        self.cam.write_reg(gev.REG["OFFSET_X"], 160)
        self.cam.write_reg(gev.REG["PIXEL_FORMAT"], gev.RGB8)
        self.cam.write_reg(gev.REG["TEST_PATTERN"], tpg_model.COLOR_BAR)
        self.assertEqual(self.cam.read_reg(gev.REG["PAYLOAD_SIZE"]), 320 * 120 * 3)
        f = self.grab(1)[0]
        self.assertTrue(f["complete"])
        self.assertEqual((f["pixel_format"], f["width"], f["height"]), (gev.RGB8, 320, 120))
        self.assertEqual(len(f["data"]), 320 * 120 * 3)
        self.assertEqual(f["data"], tpg_model.frame_rgb(tpg_model.COLOR_BAR, 320, 120, 160,
                                                        f["block_id"] - 1, SENSOR_W))

    def test_payload_size_follows_roi(self):
        self.cam.write_reg(gev.REG["WIDTH"], 320)
        self.cam.write_reg(gev.REG["HEIGHT"], 100)
        self.assertEqual(self.cam.read_reg(gev.REG["PAYLOAD_SIZE"]), 320 * 100)

    def test_packet_size_is_clamped_and_aligned(self):
        self.cam.write_reg(gev.BS_SCPS0, 9000)
        self.assertEqual(self.cam.read_reg(gev.BS_SCPS0) & 0xFFFF, 3796)
        self.cam.write_reg(gev.BS_SCPS0, 1499)
        self.assertEqual(self.cam.read_reg(gev.BS_SCPS0) & 0xFFFF, 1496)

    # ── Streaming ─────────────────────────────────────────────────────────
    def grab(self, count, packet_size=1500):
        rx = gev.Gvsp("127.0.0.1")
        try:
            gev.start_stream(self.cam, rx, "127.0.0.1", packet_size)
            return rx.frames(count)
        finally:
            gev.stop_stream(self.cam)
            rx.close()

    def check_frames(self, frames, pattern, fmt, w, h, ox, oy):
        for f in frames:
            self.assertTrue(f["complete"])
            self.assertEqual((f["pixel_format"], f["width"], f["height"]), (fmt, w, h))
            self.assertEqual((f["offset_x"], f["offset_y"]), (ox, oy))
            self.assertEqual(f["trailer_height"], h)
            n = (f["data"][0] - ox) & 0xFF if pattern == tpg_model.GREY_HRAMP_MOVING else 0
            self.assertEqual(f["data"], tpg_model.frame(pattern, fmt, w, h, ox, oy, n, SENSOR_W))

    def test_stream_full_frame_ramp(self):
        frames = self.grab(3)
        self.check_frames(frames, tpg_model.GREY_HRAMP_MOVING, gev.BAYER_GR8,
                          SENSOR_W, SENSOR_H, 0, 0)
        firsts = [f["data"][0] for f in frames]
        self.assertEqual([(b - firsts[0]) & 0xFF for b in firsts], [0, 1, 2], "consecutive frames")
        ids = [f["block_id"] for f in frames]
        self.assertEqual(ids, list(range(ids[0], ids[0] + 3)))

    def test_stream_roi_color_bar_bayer_and_mono(self):
        for fmt in (gev.BAYER_GR8, gev.MONO8):
            with self.subTest(pixel_format=hex(fmt)):
                self.cam.write_reg(gev.REG["WIDTH"], 320)
                self.cam.write_reg(gev.REG["HEIGHT"], 120)
                self.cam.write_reg(gev.REG["OFFSET_X"], 160)
                self.cam.write_reg(gev.REG["OFFSET_Y"], 40)
                self.cam.write_reg(gev.REG["PIXEL_FORMAT"], fmt)
                self.cam.write_reg(gev.REG["TEST_PATTERN"], tpg_model.COLOR_BAR)
                self.check_frames(self.grab(1), tpg_model.COLOR_BAR, fmt, 320, 120, 160, 40)

    def test_stream_packet_sizes(self):
        for size in (1500, 3796):
            with self.subTest(packet_size=size):
                f = self.grab(1, size)[0]
                data = size - 36
                self.assertTrue(all(s == data for s in f["packet_sizes"][:-1]))
                self.assertEqual(len(f["packet_sizes"]), -(-SENSOR_W * SENSOR_H // data))

    def test_stream_source_port(self):
        """SCSP names the port the stream comes from (firewall traversal)."""
        rx = gev.Gvsp("127.0.0.1")
        try:
            gev.start_stream(self.cam, rx, "127.0.0.1")
            _, (_, port) = rx.sock.recvfrom(65536)
        finally:
            gev.stop_stream(self.cam)
            rx.close()
        self.assertEqual(self.cam.read_reg(gev.BS_SCSP0), port)
        self.assertStatus(gev.WRITE_PROTECT, self.cam.write_reg, gev.BS_SCSP0, 1234)

    def test_start_stream_opens_the_firewall(self):
        """The receiver sends a packet to the source port before the stream starts."""
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as camera:
            camera.bind(("127.0.0.1", 0))
            camera.settimeout(1)
            log = []

            class Control:
                addr = ("127.0.0.1", 0)

                def read_reg(self, addr):
                    return camera.getsockname()[1] if addr == gev.BS_SCSP0 else 0

                def write_reg(self, addr, value):
                    if addr == gev.REG["ACQ_START"]:
                        log.append(camera.recvfrom(64)[1][1])

            rx = gev.Gvsp("127.0.0.1")
            try:
                gev.start_stream(Control(), rx, "127.0.0.1", 1500)
            finally:
                rx.close()
            self.assertEqual(log, [rx.port])

    def test_sensor_controls(self):
        """Exposure, gain and white balance: read-only while the camera sets them itself,
        within their limits otherwise, and also while images are sent."""
        cam = self.cam
        self.assertEqual((cam.get("ExposureAuto"), cam.get("BalanceWhiteAuto"),
                          cam.get("ExposureAutoTarget")), (1, 1, 110))
        for name in ("ExposureTime", "Gain", "BalanceRatioRed", "BalanceRatioBlue"):
            self.assertStatus(gev.WRITE_PROTECT, cam.set, name, 2)
        rx = gev.Gvsp("127.0.0.1")
        try:
            gev.start_stream(cam, rx, "127.0.0.1")
            cam.set("ExposureAuto", 0)
            cam.set("BalanceWhiteAuto", 0)
            for name, good, bad in (("ExposureTime", (50, 12345.5), (49, 100001, float("nan"))),
                                    ("Gain", (1, 63, 2.5), (0.9, 63.1)),
                                    ("BalanceRatioRed", (0.25, 4, 1.25), (0.2, 4.1)),
                                    ("BalanceRatioBlue", (0.25, 4, 1.5), (0.2, 4.1)),
                                    ("ExposureAutoTarget", (20, 230), (19, 231)),
                                    ("HdmiMode", (1, 2, 0), (3,)), ("HdmiLinear", (1, 0), (2,)),
                                    ("HdmiMirror", (1, 0), (2,)), ("FocusAid", (1, 0), (2,))):
                for v in good:
                    cam.set(name, v)
                    self.assertEqual(cam.get(name), v, name)
                for v in bad:
                    self.assertStatus(gev.INVALID_PARAMETER, cam.set, name, v)
        finally:
            gev.stop_stream(cam)
            rx.close()
        for name in ("EXPOSURE_TIME_MAX", "FOCUS_MEASURE", "SENSOR_PIXEL_CLOCK"):
            self.assertStatus(gev.WRITE_PROTECT, cam.write_reg, gev.REG[name], 0)
        # The longest exposure is the frame time, also for one that was set before.
        cam.set("AcquisitionFrameRate", 50)
        cam.set("ExposureTime", 20000)
        cam.set("AcquisitionFrameRate", 60)
        self.assertAlmostEqual(cam.get("ExposureTime"), 1e6 / 60, delta=1)

    def test_viewer_controls_and_commands(self):
        """The viewer changes the sensor's settings without stopping the stream, and lists
        the register writes behind them."""
        self.cam.release()
        cam = viewer.Camera("127.0.0.1", PORT, 1500)
        try:
            cam.start()
            before = cam.gvcp.count
            cam.set_controls(dict(gain=3, exposure_us=1e9, exposure_auto=0, hdmi_mirror=1))
            state = cam.state()["controls"]
            self.assertEqual((state["exposure_auto"], state["gain"], state["hdmi_mirror"]),
                             (0, 3, 1))
            self.assertEqual(state["exposure_us"], state["exposure_max_us"])   # limited to it
            log = [e for e in cam.gvcp.log if e["n"] > before]
            self.assertEqual([e["text"] for e in log],
                             ["ExposureAuto = 0", "ExposureTime = 100000 us", "Gain = 3",
                              "HdmiMirror = 1"])
            self.assertEqual((log[2]["addr"], log[2]["value"], log[2]["ok"]),
                             ("0x00010074", "0x40400000", True))
            with self.assertRaises(gev.GevError):
                cam.set_controls(dict(wb_red=2))           # the automatic sets it
            self.assertFalse(cam.gvcp.log[-1]["ok"])
            self.assertTrue(cam.want_stream)
        finally:
            cam.close()
            self.cam.take_control()

    def test_look_settings(self):
        """All but the defect correction start as if they were not there, and all take only their values."""
        for name, limit in (("ExposureAutoMetering", 2), ("BalanceWhiteAutoMethod", 1),
                            ("Sharpness", 100), ("ToneMapping", 100), ("DefectCorrection", 1),
                            ("VignettingCorrection", 1), ("ColorTable", 1)):
            start = 1 if name == "DefectCorrection" else 0
            self.assertEqual(self.cam.get(name), start, name)
            self.cam.set(name, limit)
            self.assertEqual(self.cam.get(name), limit, name)
            self.assertStatus(gev.INVALID_PARAMETER, self.cam.set, name, limit + 1)
            self.cam.set(name, start)
        for name in ("DefectPixels", "VignettingStatus", "ColorTableLoaded", "ColorTemperature"):
            self.cam.get(name)
            self.assertStatus(gev.WRITE_PROTECT, self.cam.set, name, 0)
        self.assertEqual(len(self.cam.read_mem(gev.REG["HISTOGRAM"], 1024)), 1024)

    def test_color_table(self):
        """The example files are good .cube files, and a bad one is refused."""
        files = camera_files.Files(self.cam)
        for bad in (b"", b"no table", color_table.cube("warm", 5)[:-20].encode()):
            with self.assertRaisesRegex(camera_files.FileError, "not a .cube file"):
                color_table.send(files, bad)
        for look in color_table.LOOKS:
            color_table.send(files, color_table.cube(look).encode())     # several buffers long
            self.assertEqual(self.cam.get("ColorTableLoaded"), 1)
        lines = color_table.cube("neutral", 3).splitlines()
        self.assertEqual((lines[2:4], len(lines)), (["0.000000 0.000000 0.000000", "0.500000 0.000000 0.000000"], 29))

    def test_viewer_look(self):
        self.cam.release()
        cam = viewer.Camera("127.0.0.1", PORT, 1500)
        try:
            cam.set_controls(dict(sharpness=40, tone=500, defects=1, metering=2))
            look = cam.state()["controls"]["look"]
            self.assertEqual((look["sharpness"], look["tone"], look["defects"], look["metering"]),
                             (40, 100, 1, 2))
            cam.set_color_table(color_table.cube("sepia").encode())
            look = cam.state()["controls"]["look"]
            self.assertEqual((look["color_table"], look["color_table_loaded"]), (1, 1))
            cam.set_controls(dict(sharpness=0, tone=0, defects=1, metering=0, color_table=0))

            # A camera from before these settings keeps the others.
            read_regs = cam.gvcp.read_regs

            def old(*addresses):
                if max(addresses) >= gev.REG["DEFECT_CORRECTION"]:
                    raise gev.GevError(gev.INVALID_ADDRESS, "READREG")
                return read_regs(*addresses)
            cam.gvcp.read_regs = old
            cam.read_controls()
            self.assertIsNone(cam.controls["look"])
            self.assertEqual(cam.controls["ae_target"], 110)
        finally:
            cam.close()
            self.cam.take_control()

    def test_files_without_an_update_service(self):
        """The camera says so before a package is sent. The rest is in test_camera_update.py."""
        with self.assertRaisesRegex(firmware.FirmwareError, "without its update service"):
            firmware.read_status(camera_files.Files(self.cam))
        self.assertFalse(camera_files.Files(self.cam).open(camera_files.FIRMWARE_UPDATE,
                                                           camera_files.MODE_WRITE))
        data = bytes(range(256)) * 8                       # several packets
        self.cam.write_mem(gev.REG["FILE_BUFFER"], data)
        self.assertEqual(self.cam.read_mem(gev.REG["FILE_BUFFER"], len(data)), data)

    def test_image_registers_busy_while_acquiring(self):
        rx = gev.Gvsp("127.0.0.1")
        try:
            gev.start_stream(self.cam, rx, "127.0.0.1")
            self.assertStatus(gev.BUSY, self.cam.write_reg, gev.REG["WIDTH"], 320)
        finally:
            gev.stop_stream(self.cam)
            rx.close()

    def test_frame_rate_paces_stream(self):
        self.cam.write_float(gev.REG["FRAME_RATE"], 20.0)
        frames = self.grab(4)
        gaps = [(b["timestamp"] - a["timestamp"]) / 1e6 for a, b in zip(frames, frames[1:])]
        for g in gaps:
            self.assertAlmostEqual(g, 50.0, delta=10.0)

    def test_fire_test_packet(self):
        rx = gev.Gvsp("127.0.0.1")
        try:
            self.cam.write_reg(gev.BS_SCDA0, struct.unpack(">I", bytes([127, 0, 0, 1]))[0])
            self.cam.write_reg(gev.BS_SCP0, rx.port)
            self.cam.write_reg(gev.BS_SCPS0, 0x80000000 | 2000)
            self.assertEqual(len(rx.recv_raw()), 2000 - 28)
        finally:
            self.cam.write_reg(gev.BS_SCP0, 0)
            rx.close()

    def test_find_packet_size(self):
        """The largest packet if it arrives, else 1500; and the stream can start then."""
        self.assertEqual(gev.find_packet_size(self.cam, "127.0.0.1"), 3796)
        self.assertEqual(self.cam.read_reg(gev.BS_SCPS0), 3796)
        self.assertEqual(self.cam.read_reg(gev.BS_SCP0) & 0xFFFF, 0)
        self.assertTrue(self.grab(1, None)[0]["complete"])

        cam = self.cam

        class SmallMtu:
            """A path that loses large packets"""
            addr, read_reg = cam.addr, cam.read_reg

            def write_reg(self, addr, value):
                if addr == gev.BS_SCPS0 and value & 0xFFFF > 1500:
                    value &= ~gev.SCPS_FIRE
                cam.write_reg(addr, value)

        self.assertEqual(gev.find_packet_size(SmallMtu(), "127.0.0.1"), 1500)
        self.assertEqual(self.cam.read_reg(gev.BS_SCPS0), 1500)


if __name__ == "__main__":
    unittest.main(verbosity=2)
