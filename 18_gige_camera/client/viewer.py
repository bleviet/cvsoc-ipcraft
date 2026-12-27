#!/usr/bin/env python3
"""Live viewer for the cvsoc GigE Vision camera, shown in a web browser.

It needs only Python 3.8+ (no packages), so it also runs on Windows:

  py client\\viewer.py                       # find the camera, open the browser
  python3 client/viewer.py --host 192.168.10.2
  python3 client/viewer.py --host 127.0.0.1 --port 39561   # camd --sim -p 39561

The script receives the GVSP stream and serves the latest raw frame to the
page (viewer.html) on 127.0.0.1; the page demosaics and draws it. The settings
of the camera are on the page too, and the commands that they send.

The page also has the serial console of the board (console.py). It works without
the camera: a board that does not start is seen there.

The PC must have an address in the camera's subnet. Stop with Ctrl+C.
"""

import argparse
import collections
import json
import pathlib
import signal
import socket
import struct
import sys
import threading
import time
import urllib.parse
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import color_table
import console
import firmware
import genicam
import gev
from camera_files import FileError, Files

HERE = pathlib.Path(__file__).resolve().parent
FILES = {                                  # all that the page can load
    "/": (HERE / "viewer.html", "text/html; charset=utf-8"),
    "/xterm.js": (HERE / "vendor/xterm/xterm.js", "text/javascript; charset=utf-8"),
    "/xterm.css": (HERE / "vendor/xterm/xterm.css", "text/css; charset=utf-8"),
    "/addon-fit.js": (HERE / "vendor/xterm/addon-fit.js", "text/javascript; charset=utf-8"),
}
GVSP_OVERHEAD = 36          # IP + UDP + GVSP headers, counted in SCPS
WIDTH_INC, WIDTH_MIN, HEIGHT_INC, HEIGHT_MIN = 8, 64, 2, 2   # camera.h
CONFIG_KEYS = ("width", "height", "offset_x", "offset_y", "pixel_format", "test_pattern",
               "binning", "skip_rows", "digital_binning", "color_correction", "gamma_srgb",
               "column_correction", "noise_reduction")
# Settings that take effect without a restart of the stream: key -> GenICam feature, limits.
# The automatics come first: a value can only be set when its automatic is off.
CONTROLS = {
    "exposure_auto": ("ExposureAuto", 0, 1), "wb_auto": ("BalanceWhiteAuto", 0, 1),
    "ae_target": ("ExposureAutoTarget", 20, 230),
    "exposure_us": ("ExposureTime", 50, None),             # None: the frame time
    "gain": ("Gain", 1, 63),
    "wb_red": ("BalanceRatioRed", 0.25, 4), "wb_blue": ("BalanceRatioBlue", 0.25, 4),
    "hdmi_mode": ("HdmiMode", 0, 2), "hdmi_linear": ("HdmiLinear", 0, 1),
    "hdmi_mirror": ("HdmiMirror", 0, 1), "focus_aid": ("FocusAid", 0, 1),
}
# The same for what the camera has from version 0.6.0 on
LOOK_CONTROLS = {
    "metering": ("ExposureAutoMetering", 0, 2), "wb_method": ("BalanceWhiteAutoMethod", 0, 1),
    "sharpness": ("Sharpness", 0, 100), "tone": ("ToneMapping", 0, 100),
    "defects": ("DefectCorrection", 0, 1), "vignetting": ("VignettingCorrection", 0, 1),
    "vignetting_calibrate": ("VignettingCalibrate", 0, 1), "color_table": ("ColorTable", 0, 1),
}
CONTROL_INFO = dict(exposure_max_us="EXPOSURE_TIME_MAX", focus="FOCUS_MEASURE",
                    pixel_clock_hz="SENSOR_PIXEL_CLOCK")
LOOK_INFO = dict(kelvin="COLOR_TEMPERATURE", defect_pixels="DEFECT_PIXELS",
                 vignetting_status="VIGNETTING_STATUS", color_table_loaded="COLOR_TABLE_LOADED")
REGISTER_TYPES = dict({reg: kind for reg, kind, _ in gev.FEATURES.values()}, EXPOSURE_TIME_MAX=float)
LOG_LENGTH = 200
CONSOLE_WAIT = 10           # seconds that a request waits for output of the console
SEARCH_PAUSE = 2.0          # seconds between two tries to reach the camera


