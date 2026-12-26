#!/usr/bin/env python3
"""Updates from end to end: the real led_server, compiled for this PC, behind the real HTTP
server. Only loading the FPGA is simulated. Run with `make test`; the tests of the library
are in common/software/firmware_update/.
"""

import pathlib
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest

HERE = pathlib.Path(__file__).resolve().parent
PHASE = HERE.parent
for folder in (PHASE.parent / "common" / "software", PHASE / "client", HERE):
    sys.path.insert(0, str(folder))

import ota_client  # noqa: E402
import ota_daemon  # noqa: E402
import pack_bundle  # noqa: E402
from firmware_update import pack  # noqa: E402
from firmware_update.signature import PublicKey  # noqa: E402
from firmware_update.slots import SlotManager  # noqa: E402

RBF = b"COMPRESSED_CYCLONEV_RBF" * 64


class LocalProduct(ota_daemon.LedProduct):
    """led_server as a program of this PC, with a file in place of the FPGA registers."""

    def __init__(self, udp_port, memory):
        super().__init__(udp_port)
        self.memory, self.process, self.loaded = memory, None, None

    def stop(self):
        if self.process:
            self.process.terminate()
            self.process.communicate(timeout=3)
            self.process = None
        return True, "stopped"

    def load_fpga(self, folder):
        assert self.process is None
        self.loaded = pathlib.Path(folder).name
        good = not pathlib.Path(folder, "de10_nano.rbf").read_bytes().startswith(b"UNCOMPRESSED_INVALID")
        return good, "loaded" if good else "CONF_DONE does not come"

    def start(self, folder):
        self.process = subprocess.Popen(
            [f"{folder}/led_server", "--port", str(self.udp_port), "--mock-mem", self.memory],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        time.sleep(0.15)
        return self.process.poll() is None, "started"

    def check_health(self):
        return ota_daemon.probe_led_server(self.udp_port, attempts=4)


class OtaTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        folder = tempfile.TemporaryDirectory()
        cls.addClassCleanup(folder.cleanup)
        cls.dir = pathlib.Path(folder.name)

        def build(name, *settings):
            subprocess.check_call(["make", "-s", "-C", PHASE / "software" / "led_server",
                                   f"OUT={cls.dir / name}", *settings])
            return (cls.dir / name / "led_server").read_bytes()
        cls.apps = {"1.0.0": build("v1", "APP_VERSION=1.0.0", "STARTUP_PATTERN=0x0F"),
                    "2.0.0": build("v2", "APP_VERSION=2.0.0", "STARTUP_PATTERN=0xA5"),
                    "2.0.0-broken": build("crash", "APP_VERSION=2.0.0-broken", "CRASH=1")}
        cls.key, cls.foreign = cls.dir / "key.pem", cls.dir / "foreign.pem"
        for key in (cls.key, cls.foreign):
            pack.make_key(key)
        (cls.dir / "key.json").write_text(pack.public_key(cls.key))

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
        self.product = LocalProduct(port, f"{folder.name}/memory")
        self.addCleanup(self.product.stop)
        self.mgr = SlotManager(f"{folder.name}/firmware", self.product,
                               PublicKey.load(self.dir / "key.json"))
        self.assertEqual(self.mgr.apply(self.bundle("1.0.0"))["status"], "committed")
        self.server = ota_daemon.Server(("::", 0), ota_daemon.make_handler(self.mgr))
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        threading.Thread(target=self.server.serve_forever, args=(0.05,), daemon=True).start()
        self.url = f"http://127.0.0.1:{self.server.server_port}"

    def bundle(self, version, key=None, **faults):
        return pack_bundle.create_bundle(key or self.key, RBF, self.apps[version], version, **faults)

    def push(self, bundle, code, status):
        got, answer = ota_client.http_json_request(f"{self.url}/update", "POST", bundle)
        self.assertEqual((got, answer["status"]), (code, status), answer)
        return answer

    def assertRuns(self, version, pattern):
        _, status = ota_client.http_json_request(f"{self.url}/status")
        self.assertEqual((status["active_version"], status["active_slot"]),
                         (version, self.product.loaded))
        self.assertEqual(self.product.check_health().details, {"led_pattern": pattern})

    def test_update(self):
        self.assertRuns("1.0.0", "0x0F")
        self.assertEqual(self.push(self.bundle("2.0.0"), 200, "committed")["led_pattern"], "0xA5")
        self.assertRuns("2.0.0", "0xA5")

    def test_rejected(self):
        """The running program is not even stopped."""
        self.push(self.bundle("2.0.0"), 200, "committed")
        process = self.product.process
        for name, bundle in (("corrupt", self.bundle("2.0.0", corrupt_payload=True)),
                             ("foreign", self.bundle("2.0.0", key=self.foreign)),
                             ("old", self.bundle("1.0.0"))):
            with self.subTest(name):
                self.push(bundle, 400, "rejected")
        self.assertIs(self.product.process, process)
        self.assertRuns("2.0.0", "0xA5")

    def test_rolled_back(self):
        for name, bundle, stage in (("bad rbf", self.bundle("2.0.0", bad_rbf=True), "fpga_programming"),
                                    ("crash", self.bundle("2.0.0-broken"), "app_start")):
            with self.subTest(name):
                answer = self.push(bundle, 422, "rolled_back")
                self.assertEqual((answer["failed_stage"], answer["led_pattern"]), (stage, "0x0F"))
                self.assertRuns("1.0.0", "0x0F")

    def test_requests_that_make_no_sense(self):
        for method, path, code in (("GET", "/", 404), ("POST", "/recover", 404), ("POST", "/update", 413)):
            with self.subTest(path):
                self.assertEqual(ota_client.http_json_request(self.url + path, method, b"" if method == "POST" else None)[0], code)


if __name__ == "__main__":
    unittest.main(verbosity=2)
