#!/usr/bin/env python3
"""The update service with the real camd in --sim mode (make test). The FPGA is simulated."""

import json
import pathlib
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent
PHASE = HERE.parents[1]
for folder in (PHASE.parent / "common" / "software", PHASE / "client", HERE):
    sys.path.insert(0, str(folder))

import camera_update  # noqa: E402
import camera_files  # noqa: E402
import firmware  # noqa: E402
import gev  # noqa: E402
import viewer  # noqa: E402
from firmware_update import local_server, pack  # noqa: E402
from firmware_update.signature import PublicKey  # noqa: E402
from firmware_update.slots import SlotManager  # noqa: E402

CAMD = (PHASE / "build" / "host" / "camd").read_bytes()


class SimulatedCamera(camera_update.CameraProduct):
    def stop(self):
        if self.process:
            self.process.terminate()
            self.process.wait(5)
            self.process = None
        return True, "stopped"

    def load_fpga(self, folder):
        assert self.process is None
        return pathlib.Path(folder, "de10_nano.rbf").read_bytes() == b"design", "loaded"

    def start(self, folder):
        return self._start_camd([f"{folder}/camd", "--sim", "-p", str(self.port), "-W", "640", "-H", "480",
                                 "--update-socket", f"{self.root.parent}/socket"], timeout=5)


class CameraUpdateTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.dir = pathlib.Path(folder.name)
        pack.make_key(self.dir / "key.pem")
        (self.dir / "key.json").write_text(pack.public_key(self.dir / "key.pem"))
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
        self.product = SimulatedCamera(self.dir / "slots", log=str(self.dir / "camd.log"), port=port)
        self.addCleanup(self.product.stop)
        self.mgr = SlotManager(self.dir / "slots", self.product, PublicKey.load(self.dir / "key.json"))
        self.socket = str(self.dir / "socket")
        server = local_server.make_server(self.socket, self.mgr)
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        threading.Thread(target=server.serve_forever, args=(0.05,), daemon=True).start()

    def package(self, version, camd=CAMD, design=b"design", key="key.pem"):
        return pack.make_package(self.dir / key, "cvsoc-camera", version,
                                 {"de10_nano.rbf": design, "camd": camd})

    def install(self, version, **files):
        path = self.dir / "update.tar"
        path.write_bytes(self.package(version, **files))
        return local_server.request(self.socket, command="install", package=str(path))

    def test_install_update_and_failures(self):
        first = self.install("1.0.0")
        self.assertEqual((first["status"], first["camera_version"][:5]), ("committed", "camd "), first)
        self.assertEqual(self.install("1.1.0")["status"], "committed")
        for name, stage, more in (("no program", "app_start", dict(camd=b"\x7fELF")),
                                  ("ends at once", "app_start", dict(camd=b"#!/bin/sh\necho no sensor; exit 3\n")),
                                  ("bad design", "fpga_programming", dict(design=b"other")),
                                  ("does not answer", "app_health_check",
                                   dict(camd=b"#!/bin/sh\necho GVCP on UDP\nexec sleep 60\n"))):
            with self.subTest(name):
                answer = self.install("1.2.0", **more)
                self.assertEqual((answer["status"], answer["failed_stage"], answer["recovery_healthy"]),
                                 ("rolled_back", stage, True), answer)
                self.assertTrue(self.product.check_health().ok)
        self.assertEqual(self.install("1.0.0")["failed_stage"], "version")
        status = local_server.request(self.socket, command="status")
        self.assertEqual((status["active_version"], status["last_result"]["status"], status["busy"]),
                         ("1.1.0", "rejected", False))

    def connect(self):
        cam = gev.Gvcp("127.0.0.1", self.product.port)
        self.addCleanup(cam.close)
        return cam

    def test_update_through_the_camera(self):
        self.assertEqual(self.install("1.0.0")["status"], "committed")
        pack.make_key(self.dir / "foreign.pem")
        cam, seen = self.connect(), []
        files = camera_files.Files(cam)
        with self.assertRaises(gev.GevError) as refused:       # like every other setting
            firmware.read_status(files)
        self.assertEqual(refused.exception.status, gev.ACCESS_DENIED)
        cam.take_control()
        for status, version, package in (
                ("rejected", "1.0.0", self.package("1.1.0", key="foreign.pem")),
                ("rejected", "1.0.0", self.package("0.9.0")),
                ("committed", "1.1.0", self.package("1.1.0", design=b"design")),
                ("rolled_back", "1.1.0", self.package("1.2.0", camd=b"#!/bin/sh\nexit 3\n")),
                ("rejected", "1.1.0", b"no package"), ("committed", "1.2.0", self.package("1.2.0"))):
            with self.subTest(status=status, version=version):
                result = firmware.install(files, package, lambda *a: seen.append(a), cam.take_control)
                self.assertEqual((result["status"], result["active_version"]), (status, version), result)
                self.assertIn(version, firmware.result_text(result))
        self.assertEqual([p for phase, p, _ in seen if phase == "sending"][:1], [0])
        self.assertEqual(max(p for _, p, _ in seen), 100)
        self.assertEqual(firmware.read_status(files)["active_version"], "1.2.0")

    def test_rules_of_the_files(self):
        self.assertEqual(self.install("1.0.0")["status"], "committed")
        cam = self.connect()
        cam.take_control()
        files = camera_files.Files(cam)
        update, status = camera_files.FIRMWARE_UPDATE, camera_files.FIRMWARE_STATUS

        def start():
            cam.write_reg(gev.REG["FIRMWARE_INSTALL"], 1)
        with self.assertRaises(gev.GevError):                  # nothing to install
            start()
        self.assertFalse(files.open(update, camera_files.MODE_READ))
        self.assertFalse(files.open(status, camera_files.MODE_WRITE))
        with self.assertRaises(firmware.FirmwareError):        # not open
            files.write(update, b"data")
        self.assertTrue(files.open(update, camera_files.MODE_WRITE))
        self.assertTrue(files.open(status, camera_files.MODE_READ))    # also while a package arrives
        files.write(update, b"12345678")
        for offset, length, good in ((9, 4, False), (8, 4, True), (0, 4, True)):    # 9: a gap
            worked, count, size = files._execute(update, camera_files.WRITE, (gev.REG["FILE_OFFSET"], offset),
                                                 (gev.REG["FILE_LENGTH"], length))
            self.assertEqual((worked, count), (good, length if good else 0))
        self.assertEqual(size, 12)
        with self.assertRaises(gev.GevError):                  # not closed yet
            start()
        self.assertTrue(files.close(update))
        self.assertTrue(files.close(update))                   # a repeated command
        self.assertEqual(json.loads(files.read(status))["active_version"], "1.0.0")
        start()
        start()                                                # repeated: installs once
        deadline = time.monotonic() + 5
        while not self.mgr.last_result and time.monotonic() < deadline:
            time.sleep(0.05)
        time.sleep(0.3)
        self.assertEqual((self.mgr.last_result["status"], self.mgr.finished), ("rejected", 1 + 1))
        self.assertEqual((self.dir / "socket.package").stat().st_mode & 0o777, 0o600)

    def test_button_of_the_viewer(self):
        self.assertEqual(self.install("1.0.0")["status"], "committed")
        cam = viewer.Camera("127.0.0.1", self.product.port, 1500)
        self.addCleanup(cam.close)
        link = viewer.CameraLink(connect=lambda: cam)
        link.connect()
        handler = type("Handler", (viewer.Handler,), dict(link=link, console=viewer.console.Console()))
        server = viewer.Server(("127.0.0.1", 0), handler)
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        threading.Thread(target=server.serve_forever, args=(0.05,), daemon=True).start()
        page = f"http://127.0.0.1:{server.server_port}"

        def ask(path, data=None, **headers):
            try:
                with urllib.request.urlopen(urllib.request.Request(page + path, data, headers)) as r:
                    return r.status, json.load(r)
            except urllib.error.HTTPError as e:
                with e:
                    return e.code, json.load(e)
        cam.start()
        self.assertEqual(ask("/api/firmware")[1]["camera"]["active_version"], "1.0.0")
        code, answer = ask("/api/firmware/install", b"")
        self.assertEqual((code, answer["error"]), (400, "no package chosen"))
        self.assertEqual(ask("/api/firmware/package", b"a picture")[0], 400)
        # Not from another web page, also if it knows the address
        self.assertEqual(ask("/api/firmware/package", b"x", Origin="http://example.org")[0], 403)
        code, answer = ask("/api/firmware/package", self.package("1.1.0"), Origin=page)
        self.assertEqual((code, answer["package"]["version"]), (200, "1.1.0"))
        self.assertEqual(ask("/api/firmware/install", b"")[0], 200)
        self.assertEqual(ask("/api/firmware/install", b"")[1]["error"], "an update is under way")
        deadline = time.monotonic() + 20
        while cam.updater.running and time.monotonic() < deadline:
            self.assertIn(ask("/api/state")[1]["firmware"]["phase"], ("sending", "installing", "done"))
            time.sleep(0.1)
        answer = ask("/api/firmware")[1]
        self.assertEqual((answer["phase"], answer["message"], answer["camera"]["active_version"]),
                         ("done", "The camera runs version 1.1.0 now.", "1.1.0"))
        before = cam.stats["frames"]                           # the stream goes on by itself
        while cam.stats["frames"] < before + 5 and time.monotonic() < deadline:
            time.sleep(0.1)
        self.assertGreaterEqual(cam.stats["frames"], before + 5)

    def test_a_camd_that_somebody_else_stops_does_not_stay(self):
        self.assertEqual(self.install("1.0.0")["status"], "committed")
        process = self.product.process
        process.kill()
        deadline = time.monotonic() + 3
        while self.product.process and time.monotonic() < deadline:
            self.product.collect()
        self.assertIsNone(self.product.process)
        self.assertFalse(self.product.check_health().ok)

    def test_the_cores_are_stopped_by_whichever_camd_can(self):
        slots = self.dir / "slots"
        product = camera_update.CameraProduct(slots)
        self.assertFalse(product._stop_cores()[0])             # then nothing is loaded
        for slot, code in (("slot_a", "exit 3"), ("slot_b", 'test "$1" = --stop-fpga')):
            (slots / slot / "camd").write_text(f"#!/bin/sh\n{code}\n")
            (slots / slot / "camd").chmod(0o755)
        self.assertTrue(product._stop_cores()[0])

    def test_socket(self):
        self.assertEqual(pathlib.Path(self.socket).stat().st_mode & 0o777, 0o600)
        self.assertIn("error", local_server.request(self.socket, command="nonsense"))
        self.assertIn("error", local_server.request(self.socket, command="install", package="/no/file"))
        with socket.socket(socket.AF_UNIX) as s:
            s.connect(self.socket)
            s.sendall(b"no json\n")
            self.assertIn(b"error", s.recv(1000))

    def test_pictures(self):
        """Pictures count only if they are whole, and only if new ones arrive."""
        class Camera:
            def __init__(self, frames, bad):
                self.values, self.step = [10, 5], (frames, bad)
            def read_regs(self, *_):
                self.values = [v + s for v, s in zip(self.values, self.step)]
                return self.values
        new = camera_update.CameraProduct._new_pictures
        self.assertTrue(new(Camera(1, 0), 1))
        self.assertFalse(new(Camera(1, 1), 0.3))
        self.assertFalse(new(Camera(0, 0), 0.3))
        class Old:
            def read_regs(self, *_):
                raise gev.GevError(gev.INVALID_ADDRESS, "")
        self.assertFalse(new(Old(), 0.3))

    def test_runs_with_the_python_of_the_board(self):
        """Buildroot's Python has no ssl, zlib, bz2, lzma and xml here."""
        code = ("import sys\nfor m in ('ssl', '_ssl', 'zlib', 'bz2', 'lzma', '_bz2', '_lzma', 'xml'): sys.modules[m] = None\n"
                "import camera_update, firmware_update.bundle")
        path = ":".join(map(str, (HERE, PHASE / "client", PHASE.parent / "common" / "software")))
        subprocess.run([sys.executable, "-c", code], check=True, env={"PYTHONPATH": path})


if __name__ == "__main__":
    unittest.main()