def as_float(bits):
    return struct.unpack(">f", struct.pack(">I", bits))[0]


class LoggedGvcp(gev.Gvcp):
    """Remembers the register writes, to show them on the page."""
    NAMES = {gev.BS_CCP: "Control", gev.BS_HEARTBEAT: "GevHeartbeatTimeout",
             gev.BS_SCP0: "GevSCPHostPort", gev.BS_SCPS0: "GevSCPSPacketSize",
             gev.BS_SCDA0: "GevSCDA",
             gev.REG["ACQ_START"]: "AcquisitionStart", gev.REG["ACQ_STOP"]: "AcquisitionStop",
             gev.REG["FIRMWARE_INSTALL"]: "FirmwareInstall"}
    FEATURES = {gev.REG[reg]: (name, kind, unit)
                for name, (reg, kind, unit) in gev.FEATURES.items()}

    def __init__(self, *args):
        super().__init__(*args)
        self.log = collections.deque(maxlen=LOG_LENGTH)
        self.count = 0

    def write_reg(self, addr, value):
        value &= 0xFFFFFFFF
        name, kind, unit = self.FEATURES.get(addr, (self.NAMES.get(addr, ""), int, ""))
        shown = f"{as_float(value) if kind is float else value:.6g}"
        if addr == gev.BS_SCDA0:
            shown = socket.inet_ntoa(struct.pack(">I", value))
        elif addr == gev.BS_SCPS0:
            shown = f"{value & gev.SCPS_SIZE}" + (", test packet" if value & gev.SCPS_FIRE else "")
        elif kind is int:
            shown = str(value)
        self.count += 1
        entry = dict(n=self.count, time=time.strftime("%H:%M:%S"), addr=f"0x{addr:08X}",
                     value=f"0x{value:08X}", text=f"{name} = {shown} {unit}".strip(), ok=False)
        try:
            super().write_reg(addr, value)
            entry["ok"] = True
        finally:
            self.log.append(entry)             # only now: the page reads it once


