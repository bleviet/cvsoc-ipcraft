#!/usr/bin/env python3
"""Tests of the update library with a product that exists only here (make test)."""

import hashlib
import io
import json
import logging
import os
import pathlib
import sys
import tarfile
import tempfile
import threading
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))

from firmware_update import pack, slots  # noqa: E402
from firmware_update.bundle import BundleError, read_package, version_number  # noqa: E402
from firmware_update.signature import PublicKey  # noqa: E402


class PowerCut(BaseException):
    """Ends the service at once, like a power cut: nothing catches it."""


class Fake(slots.Product):
    """The content of the files says how the version behaves."""
    name, files, executables = "fake", ("design.rbf", "program"), ("program",)

    def __init__(self):
        self.running = self.loaded = None
        self.log, self.stops, self.cut_at = [], True, None

    def step(self, name):
        self.log.append(name)
        if self.cut_at == name:
            raise PowerCut(name)

    def stop(self):
        self.step("stop")
        if self.stops:
            self.running = None
        return self.stops, "stop"

    def load_fpga(self, folder):
        self.step("load")
        assert self.running is None, "loading while the program runs"
        self.loaded = pathlib.Path(folder, "design.rbf").read_bytes()
        return b"bad design" not in self.loaded, "load"

    def start(self, folder):
        self.step("start")
        program = pathlib.Path(folder, "program")
        assert os.access(program, os.X_OK)
        self.running = program.read_bytes()
        if b"raises" in self.running:
            raise OSError("cannot run")
        return b"crash" not in self.running, "start"

    def check_health(self):
        self.step("health")
        text = self.running or b""
        works = frozenset(w for w in ("camera", "network") if w.encode() in text)
        return slots.Health(bool(text) and b"sick" not in text, "health", works, {"text": text.decode()})


class UpdateTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.keys = tempfile.TemporaryDirectory()
        cls.key, cls.wrong_key = (os.path.join(cls.keys.name, n) for n in ("a.pem", "b.pem"))
        for path in (cls.key, cls.wrong_key):
            pack.make_key(path)
        public = os.path.join(cls.keys.name, "a.json")
        pathlib.Path(public).write_text(pack.public_key(cls.key))
        cls.public = PublicKey.load(public)

    @classmethod
    def tearDownClass(cls):
        cls.keys.cleanup()

    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.product = Fake()
        self.mgr = self.manager()
        self.assertEqual(self.mgr.apply(self.package("1.0.0"))["status"], "committed")
        self.product.log.clear()

    def manager(self, **options):
        """A new one reads everything from the card, as after a restart."""
        return slots.SlotManager(self.dir.name, self.product, self.public, **options)

    def package(self, version="2.0.0", program=None, design=b"design", key=None, product="fake", **more):
        program = program or f"v{version} camera network".encode()
        return pack.make_package(key or self.key, product, version,
                                 {"design.rbf": design, "program": program}, **more)

    def assertRuns(self, version):
        self.assertEqual(self.product.running, f"v{version} camera network".encode())
        self.assertEqual(self.mgr.status()["active_version"], version)
        self.assertEqual(os.readlink(self.mgr.active_link), self.mgr.state["active_slot"])
        self.assertIsNone(self.mgr.state["pending_slot"])

    def assertRejected(self, package, stage):
        result = self.mgr.apply(package)
        self.assertEqual((result["status"], result["failed_stage"]), ("rejected", stage), result)
        self.assertNotIn("stop", self.product.log)             # nothing was interrupted
        self.assertRuns("1.0.0")

    # ── Packages ──────────────────────────────────────────────────────────
    def test_signature(self):
        message = b"message"
        good = pack.openssl("dgst", "-sha256", "-sign", self.key, data=message)
        self.assertTrue(self.public.verify(message, good))
        size = len(good)
        for name, data, signature in (
                ("other message", b"messagf", good),
                ("one bit", message, good[:-1] + bytes([good[-1] ^ 1])),
                ("other key", message, pack.openssl("dgst", "-sha256", "-sign", self.wrong_key, data=message)),
                ("other hash", message, pack.openssl("dgst", "-sha512", "-sign", self.key, data=message)),
                ("empty", message, b""), ("zero", message, bytes(size)), ("short", message, good[1:]),
                ("long", message, b"\0" + good),
                ("plus n", message, (int.from_bytes(good, "big") + self.public.n).to_bytes(size + 1, "big"))):
            with self.subTest(name):
                self.assertFalse(self.public.verify(data, signature))

    def test_signature_with_garbage_after_the_hash(self):
        """The classic forgery: a short padding, and the rest of the block is arbitrary.
        Made with the private key here, because e = 65537 leaves no other way."""
        import hashlib
        from firmware_update.signature import SHA256_INFO
        size = (self.public.n.bit_length() + 7) // 8
        block = b"\0\1" + b"\xff" * 8 + b"\0" + SHA256_INFO + hashlib.sha256(b"m").digest()
        block = block.ljust(size, b"x")
        # "Decrypting" is the plain operation with the private key.
        signature = pack.openssl("pkeyutl", "-decrypt", "-inkey", self.key,
                                 "-pkeyopt", "rsa_padding_mode:none", data=block)
        self.assertEqual(pow(int.from_bytes(signature, "big"), self.public.e, self.public.n),
                         int.from_bytes(block, "big"))
        self.assertFalse(self.public.verify(b"m", signature))

    def test_weak_keys_are_refused(self):
        for n, e in ((1 << 1023 | 1, 65537), (self.public.n, 3), (self.public.n, 65538)):
            with self.assertRaises(ValueError):
                PublicKey(n, e)

    def test_a_key_is_never_replaced(self):
        with self.assertRaises(FileExistsError):
            pack.make_key(self.key)
        self.assertEqual(os.stat(self.key).st_mode & 0o777, 0o600)

    def test_versions(self):
        self.assertEqual(version_number("1.10.3-test"), (1, 10, 3))
        for bad in ("", "1.2", "1.2.3.4", "v1.2.3", "1.2.x", "1.2.3456789"):
            with self.assertRaises(BundleError):
                version_number(bad)

    def test_rejected_packages(self):
        def damage(files):
            files["design.rbf"] = b"desigm"
        def shorten(files):
            files["program"] = files["program"][:-1]
        for name, package, stage in (
                ("other key", self.package(key=self.wrong_key), "signature"),
                ("damaged", self.package(after_signing=damage), "checksum"),
                ("shortened", self.package(after_signing=shorten), "checksum"),
                ("file missing", self.package(after_signing=lambda f: f.pop("program")), "checksum"),
                ("other product", self.package(product="other"), "product"),
                ("older", self.package("0.9.9"), "version"),
                ("cut off", self.package()[:3000], "archive"),
                ("no tar", b"hello", "archive"), ("nothing", b"", "archive")):
            with self.subTest(name):
                self.assertRejected(package, stage)

    def test_changed_manifest(self):
        """Without the key nobody can change a version or a checksum."""
        manifest, files = read_package(self.package(), self.public, self.product)
        files["manifest.json"] = files["manifest.json"].replace(b"2.0.0", b"9.0.0")
        self.assertRejected(self.tar(files), "signature")
        del files["manifest.sig"]
        self.assertRejected(self.tar(files), "signature")

    def test_signed_file_names_cannot_leave_the_slot(self):
        for name in ("../evil", "/etc/evil", "a/b", ".hidden", "manifest.sig", ""):
            with self.subTest(name):
                package = pack.make_package(self.key, "fake", "2.0.0", {
                    "design.rbf": b"d", "program": b"p", name: b"evil"})
                result = self.mgr.apply(package)
                self.assertEqual(result["status"], "rejected", result)

    def test_unsigned_extras_are_not_installed(self):
        def add(files):
            files["extra"] = b"not signed"
            files["../outside"] = b"not signed"
        self.assertEqual(self.mgr.apply(self.package(after_signing=add))["status"], "committed")
        self.assertEqual(sorted(os.listdir(self.mgr.folder("slot_a"))),
                         ["design.rbf", "manifest.json", "manifest.sig", "program"])
        self.assertFalse(pathlib.Path(self.dir.name, "outside").exists())

    def test_files_with_holes_do_not_fill_the_memory(self):
        """Not signed, 2 KB as a package, and 1 GB as soon as somebody reads the file."""
        old = tarfile.TarInfo("program")
        old.type, old.size = tarfile.GNUTYPE_SPARSE, 512
        header = bytearray(old.tobuf(tarfile.GNU_FORMAT))
        header[386:410] = b"%011o\0%011o\0" % (0, 512)        # one piece of data at 0
        header[483:495] = b"%011o\0" % (1 << 30)              # the real size
        header[148:156] = b"%06o\0 " % (sum(header[:148]) + 8 * 32 + sum(header[156:512]))
        new = tarfile.TarInfo("program")
        new.size = 512
        new.pax_headers = {"GNU.sparse.map": "0,512", "GNU.sparse.size": str(1 << 30)}
        for name, start in (("old", bytes(header)), ("new", new.tobuf(tarfile.PAX_FORMAT))):
            with self.subTest(name):
                package = start + bytes(512 + 1024)
                with tarfile.open(fileobj=io.BytesIO(package)) as tar:
                    self.assertEqual(tar.next().size, 1 << 30)     # the attack is a real one
                with self.assertRaisesRegex(BundleError, "plain file"):
                    read_package(package, self.public, self.product)

    def test_the_same_file_twice(self):
        _, files = read_package(self.package(), self.public, self.product)
        self.assertRejected(self.tar(files, files), "archive")

    @staticmethod
    def tar(*parts):
        out = io.BytesIO()
        with tarfile.open(fileobj=out, mode="w") as tar:
            for files in parts:
                for name, data in files.items():
                    info = tarfile.TarInfo(name)
                    info.size = len(data)
                    tar.addfile(info, io.BytesIO(data))
        return out.getvalue()

    # ── Updates ───────────────────────────────────────────────────────────
    def test_update(self):
        result = self.mgr.apply(self.package())
        self.assertEqual((result["status"], result["ok"], result["text"]),
                         ("committed", True, "v2.0.0 camera network"))
        self.assertRuns("2.0.0")
        self.mgr = self.manager()                              # it is on the card, too
        self.assertRuns("2.0.0")

    def test_downgrade_only_if_allowed(self):
        self.mgr = self.manager(allow_downgrade=True)
        self.assertEqual(self.mgr.apply(self.package("0.1.0"))["status"], "committed")

    def test_rollback(self):
        for name, stage, package in (
                ("design", "fpga_programming", self.package(design=b"bad design")),
                ("crash", "app_start", self.package(program=b"crash camera network")),
                ("exception", "app_start", self.package(program=b"raises camera network")),
                ("sick", "app_health_check", self.package(program=b"sick camera network")),
                ("camera lost", "app_health_check", self.package(program=b"v2 network"))):
            with self.subTest(name):
                result = self.mgr.apply(package)
                self.assertEqual((result["status"], result["failed_stage"], result["recovery_healthy"]),
                                 ("rolled_back", stage, True), result)
                self.assertRuns("1.0.0")

    def test_what_did_not_work_before_is_not_demanded(self):
        """Without a sensor on the board an update is still possible."""
        self.assertEqual(self.mgr.apply(self.package("1.1.0", b"v1 network"))["status"], "rolled_back")
        self.product.running = b"network"                      # the sensor was unplugged
        self.assertEqual(self.mgr.apply(self.package("1.1.0", b"v1 network"))["status"], "committed")

    def test_program_that_does_not_stop(self):
        self.product.stops = False
        result = self.mgr.apply(self.package())
        self.assertEqual((result["status"], result["failed_stage"]), ("rejected", "stop"))
        self.assertNotIn("load", self.product.log)             # that would hang the board
        self.assertRuns("1.0.0")

    def test_only_the_package_that_was_meant(self):
        package = self.package()
        result = self.mgr.apply(package, hashlib.sha256(b"another one").hexdigest())
        self.assertEqual((result["status"], result["failed_stage"]), ("rejected", "package"))
        self.assertRuns("1.0.0")
        self.assertEqual(self.mgr.apply(package, hashlib.sha256(package).hexdigest())["status"], "committed")

    def test_one_update_at_a_time(self):
        inside, go_on = threading.Event(), threading.Event()
        stop = self.product.stop
        def slow_stop():
            inside.set()
            go_on.wait(5)
            return stop()
        self.product.stop = slow_stop
        first = threading.Thread(target=self.mgr.apply, args=(self.package(),))
        first.start()
        inside.wait(5)
        self.assertEqual(self.mgr.apply(self.package("3.0.0"))["status"], "busy")
        status = self.mgr.status()
        self.assertEqual((status["busy"], status["step"]), (True, "Stopping the running version"))
        go_on.set()
        first.join(5)
        self.assertRuns("2.0.0")
        self.assertFalse(self.mgr.status()["busy"])

    # ── Power cuts and damaged cards ──────────────────────────────────────
    def test_power_cut_at_every_step(self):
        for step in ("health", "stop", "load", "start"):
            with self.subTest(step):
                self.product.cut_at = step
                with self.assertRaises(PowerCut):
                    self.mgr.apply(self.package())
                self.product.cut_at = self.product.running = None
                self.mgr = self.manager()
                self.assertTrue(self.mgr.boot()["ok"])
                self.assertRuns("1.0.0")

    def test_power_cut_while_writing(self):
        write, written = slots.write_file, []
        def cut(path, *args):
            if len(written) == count:
                raise PowerCut
            written.append(path)
            write(path, *args)
        for count in range(6):                                 # four files, then state.json
            with self.subTest(count):
                written.clear()
                slots.write_file = cut
                try:
                    with self.assertRaises(PowerCut):
                        self.mgr.apply(self.package())
                finally:
                    slots.write_file = write
                self.product.running = None
                self.mgr = self.manager()
                self.assertTrue(self.mgr.boot()["ok"])
                self.assertRuns("1.0.0")

    def test_damaged_slot_at_boot(self):
        self.mgr.apply(self.package())
        path = pathlib.Path(self.mgr.folder(self.mgr.state["active_slot"]), "program")
        path.write_bytes(b"\0" * path.stat().st_size)
        self.product.running = None
        self.mgr = self.manager()
        self.assertTrue(self.mgr.boot()["ok"])
        self.assertRuns("1.0.0")
        self.assertEqual((self.mgr.status()["busy"], self.mgr.status()["step"]), (False, ""))
        self.assertIn("damaged", self.mgr.state["last_rollback"]["reason"])

    def test_version_that_no_longer_starts_at_boot(self):
        self.mgr.apply(self.package())
        load, self.product.running = self.product.load_fpga, None
        folder = self.mgr.folder(self.mgr.state["active_slot"])
        self.product.load_fpga = lambda f: (False, "worn") if f == folder else load(f)
        self.assertTrue(self.mgr.boot()["ok"])
        self.assertRuns("1.0.0")

    def test_no_version_at_all(self):
        with tempfile.TemporaryDirectory() as empty:
            mgr = slots.SlotManager(empty, Fake(), self.public)
            result = mgr.boot()
            self.assertEqual((result["ok"], result["status"]), (False, "failed"))
            bad = mgr.apply(self.package(design=b"bad design"))
            self.assertEqual((bad["status"], bad["recovery_healthy"]), ("rolled_back", False))
            self.assertEqual(mgr.product.log.count("load"), 1)      # never from an empty slot
            self.assertEqual(mgr.apply(self.package())["status"], "committed")

    def test_damaged_state_file(self):
        self.mgr.apply(self.package())
        for text in ("", "{", "[]", '{"active_slot": "../../etc"}'):
            with self.subTest(text):
                pathlib.Path(self.mgr.state_path).write_text(text)
                self.mgr = self.manager()
                self.assertRuns("2.0.0")

    def test_history_does_not_grow_for_ever(self):
        for _ in range(slots.HISTORY + 5):
            self.mgr.apply(self.package(design=b"bad design"))
        self.assertEqual(len(json.loads(pathlib.Path(self.mgr.state_path).read_text())["history"]),
                         slots.HISTORY)


if __name__ == "__main__":
    logging.disable()
    unittest.main()
