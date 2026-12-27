#!/usr/bin/env python3
"""The real opcua_server behind the real update service, used by a real client (make test).
Only the FPGA is simulated. The tests of the update library and of the parts of the server
that know nothing about OPC UA run before this."""

import asyncio
import contextlib
import getpass
import hashlib
import logging
import os
import pathlib
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import unittest

HERE = pathlib.Path(__file__).resolve().parent
PHASE = HERE.parent
for folder in (PHASE.parent / "common" / "software", PHASE / "software" / "update"):
    sys.path.insert(0, str(folder))

from asyncua import ua  # noqa: E402

import opcua_tool  # noqa: E402
import pki  # noqa: E402
import probe  # noqa: E402
import simulate  # noqa: E402
import opcua_update  # noqa: E402
from firmware_update import board, local_server, pack  # noqa: E402

HOST = PHASE / "build" / "host"
BOOLEAN = ua.VariantType.Boolean
logging.disable(logging.CRITICAL)


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Common(unittest.IsolatedAsyncioTestCase):
    """One board and one CA for all tests of a class"""

    @classmethod
    def setUpClass(cls):
        folder = tempfile.TemporaryDirectory()
        cls.addClassCleanup(folder.cleanup)
        cls.home = pathlib.Path(folder.name)
        cls.trust = pki.Pki(cls.home / "pc")
        cls.trust.init()
        pack.make_key(cls.home / "key.pem")
        (cls.home / "key.json").write_text(pack.public_key(cls.home / "key.pem"))
        cls.trust.device(cls.home / "etc")
        subprocess.run([HOST / "v1" / "opcua_server", "--folder", cls.home / "etc", "--create-identity"], check=True)
        cls.board = opcua_tool.Board("127.0.0.1", free_port(), cls.trust)
        known = cls.trust.server_certificate("127.0.0.1")
        known.parent.mkdir()
        shutil.copy(cls.home / "etc" / "own" / "server.crt.der", known)

        cls.manager = simulate.make_manager(cls.home, cls.board.port)
        cls.product = cls.manager.product
        cls.addClassCleanup(cls.product.stop)
        server = local_server.make_server(cls.product.socket, cls.manager, package=cls.product.package)
        cls.addClassCleanup(server.server_close)
        cls.addClassCleanup(server.shutdown)
        threading.Thread(target=server.serve_forever, args=(0.05,), daemon=True).start()
        result = cls.manager.apply(cls.package("1.0.0", "v1"))
        assert result["status"] == "committed", result

    @classmethod
    def package(cls, version, build, key="key.pem", design=b"design"):
        return pack.make_package(cls.home / key, "cvsoc-opcua", version, {
            "de10_nano.rbf": design, "opcua_server": (HOST / build / "opcua_server").read_bytes()})

    def restart(self):
        self.product.stop()
        worked, message = self.product.start(self.manager.active_link)
        self.assertTrue(worked, message)

    async def refused(self, action, *reasons):
        """The board must say no, and for the right reason."""
        with self.assertRaises((opcua_tool.Refused, ua.UaStatusCodeError)) as caught:
            await action
        text = f"{type(caught.exception).__name__} {caught.exception}"
        self.assertTrue(any(reason in text for reason in reasons), text)

    async def read_as(self, user, board=None, **how):
        async with (board or self.board).connect(user, **how) as c:
            return await opcua_tool.read_pattern(c)

    def log(self) -> str:
        return pathlib.Path(self.product.log).read_text()