class Camera:
    """Control channel, stream receiver and the latest frame of one camera."""

    def __init__(self, host, port, packet_size):
        self.host, self.port = host, port
        self.wanted_size = packet_size         # None: find it
        self.packet_size = None                # not found yet
        self.lock = threading.RLock()          # GVCP exchanges and configuration
        self.gvcp = LoggedGvcp(host, port)
        self.updater = firmware.Updater(self.gvcp, self.lock)
        self.info = {}
        probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        probe.connect((host, port))
        self.local_ip = probe.getsockname()[0]
        probe.close()

        self.rx = gev.Gvsp(timeout=0.5)
        self.chunk = (packet_size or gev.PACKET_SIZE) - GVSP_OVERHEAD
        self.source_port = 0
        self.want_stream = False
        self.online = True
        self.error = ""
        self.config = {}
        self.controls = None                   # None: this camera has none
        self.cores = None                      # its FPGA cores; None: not asked yet
        self.device = dict(frames_sent=0, overflows=0, bad_frames=0)

        self.frame_cond = threading.Condition()
        self.frame = None                      # (seq, header dict, bytearray)
        self.seq = 0
        self.stats = dict(frames=0, incomplete=0, missing=0, packets=0)
        self.arrivals = []                     # times of the last frames, for fps
        self.last_packet = 0.0
        self.last_block = None                 # block ID of the last leader
        self.stream_started = 0.0
        self.closing = False

        try:
            self.info = self.gvcp.discover()
            self.take_control()
            self.gvcp.write_reg(gev.REG["ACQ_STOP"], 1)     # a previous client's stream
            self.read_config()
        except (OSError, gev.GevError):
            self.gvcp.close()                  # the next try has its own
            self.rx.close()
            raise
        threading.Thread(target=self.receive, daemon=True).start()
        threading.Thread(target=self.heartbeat, daemon=True).start()

    # ── Control ───────────────────────────────────────────────────────────
    def take_control(self, patience=4.0):
        """A client that was killed keeps control until its heartbeat expires
        (3 s), so a refusal is retried for a while."""
        deadline = time.monotonic() + patience
        while True:
            try:
                return self.gvcp.take_control()
            except gev.GevError as e:
                if e.status != gev.ACCESS_DENIED or time.monotonic() > deadline:
                    raise
                time.sleep(0.5)

    def read_config(self):
        reg = gev.REG
        with self.lock:
            names = ("SENSOR_WIDTH", "SENSOR_HEIGHT", "WIDTH_MAX", "HEIGHT_MAX", "WIDTH",
                     "HEIGHT", "OFFSET_X", "OFFSET_Y", "PIXEL_FORMAT", "TEST_PATTERN",
                     "BINNING", "BINNING_SKIP_ROWS", "DIGITAL_BINNING", "COLOR_CORRECTION",
                     "GAMMA_SRGB", "NOISE_REDUCTION")
            v = dict(zip(names, self.gvcp.read_regs(*(reg[n] for n in names))))
            columns = self.optional("COLUMN_CORRECTION")
            self.config = dict(
                sensor_width=v["SENSOR_WIDTH"], sensor_height=v["SENSOR_HEIGHT"],
                width_max=v["WIDTH_MAX"], height_max=v["HEIGHT_MAX"],
                binning=v["BINNING"], skip_rows=v["BINNING_SKIP_ROWS"],
                digital_binning=v["DIGITAL_BINNING"],
                color_correction=v["COLOR_CORRECTION"], gamma_srgb=v["GAMMA_SRGB"],
                noise_reduction=v["NOISE_REDUCTION"], column_correction=columns,
                width=v["WIDTH"], height=v["HEIGHT"],
                offset_x=v["OFFSET_X"], offset_y=v["OFFSET_Y"],
                pixel_format=v["PIXEL_FORMAT"], test_pattern=v["TEST_PATTERN"],
                fps=round(self.gvcp.read_float(reg["FRAME_RATE"]), 3),
                fps_max=round(self.gvcp.read_float(reg["FRAME_RATE_MAX"]), 3))
            self.read_controls()

    def optional(self, name):
        """A register that older versions of camd do not have; None: this one does not."""
        try:
            return self.gvcp.read_reg(gev.REG[name])
        except gev.GevError as e:
            if e.status != gev.INVALID_ADDRESS:
                raise
            return None

    def read_controls(self):
        """The automatics change some of them all the time."""
        controls = self.read_group(CONTROLS, CONTROL_INFO)
        look = self.read_group(LOOK_CONTROLS, LOOK_INFO) if controls else None
        self.controls = controls and dict(controls, look=look)

    def read_group(self, controls, info):
        """Their values, or None: this version of camd does not have them."""
        names = dict({k: gev.FEATURES[f][0] for k, (f, _, _) in controls.items()}, **info)
        try:
            with self.lock:
                values = self.gvcp.read_regs(*(gev.REG[n] for n in names.values()))
        except gev.GevError as e:
            if e.status != gev.INVALID_ADDRESS:
                raise
            return None
        return {key: as_float(v) if REGISTER_TYPES[name] is float else v
                for (key, name), v in zip(names.items(), values)}

    def set_controls(self, new):
        """Settings of the sensor and the monitor, while the stream goes on."""
        with self.lock:
            try:
                for key, (feature, low, high) in {**CONTROLS, **LOOK_CONTROLS}.items():
                    if new.get(key) is None:
                        continue
                    if high is None:
                        high = self.gvcp.read_float(gev.REG["EXPOSURE_TIME_MAX"])
                    self.gvcp.set(feature, max(low, min(float(new[key]), high)))
            finally:
                self.read_controls()

    def set_color_table(self, cube):
        """Send a .cube file and use it."""
        color_table.send(Files(self.gvcp, self.lock), cube)
        self.set_controls(dict(color_table=1))

    def registers(self):
        """The FPGA cores with the values of their registers; [] if the camera shows none."""
        with self.lock:
            if self.cores is None:
                self.cores = self.gvcp.fpga_cores()
            return genicam.with_values(self.gvcp, self.cores)

    def start(self):
        with self.lock:
            self.want_stream = True
            if not self.packet_size:
                self.packet_size = self.wanted_size or \
                    gev.find_packet_size(self.gvcp, self.local_ip)
            self.gvcp.write_reg(gev.BS_SCPS0, self.packet_size)
            self.chunk = (self.gvcp.read_reg(gev.BS_SCPS0) & 0xFFFF) - GVSP_OVERHEAD
            self.source_port = self.gvcp.read_reg(gev.BS_SCSP0) & 0xFFFF
            self.last_block = None             # camd may have restarted
            gev.start_stream(self.gvcp, self.rx, self.local_ip, self.chunk + GVSP_OVERHEAD)
            self.stream_started = time.monotonic()

    def stop(self):
        with self.lock:
            self.want_stream = False
            gev.stop_stream(self.gvcp)
        with self.frame_cond:
            self.arrivals.clear()

    def configure(self, new):
        """Apply image settings; the stream is stopped while they change.
        The region counts pixels of the final image; a new binning factor
        (the sensor's or the image pipeline's) selects the full field of view.
        The pipeline's binning exists for RGB8 and Mono8 only, and on the FPGA
        RGB8 needs the sensor (no test pattern): the order of the writes
        below follows from that."""
        c = dict(self.config)
        for key in CONFIG_KEYS:
            if new.get(key) is not None:
                c[key] = int(new[key])
        fps = new.get("fps")

        reg = gev.REG
        with self.lock:
            streaming = self.want_stream
            if streaming:
                self.stop()
            try:
                # Read before the pixel format is written: the camera itself
                # turns the pipeline's binning off for BayerGR8, and that is
                # a change of the full field of view like any other.
                before = self.gvcp.read_regs(reg["BINNING"], reg["DIGITAL_BINNING"])
                if c["pixel_format"] == gev.BAYER_GR8:
                    c["digital_binning"] = 1
                first, second = (("PIXEL_FORMAT", "TEST_PATTERN")
                                 if c["pixel_format"] != gev.RGB8 else
                                 ("TEST_PATTERN", "PIXEL_FORMAT"))
                for name in (first, second):
                    self.gvcp.write_reg(reg[name], c[name.lower()])
                self.gvcp.write_reg(reg["COLOR_CORRECTION"], c["color_correction"])
                self.gvcp.write_reg(reg["GAMMA_SRGB"], c["gamma_srgb"])
                self.gvcp.write_reg(reg["NOISE_REDUCTION"], c["noise_reduction"])
                if c["column_correction"] is not None:
                    self.gvcp.write_reg(reg["COLUMN_CORRECTION"], c["column_correction"])
                self.gvcp.write_reg(reg["BINNING_SKIP_ROWS"], c["skip_rows"])
                if before != [c["binning"], c["digital_binning"]]:
                    self.gvcp.write_reg(reg["BINNING"], c["binning"])
                    self.gvcp.write_reg(reg["DIGITAL_BINNING"], c["digital_binning"])
                    c.update(width=1 << 30, height=1 << 30, offset_x=0, offset_y=0)
                sw, sh = self.gvcp.read_regs(reg["WIDTH_MAX"], reg["HEIGHT_MAX"])
                c["width"] = max(WIDTH_MIN, min(sw, c["width"]) // WIDTH_INC * WIDTH_INC)
                c["height"] = max(HEIGHT_MIN, min(sh, c["height"]) // HEIGHT_INC * HEIGHT_INC)
                c["offset_x"] = max(0, min(sw - c["width"], c["offset_x"])) // WIDTH_INC * WIDTH_INC
                c["offset_y"] = max(0, min(sh - c["height"], c["offset_y"])) // HEIGHT_INC * HEIGHT_INC
                # Offsets go to 0 first: the size may only grow within the sensor.
                for name, value in (("OFFSET_X", 0), ("OFFSET_Y", 0),
                                    ("WIDTH", c["width"]), ("HEIGHT", c["height"]),
                                    ("OFFSET_X", c["offset_x"]), ("OFFSET_Y", c["offset_y"])):
                    self.gvcp.write_reg(reg[name], value)
                fps_max = self.gvcp.read_float(reg["FRAME_RATE_MAX"])
                fps = c["fps"] if fps is None else float(fps)
                fps = fps_max if fps <= 0 else max(1.0, min(fps, fps_max))   # 0: maximum
                self.gvcp.write_float(reg["FRAME_RATE"], fps)
            finally:
                self.read_config()
                if streaming:
                    self.start()

    def heartbeat(self):
        """Keep control of the camera, read its counters, and resume the
        stream after the camera or the link was away."""
        reg = gev.REG
        while not self.closing:
            time.sleep(1.0)
            try:
                with self.lock:
                    ccp, sent, overflows, bad = self.gvcp.read_regs(
                        gev.BS_CCP, reg["FRAMES_SENT"], reg["CAPTURE_OVERFLOWS"],
                        reg["CAPTURE_BAD_FRAMES"])
                    if self.controls:
                        self.read_controls()
                    self.device = dict(frames_sent=sent, overflows=overflows, bad_frames=bad)
                    if not ccp & (gev.CCP_CONTROL | 1):          # the camera dropped us
                        self.gvcp.take_control()
                        self.info = self.gvcp.discover()     # maybe another version
                        self.read_config()
                        self.packet_size = None              # its MTU may be another one
                        self.cores = None                    # and its program
                        if self.want_stream:
                            self.start()
                    elif self.want_stream:
                        gev.open_firewall(self.gvcp, self.rx)
                self.online, self.error = True, ""
            except (TimeoutError, OSError):
                self.online, self.error = False, "The camera does not answer."
            except gev.GevError as e:
                self.online, self.error = True, str(e)

    def close(self):
        self.closing = True
        try:
            with self.lock:
                gev.stop_stream(self.gvcp)
                self.gvcp.release()
        except (TimeoutError, OSError, gev.GevError):
            pass

    # ── Stream ────────────────────────────────────────────────────────────
    def receive(self):
        sock = self.rx.sock
        cur = buf = None
        size = got = 0
        while not self.closing:
            try:
                pkt = sock.recv(65536)
            except socket.timeout:
                continue
            except OSError:                    # Windows: ICMP error on a UDP socket
                continue
            if len(pkt) < 8:
                continue
            _, block, info = struct.unpack_from(">HHI", pkt)
            kind, pid = info >> 24, info & 0xFFFFFF
            self.last_packet = time.monotonic()
            self.stats["packets"] += 1
            if kind == 1 and len(pkt) >= 44:                       # leader
                _, _, _, _, pixfmt, w, h, ox, oy = struct.unpack_from(">HHIIIIIII", pkt, 8)
                if w * h == 0 or w * h > 64 << 20:
                    cur = None
                    continue
                if cur is not None:
                    self.stats["incomplete"] += 1                  # its trailer was lost
                if self.last_block is not None:
                    self.stats["missing"] += (block - self.last_block - 1) % 0xFFFF
                self.last_block = block
                size, got = w * h * (3 if pixfmt == gev.RGB8 else 1), 0
                buf = bytearray(size)
                cur = dict(block=block, width=w, height=h, offset_x=ox, offset_y=oy,
                           pixel_format=pixfmt)
            elif cur is None or block != cur["block"]:
                continue                                           # joined mid-frame
            elif kind == 3:                                        # payload
                n = len(pkt) - 8
                off = (pid - 1) * self.chunk
                if pid >= 1 and off + n <= size:
                    buf[off:off + n] = memoryview(pkt)[8:]
                    got += n
            elif kind == 2:                                        # trailer
                cur["complete"] = got == size
                self.stats["frames"] += 1
                if not cur["complete"]:
                    self.stats["incomplete"] += 1
                with self.frame_cond:
                    self.seq += 1
                    self.frame = (self.seq, cur, buf)
                    self.arrivals = self.arrivals[-19:] + [time.monotonic()]
                    self.frame_cond.notify_all()
                cur = buf = None

    def next_frame(self, after, timeout=2.0):
        """The latest frame once its number differs from `after`, else None."""
        with self.frame_cond:
            self.frame_cond.wait_for(
                lambda: self.frame is not None and self.frame[0] != after, timeout)
            if self.frame is None or self.frame[0] == after:
                return None
            return self.frame

    def state(self):
        now = time.monotonic()
        with self.frame_cond:
            t = [a for a in self.arrivals if now - a < 5.0]
        fps = (len(t) - 1) / (t[-1] - t[0]) if len(t) > 1 and t[-1] > t[0] else 0.0
        hint = self.error
        if not hint and self.want_stream and now - self.stream_started > 3.0 \
                and now - self.last_packet > 3.0:
            hint = ("The camera is streaming, but no packet arrives at "
                    f"{self.local_ip}:{self.rx.port}. ")
            hint += ("Check the firewall of this PC." if self.source_port else
                     "Allow Python in the firewall of this PC (inbound UDP), "
                     "or update camd on the board (make run-camd).")
        return dict(camera=dict(self.info, host=self.host, local_ip=self.local_ip),
                    online=self.online, streaming=self.want_stream, hint=hint,
                    config=self.config, controls=self.controls, firmware=self.updater.progress(),
                    stats=dict(self.stats, fps=round(fps, 2),
                               packet_size=self.chunk + GVSP_OVERHEAD, **self.device))


class NoCamera(Exception):
    """The first line is for the page, the rest for the terminal."""


class CameraLink:
    """The camera, once it answers. The page is there before, above all for the console."""

    def __init__(self, connect):
        """`connect` returns the camera or raises NoCamera."""
        self._connect = connect
        self._closed = threading.Event()
        self.camera = None
        self.problem = ""

    def connect(self):
        try:
            self.camera = self._connect()
        except NoCamera as e:
            self.problem = str(e).partition("\n")[0]
            raise

    def keep_trying(self):
        def search():
            while not self._closed.wait(SEARCH_PAUSE):
                try:
                    self.connect()
                except NoCamera:
                    continue
                if self._closed.is_set():
                    self.camera.close()
                return
        threading.Thread(target=search, daemon=True).start()

    def state(self):
        if self.camera:
            return self.camera.state()
        return dict(camera=None, online=False, streaming=False, hint=self.problem)

    def close(self):
        self._closed.set()
        if self.camera:
            self.camera.close()


class Handler(BaseHTTPRequestHandler):
    link = None                                # these two are set by main()
    console = None
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def reply(self, status, body=b"", ctype="application/json", headers=()):
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        for k, v in headers:
            self.send_header(k, str(v))
        self.end_headers()
        self.wfile.write(body)

    def reply_json(self, obj, status=200):
        self.reply(status, json.dumps(obj).encode())

    def local_request(self):
        """Refuse requests a web page on another site made the browser send. Its name is in
        Origin, or in Host if it has the address of this PC."""
        address = self.headers.get("Host", "")
        origin = self.headers.get("Origin")
        if address.rsplit(":", 1)[0] in ("127.0.0.1", "localhost") and \
                origin in (None, f"http://{address}"):
            return True
        self.close_connection = True           # its data stays unread
        self.reply_json(dict(error="forbidden"), 403)
        return False

    def state(self, **more):
        return dict(self.link.state(), console=self.console.state(), **more)

    def camera(self):
        if not self.link.camera:
            raise TimeoutError("no camera yet")
        return self.link.camera

    def do_GET(self):
        if not self.local_request():
            return
        path, _, query = self.path.partition("?")
        try:
            if path in FILES:
                file, ctype = FILES[path]
                self.reply(200, file.read_bytes(), ctype)
            elif path == "/api/state":
                self.reply_json(self.state())
            elif path == "/api/console":
                self.get_console(query)
            elif path == "/api/commands":
                self.reply_json(list(self.camera().gvcp.log))
            elif path == "/api/firmware":
                self.reply_json(self.camera().updater.state())
            elif path == "/api/registers":
                self.reply_json(self.camera().registers())
            elif path == "/frame":
                self.get_frame(query)
            else:
                self.reply_json(dict(error="not found"), 404)
        except ConnectionError:                        # the page was closed
            self.close_connection = True
        except (gev.GevError, OSError):                # a timeout is an OSError, too
            self.reply_json(dict(error="the camera does not answer"), 504)

    @staticmethod
    def number(query, name):
        try:
            return int(dict(urllib.parse.parse_qsl(query)).get(name, 0))
        except ValueError:
            return 0

    def get_frame(self, query):
        if not self.link.camera:
            time.sleep(1.0)                            # the page asks again at once
            self.reply(204)
            return
        frame = self.link.camera.next_frame(self.number(query, "after"))
        if frame is None:
            self.reply(204)
            return
        seq, h, data = frame
        self.reply(200, data, "application/octet-stream", (
            ("X-Seq", seq), ("X-Block", h["block"]), ("X-Width", h["width"]),
            ("X-Height", h["height"]), ("X-Pixel-Format", h["pixel_format"]),
            ("X-Complete", int(h["complete"]))))

    def get_console(self, query):
        """What the board has written from byte `after` on. Waits up to `wait` seconds for it."""
        start, data = self.console.read(self.number(query, "after"),
                                        max(0, min(self.number(query, "wait"), CONSOLE_WAIT)))
        self.reply(200, data, "application/octet-stream", (("X-Start", start),))

    def do_POST(self):
        if not self.local_request():
            return
        if self.path.startswith("/api/firmware/"):
            return self.post_firmware(self.path.rpartition("/")[2])
        if self.path.startswith("/api/console/"):
            return self.post_console(self.path.rpartition("/")[2])
        if self.path == "/api/color-table":
            return self.post_color_table()
        try:
            body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or "{}")
            if self.path == "/api/start":
                self.camera().start()
            elif self.path == "/api/stop":
                self.camera().stop()
            elif self.path == "/api/config":
                self.camera().configure(body)
            elif self.path == "/api/controls":
                self.camera().set_controls(body)
            else:
                self.reply_json(dict(error="not found"), 404)
                return
            self.reply_json(self.state())
        except gev.GevError as e:
            names = {gev.INVALID_PARAMETER: "the camera rejected a value",
                     gev.WRITE_PROTECT: "the automatic sets this value",
                     gev.BUSY: "the camera is busy", gev.ACCESS_DENIED: "access denied"}
            self.reply_json(self.state(error=names.get(e.status, str(e))), 400)
        except (TimeoutError, OSError):
            self.reply_json(self.state(error="the camera does not answer"), 504)
        except (ValueError, TypeError, AttributeError) as e:
            self.reply_json(self.state(error=f"bad request: {e}"), 400)

    def post_console(self, action):
        try:
            size = int(self.headers.get("Content-Length", 0))
            if not 0 <= size <= console.INPUT_MAX:
                self.close_connection = True
                raise console.ConsoleError("Too much text at once.")
            body = self.rfile.read(size)
            if action == "input":              # the bytes as they are
                self.console.write(body)
            elif action == "open":
                self.console.open(str(json.loads(body or "{}").get("port") or ""))
            elif action == "close":
                self.console.close()
            else:
                return self.reply_json(dict(error="not found"), 404)
            self.reply_json(self.console.state())
        except (console.ConsoleError, ValueError, AttributeError) as e:
            self.reply_json(dict(self.console.state(), error=str(e)), 400)

    def post_color_table(self):
        try:
            size = int(self.headers.get("Content-Length", 0))
            if not 0 <= size <= color_table.MAX_SIZE:
                self.close_connection = True   # it stays unread
                raise FileError("this file is too large for a color table")
            cube = self.rfile.read(size)
            self.camera().set_color_table(cube)
            self.reply_json(self.state())
        except (FileError, ValueError, gev.GevError) as e:
            self.reply_json(self.state(error=str(e)), 400)
        except OSError:
            self.reply_json(self.state(error="the camera does not answer"), 504)

    def post_firmware(self, action):
        if not self.link.camera:
            self.close_connection = True       # the package stays unread
            return self.reply_json(dict(error="the camera does not answer"), 504)
        updater = self.link.camera.updater
        try:
            size = int(self.headers.get("Content-Length", 0))
            if not 0 <= size <= firmware.MAX_PACKAGE:
                self.close_connection = True
                raise firmware.FirmwareError("this file is too large for an update package")
            body = self.rfile.read(size)
            if action == "package":            # the file as it is
                updater.load(body)
            elif action == "install":
                updater.start()
            else:
                return self.reply_json(dict(error="not found"), 404)
            self.reply_json(updater.state())
        except (firmware.FirmwareError, ValueError) as e:
            self.reply_json(dict(updater.state(), error=str(e)), 400)


class Server(ThreadingHTTPServer):
    # On Windows this option lets a second viewer open the same port, and the browser
    # then reaches either of them. Elsewhere it only allows a quick restart.
    allow_reuse_address = sys.platform != "win32"


def is_this_pc(host):
    return host == "localhost" or host.startswith("127.")


def find_camera(port):
    cams = gev.discover_all(port)
    if not cams:
        ips = ", ".join(gev.local_ips()) or "none"
        raise NoCamera("No camera found.\n"
                       f"  Addresses of this PC: {ips}\n"
                       "  The PC needs an address in the camera's subnet (for a board at\n"
                       "  192.168.10.2, set the network adapter to 192.168.10.1, mask\n"
                       "  255.255.255.0), and camd must run on the board.\n"
                       "  If the firewall hides the answer, name the camera: --host <ip>")
    for cam in cams:
        print(f"Found {cam['manufacturer']} {cam['model']} at {cam['addr']}")
    return cams[0]["addr"]


def open_camera(args):
    """Find the camera, take control of it and start the stream."""
    host = args.host or find_camera(args.port)
    try:
        cam = Camera(host, args.port, args.packet_size)
    except gev.GevError as e:
        raise NoCamera(f"{host} is controlled by another application. Close it."
                       if e.status == gev.ACCESS_DENIED else f"{host} refuses: {e}") from None
    except OSError:                            # a timeout, or no way to this address
        raise NoCamera(f"No answer from {host}:{args.port}.\n" + (
            "  This is the address of this PC, for the simulated camera: start it with `make sim`.\n"
            "  For a real camera name the board: make viewer BOARD=<address>" if is_this_pc(host) else
            "  Is camd running, and is this PC in the camera's subnet?")) from None
    c = cam.config
    print(f"Camera {cam.info['model']} at {host}: {c['width']}x{c['height']}, "
          f"{c['fps']:g} fps (max {c['fps_max']:g}); receiving on {cam.local_ip}:{cam.rx.port}")
    if not args.no_start:
        try:
            cam.start()
        except (OSError, gev.GevError) as e:
            print(f"The stream does not start: {e}. Try the button on the page.")
            return cam
        size = cam.chunk + GVSP_OVERHEAD
        print(f"Packets of {size} bytes" + (
            "" if size > gev.PACKET_SIZE or args.packet_size else
            ". Larger ones do not arrive: for the full frame rate switch on jumbo frames "
            "(4 KB or more) in the settings of this PC's network adapter"))
    return cam


def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--host", help="camera address (default: search every interface)")
    p.add_argument("--port", type=int, default=gev.GVCP_PORT, help="GVCP port")
    p.add_argument("--http-port", type=int, default=8018, help="port of the viewer page")
    p.add_argument("--packet-size", type=int,
                   help="GVSP packet size (default: the largest that arrives here)")
    p.add_argument("--serial", default="", metavar="PORT",
                   help="serial port of the console, e.g. COM3 (default: the first one with a chip of FTDI)")
    p.add_argument("--no-browser", action="store_true", help="do not open the page")
    p.add_argument("--no-start", action="store_true", help="do not start the stream")
    args = p.parse_args()

    link = CameraLink(lambda: open_camera(args))
    serial_console = console.Console(args.serial)
    Handler.link, Handler.console = link, serial_console
    try:
        server = Server(("127.0.0.1", args.http_port), Handler)
    except OSError as e:
        sys.exit(f"Cannot serve on port {args.http_port} ({e}). Is another viewer running? "
                 "Stop it, or try --http-port.")
    server.daemon_threads = True
    signal.signal(signal.SIGTERM, lambda *_: (_ for _ in ()).throw(KeyboardInterrupt()))
    try:
        try:
            link.connect()
        except NoCamera as e:
            if args.host and is_this_pc(args.host):
                sys.exit(str(e))               # the simulation has no console
            print(f"{e}\nThe viewer goes on trying. Its serial console shows what the board does.")
            link.keep_trying()
        url = f"http://127.0.0.1:{args.http_port}/"
        print(f"Viewer: {url}   (Ctrl+C to stop)")
        if not args.no_browser:
            webbrowser.open(url)
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        serial_console.close()
        if link.camera:
            print("\nStream stopped, camera released.")
        link.close()


if __name__ == "__main__":
    main()