class ConnectionTest(Common):
    async def test_only_encrypted_connections_are_offered(self):
        endpoints = await self.board.endpoints()
        self.assertEqual(len(endpoints), 3)
        for e in endpoints:
            self.assertEqual(e.SecurityMode, ua.MessageSecurityMode.SignAndEncrypt)
            self.assertEqual([t.TokenType for t in e.UserIdentityTokens], [ua.UserTokenType.UserName])
        self.assertEqual(sorted(probe.endpoints("127.0.0.1", self.board.port)), sorted(
            (3, e.SecurityPolicyUri.rpartition("#")[2]) for e in endpoints))

    async def test_every_role_can_do_its_work_and_no_more(self):
        rights = {"observer": (False, False), "operator": (True, False), "engineer": (False, True)}
        for user, (operate, update) in rights.items():
            with self.subTest(user):
                async with self.board.connect(user) as c:
                    await opcua_tool.read_pattern(c)
                    await opcua_tool.read_status(c)
                    actions = {
                        "pattern": (operate, lambda: opcua_tool.write_pattern(c, 0x0F)),
                        "led": (operate, lambda: opcua_tool.write(c, "fpga.led3", True, BOOLEAN)),
                        "method": (operate, lambda: opcua_tool.call(c, "fpga", opcua_tool.INVERT)),
                        "package": (update, lambda: opcua_tool.send_package(c, b"x", install=False))}
                    if not update:         # each method by itself: Open alone does not protect the others
                        number = (1, ua.VariantType.UInt32)
                        actions |= {
                            "write": (False, lambda: opcua_tool.write_package(c, number, b"x")),
                            "close": (False, lambda: opcua_tool.call(c, opcua_tool.PACKAGE, "update.package.close", number)),
                            "install": (False, lambda: opcua_tool.install_package(c, b"x"))}
                    for name, (allowed, action) in actions.items():
                        with self.subTest(name):
                            if allowed:
                                await action()
                            else:
                                await self.refused(action(), "BadUserAccessDenied", "BadNotExecutable")

    async def test_leds(self):
        async with self.board.connect("operator") as c:
            await opcua_tool.write_pattern(c, 0x81)
            self.assertIs(await c.get_node(opcua_tool.node_id("fpga.led7")).read_value(), True)
            await opcua_tool.write(c, "fpga.led7", False, BOOLEAN)
            await opcua_tool.write(c, "fpga.led1", True, BOOLEAN)
            self.assertEqual(await opcua_tool.read_pattern(c), 0x03)
            await opcua_tool.call(c, "fpga", opcua_tool.INVERT)
            self.assertEqual(await opcua_tool.read_pattern(c), 0xFC)
            await self.refused(opcua_tool.write(c, "fpga.led_pattern", 300, ua.VariantType.UInt16), "BadTypeMismatch")
        self.assertIn("operator (O=cvsoc, CN=workstation): LEDs 0x81", self.log())

    async def test_nobody_can_change_what_the_server_is(self):
        """Not even the engineer adds or deletes nodes or writes standard values."""
        async with self.board.connect("engineer") as c:
            await self.refused(c.nodes.objects.add_variable(1, "x", 1),
                               "BadUserAccessDenied", "BadServiceUnsupported")
            await self.refused(c.delete_nodes([c.get_node(opcua_tool.node_id("fpga"))]),
                               "BadUserAccessDenied", "BadServiceUnsupported")
            await self.refused(opcua_tool.write(c, "update.active_version", "9.9.9", ua.VariantType.String),
                               "BadUserAccessDenied", "BadNotWritable")
            await self.refused(c.get_node(ua.NodeId(ua.ObjectIds.Server_NamespaceArray)).write_data_value(ua.DataValue(ua.Variant(["x"], ua.VariantType.String), StatusCode=None)),
                               "BadUserAccessDenied", "BadNotWritable")

    async def test_users_do_not_see_each_other(self):
        """The library can show the names and certificates of all sessions."""
        async with self.board.connect("observer") as c:
            for name in ("SessionsDiagnosticsSummary_SessionSecurityDiagnosticsArray",
                         "ServerDiagnostics_SessionsDiagnosticsSummary_SessionSecurityDiagnosticsArray"):
                node = getattr(ua.ObjectIds, f"Server_{name}", None)
                if node:
                    await self.refused(c.get_node(ua.NodeId(node)).read_value(), "BadNodeIdUnknown", "BadAttributeIdInvalid")
            await self.refused(c.get_node(ua.NodeId(3708)).read_value(), "BadNodeIdUnknown")

    async def test_attacks(self):
        for name in set(opcua_tool.ATTACKS) - {"guess", "revoked"}:     # these have their own tests
            with self.subTest(name):
                await opcua_tool.attack(self.board, name)               # checks the reason, too

    async def test_an_attack_that_fails_for_another_reason_does_not_count(self):
        lost = opcua_tool.Board("127.0.0.1", self.board.port, self.trust)
        self.trust.passwords = lambda: dict.fromkeys(pki.ROLES, "wrong")
        try:
            for name in ("operator-update", "engineer-leds", "guess"):
                with self.subTest(name), self.assertRaisesRegex(AssertionError, "did not begin"):
                    await opcua_tool.attack(lost, name)
        finally:
            del self.trust.passwords
        self.restart()                                     # wrong passwords count

    async def test_an_attack_without_a_board_is_not_refused(self):
        """Otherwise every attack would look harmless while the board is off."""
        nowhere = opcua_tool.Board("127.0.0.1", free_port(), self.trust)
        with self.assertRaises(OSError):
            await opcua_tool.attack(nowhere, "anonymous")

    async def test_wrong_passwords_lock_one_user(self):
        await self.read_as("observer")                     # the password is right
        self.assertIn("BadUserAccessDenied", await opcua_tool.attack(self.board, "guess"))
        await self.read_as("operator")                     # the others can work
        for user, password in (("operator", ""), ("operator", self.trust.passwords()["engineer"]),
                               ("nobody", "x"), ("operator:operator", "x")):
            await self.refused(self.read_as(user, password=password), "BadUserAccessDenied", "BadIdentityToken")
        self.restart()                                     # for the other tests
        await self.read_as("observer")

    async def test_a_revoked_client_is_out_at_once(self):
        self.trust.client("laptop")
        async with self.board.connect("operator", client="laptop") as c:
            self.trust.revoke("laptop")
            self.trust.device(self.home / "etc")           # no restart of the server
            # An open connection goes on until it must renew its keys, after a minute at most.
            self.assertLessEqual(c.secure_channel_timeout, 60000)
            with self.assertRaises((ua.UaError, OSError, asyncio.TimeoutError)):
                await c.open_secure_channel(renew=True)
                await opcua_tool.read_pattern(c)
        self.assertEqual(self.log().count("BadCertificateRevoked"), 1)
        lost = opcua_tool.Board("127.0.0.1", self.board.port, self.trust, client="laptop")
        self.assertIn("BadSecurityChecksFailed", await opcua_tool.attack(lost, "revoked"))
        self.assertIn("BadCertificateRevoked", self.log())     # only the log says why
        await self.read_as("operator")

    async def test_a_revoked_client_can_get_a_new_certificate(self):
        self.assertTrue(self.trust.client("tablet"))
        self.assertFalse(self.trust.client("tablet"))      # the one that is there counts
        self.trust.revoke("tablet")
        self.assertTrue(self.trust.client("tablet"))
        self.trust.device(self.home / "etc")
        await self.read_as("operator", client="tablet")

    async def test_without_the_list_nobody_gets_in(self):
        """Also if it disappears while the server runs. The library does not read links."""
        crl, away = self.home / "etc" / "revoked" / "ca.crl.pem", self.home / "away.pem"
        crl.rename(away)
        try:
            for what, make in (("nothing", lambda: None), ("link", lambda: crl.symlink_to(away))):
                make()
                with self.subTest(what):
                    await self.refused(self.read_as("operator"), "closes the connection", "Bad")
        finally:
            away.replace(crl)
        await self.read_as("operator")

    async def test_the_client_does_not_talk_to_an_impostor(self):
        """Another server with the address of the board: it has another key."""
        other = self.home / "impostor"
        self.trust.device(other)
        program = [HOST / "v1" / "opcua_server", "--folder", other]
        subprocess.run([*program, "--create-identity"], check=True)
        port = free_port()
        process = subprocess.Popen([*program, "--port", str(port), "--simulation", self.home / "other",
                                    "--update-socket", self.home / "none", "--package", self.home / "p"],
                                   stdout=subprocess.PIPE)
        try:
            self.assertIn(b"ready", process.stdout.readline())
            fake = opcua_tool.Board("127.0.0.1", port, self.trust)
            await self.refused(self.read_as("operator", board=fake), "closes the connection", "Bad")
        finally:
            process.terminate()
            output = process.communicate(timeout=5)[0].decode()
        self.assertNotIn("logged in", output)
        self.assertNotIn("login refused", output)          # it has not even seen the password


class StartTest(Common):
    def second(self) -> list:
        """The command of a second server with the folder etc/"""
        return [HOST / "v1" / "opcua_server", "--folder", self.home / "etc", "--port", str(free_port()),
                "--simulation", self.home / "second", "--update-socket", self.home / "none",
                "--package", self.home / "second.tar"]

    def try_start(self) -> str:
        """What it says at its end"""
        result = subprocess.run(self.second(), capture_output=True, text=True, timeout=10, stdin=subprocess.DEVNULL)
        self.assertNotEqual(result.returncode, 0)
        return result.stderr

    def test_it_starts_if_everything_is_there(self):
        """Otherwise the next test would prove nothing."""
        process = subprocess.Popen(self.second(), stdout=subprocess.PIPE)
        try:
            self.assertIn(b"ready", process.stdout.readline())
        finally:
            process.terminate()
            process.communicate(timeout=5)

    @contextlib.contextmanager
    def without(self, name):
        path = self.home / "etc" / name
        path.rename(self.home / "away")
        try:
            yield path
        finally:
            (self.home / "away").replace(path)

    def test_the_server_does_not_start_with_an_open_door(self):
        """Without the list of revoked clients the library would accept them all."""
        for name, reason in (("revoked/ca.crl.pem", "a file each"), ("trusted/ca.crt.pem", "a file each"),
                             ("users", "users"), ("own/server.key.der", "server.key.der")):
            with self.subTest(name), self.without(name):
                self.assertIn(reason, self.try_start())
        with self.without("revoked/ca.crl.pem") as path:
            path.symlink_to(self.home / "away")            # the library does not read links
            self.assertIn("a file each", self.try_start())
        with self.without("own/server.key.der") as path:
            path.write_bytes(b"damaged")
            self.assertIn("Security is not set up", self.try_start())

    def test_the_key_is_secret_and_stays(self):
        own = self.home / "etc" / "own"
        self.assertEqual(os.stat(own / "server.key.der").st_mode & 0o777, 0o600)
        before = (own / "server.key.der").read_bytes()
        subprocess.run([HOST / "v2" / "opcua_server", "--folder", self.home / "etc", "--create-identity"], check=True)
        self.assertEqual((own / "server.key.der").read_bytes(), before)

    def test_the_board_gets_no_secrets(self):
        sent = b"".join(p.read_bytes() for p in (self.home / "etc").rglob("*") if p.is_file() and p.parent.name != "own")
        self.assertNotIn(b"PRIVATE KEY", sent)
        for password in self.trust.passwords().values():
            self.assertNotIn(password.encode(), sent)


class UpdateTest(Common):
    async def update(self, package):
        steps = []
        result = await opcua_tool.update_board(self.board, package, timeout=30, show=steps.append)
        return result, steps

    async def test_updates(self):
        # A new version: the server replaces itself.
        result, _ = await self.update(self.package("2.0.0", "v2"))
        self.assertEqual((result["last_status"], result["active_version"], result["standby_version"]),
                         ("committed", "2.0.0", "1.0.0"))
        self.assertEqual(await self.read_as("observer"), 0xA5)
        slot = result["active_slot"]

        # What must not be installed changes nothing: the server runs on.
        process = self.product.process
        pack.make_key(self.home / "foreign.pem")
        good = self.package("2.1.0", "v2")
        for name, package, reason in (
                ("foreign", self.package("9.0.0", "v2", key="foreign.pem"), "not signed"),
                ("old", self.package("1.0.0", "v1"), "older"),
                ("damaged", good[:100000] + b"x" + good[100001:], "checksum"),
                ("cut off", good[:100000], ""),
                ("for another product", pack.make_package(self.home / "key.pem", "led-demo", "3.0.0",
                                                          {"de10_nano.rbf": b"x", "opcua_server": b"x"}), "led-demo")):
            with self.subTest(name):
                result, _ = await self.update(package)
                self.assertEqual(result["last_status"], "rejected")
                self.assertIn(reason, result["last_reason"])
                self.assertEqual((result["active_version"], result["active_slot"]), ("2.0.0", slot))
        self.assertIs(self.product.process, process)

        # What is signed but does not work: back to the version before.
        for name, package, reason in (("crash", self.package("2.1.0", "crash"), "ended with"),
                                      ("design", self.package("2.1.0", "v2", design=b"BROKEN"), "FPGA")):
            with self.subTest(name):
                result, _ = await self.update(package)
                self.assertEqual((result["last_status"], result["active_version"]), ("rolled_back", "2.0.0"))
                self.assertIn(reason, result["last_reason"])
        self.assertEqual(await self.read_as("observer"), 0xA5)

    async def test_only_the_package_that_was_sent_is_installed(self):
        async with self.board.connect("engineer") as one, self.board.connect("engineer") as two:
            await opcua_tool.send_package(one, b"first", install=False)
            await opcua_tool.send_package(two, b"second", install=False)
            await self.refused(opcua_tool.install_package(one, b"first"), "BadInvalidState")

            # A second one cannot write into a package, and one that is not complete does not count.
            handle = await opcua_tool.open_package(one)
            await self.refused(opcua_tool.send_package(two, b"x", install=False), "BadNotWritable")
            await self.refused(opcua_tool.write_package(two, handle, b"x"), "BadInvalidArgument")
            await self.refused(opcua_tool.install_package(two, b""), "BadInvalidState")
        async with self.board.connect("engineer") as c:     # the first client is gone
            await opcua_tool.send_package(c, b"third", install=False)

    async def test_the_clients_of_the_socket(self):
        """Asked by somebody who has broken into the server: a path instead of a package"""
        def ask(package, **more):
            return local_server.request(self.product.socket, command="install", package=package, **more)

        self.assertIn("only one", (await asyncio.to_thread(ask, "/etc/passwd"))["error"])
        package = pathlib.Path(self.product.package)
        for what, make in (("link", lambda: package.symlink_to("/etc/passwd")), ("pipe", lambda: os.mkfifo(package))):
            with self.subTest(what):
                package.unlink(missing_ok=True)
                make()
                self.assertFalse((await asyncio.wait_for(asyncio.to_thread(ask, str(package)), 5))["ok"])
        package.unlink()
        package.write_bytes(b"replaced")
        answer = await asyncio.to_thread(ask, str(package), sha256=hashlib.sha256(b"sent").hexdigest())
        self.assertEqual((answer["status"], answer["failed_stage"]), ("rejected", "package"))
        package.unlink()

    async def test_no_second_update_at_the_same_time(self):
        """Otherwise a client would take the result of the other update for its own."""
        async with self.board.connect("engineer") as c:
            await opcua_tool.send_package(c, b"x", install=False)
            self.manager.step = "Something"
            try:
                await self.refused(opcua_tool.install_package(c, b"x"), "BadInvalidState")
            finally:
                self.manager.step = ""

    async def test_a_server_that_has_crashed_comes_back(self):
        self.assertFalse(opcua_update.restart_if_ended(self.manager))
        self.product.process.kill()
        self.product.process.wait(5)
        self.assertTrue(await asyncio.to_thread(opcua_update.restart_if_ended, self.manager))
        await self.read_as("operator")


class HealthTest(unittest.TestCase):
    def test_all_programs_of_a_user_are_ended(self):
        """Also one with another name that does not want to end. Only the search for processes is
        replaced, or this test would end everything on this PC."""
        self.assertIn(os.getpid(), board.processes_of(os.getuid()))
        child = subprocess.Popen(["sh", "-c", "trap '' TERM; echo ready; while :; do sleep 0.1; done"], stdout=subprocess.PIPE)
        self.addCleanup(child.stdout.close)
        child.stdout.readline()
        real = board.processes_of
        self.addCleanup(setattr, board, "processes_of", real)
        board.processes_of = lambda uid: [child.pid] if child.poll() is None else []
        self.assertTrue(board.end_user(getpass.getuser())[0])
        self.assertEqual(child.wait(5), -9)
        board.processes_of = lambda uid: self.fail("this would end the whole board")
        with self.assertRaises(ValueError):
            board.end_user("root")

    def test_a_server_that_talks_without_encryption_is_not_healthy(self):
        product = simulate.SimulatedBoard("/nonexistent", 1)
        product.process = type("Process", (), {"poll": lambda self: None})()
        real = probe.endpoints
        self.addCleanup(setattr, probe, "endpoints", real)
        for offers, healthy in (([(3, "A")], True), ([(3, "A"), (1, "None")], False), ([(2, "A")], False), ([], False)):
            probe.endpoints = lambda *_, offers=offers: offers
            self.assertEqual(product.check_health().ok, healthy, offers)
        probe.endpoints = real
        self.assertFalse(product.check_health().ok)        # nobody answers


if __name__ == "__main__":
    unittest.main()
