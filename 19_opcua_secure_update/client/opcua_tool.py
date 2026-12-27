#!/usr/bin/env python3
"""opcua_tool.py - an OPC UA client with a certificate and a login (make help shows the targets).

    opcua_tool.py --board <address> [--as operator] endpoints | browse | read | write | invert
    opcua_tool.py --board <address> --as engineer status | update <package>
    opcua_tool.py --board <address> attack <name>     succeeds if the board refuses it
"""

import argparse
import asyncio
import contextlib
import hashlib
import logging
import pathlib
import sys
import tempfile
import time

from asyncua import Client, ua
from asyncua.common.methods import call_method_with_variants
from asyncua.crypto.security_policies import SecurityPolicyAes256Sha256RsaPss

import pki

PIECE = 64 << 10                           # of a package, per message
PATTERN, INVERT, FPGA = "fpga.led_pattern", "fpga.invert_pattern", "fpga"
PACKAGE = "update.package"
WRITE_NEW = 6                              # how to open the package: write (2), erase what is there (4)


class Refused(Exception):
    """The board says no."""


def node_id(name: str) -> ua.NodeId:
    return ua.NodeId(name, 1)


class Board:
    """Where the board is, and what this PC has to get in."""

    def __init__(self, address: str, port: int = 4840, trust: pki.Pki = None, client: str = "workstation"):
        self.address, self.port, self.trust, self.client = address, port, trust or pki.Pki(), client
        host = f"[{address}]" if ":" in address else address
        self.url = f"opc.tcp://{host}:{port}"

    @contextlib.asynccontextmanager
    async def connect(self, user: str, password: str = None, client: str = None, trust: pki.Pki = None,
                      secure: bool = True):
        """`client`, `trust`: another certificate than that of this PC, for attacks"""
        client = client or self.client
        c = Client(self.url, timeout=10)
        if secure:
            certificate, key = (trust or self.trust).client_files(client)
            server = self.trust.server_certificate(self.address)
            if not server.exists():
                raise FileNotFoundError(2, "No certificate of this board (make provision, or make sim)", str(server))
            c.application_uri = pki.CLIENT_URI + client
            # The certificate of the server is known since `make provision`. Whoever pretends to
            # be the board does not have its key and cannot read or answer anything.
            await c.set_security(SecurityPolicyAes256Sha256RsaPss, certificate, key, server_certificate=server,
                                 mode=ua.MessageSecurityMode.SignAndEncrypt)
        if user:
            c.set_user(user)
            c.set_password(self.trust.passwords()[user] if password is None else password)
        try:
            await c.connect()
        except ua.UaStatusCodeError as exc:
            raise Refused(type(exc).__name__) from exc
        except (ConnectionError, asyncio.TimeoutError, TimeoutError, ua.UaError) as exc:
            if await self.is_there():
                raise Refused(f"the board closes the connection ({type(exc).__name__})") from exc
            raise
        try:
            yield c
        finally:
            with contextlib.suppress(Exception):       # the server may have been replaced
                await c.disconnect()

    async def is_there(self) -> bool:
        """An attack does not count as refused if there is no board at all."""
        with contextlib.suppress(Exception):
            return bool(await self.endpoints())
        return False

    async def endpoints(self) -> list:
        return await Client(self.url, timeout=5).connect_and_get_server_endpoints()


# ── What the board offers ────────────────────────────────────────────────────
async def show_tree(node, depth: int = 0) -> None:
    for child in await node.get_children():
        if child.nodeid.NamespaceIndex != 1:
            continue                       # what the standard adds, such as descriptions of arguments
        name, kind = (await child.read_browse_name()).Name, await child.read_node_class()
        text = ""
        if kind == ua.NodeClass.Variable:
            level = await child.read_attribute(ua.AttributeIds.UserAccessLevel)
            text = f"= {await child.read_value()!r}  [{'read, write' if level.Value.Value & 2 else 'read'}]"
        elif kind == ua.NodeClass.Method:
            may = (await child.read_attribute(ua.AttributeIds.UserExecutable)).Value.Value
            text = f"()  [{'call' if may else 'not for you'}]"
        print(f"{'  ' * depth}{name} {text}".rstrip())
        await show_tree(child, depth + 1)


async def read_pattern(c: Client) -> int:
    return await c.get_node(node_id(PATTERN)).read_value()


async def write(c: Client, name: str, value, kind=ua.VariantType.Byte) -> None:
    """Only the value: the board does not let clients choose its time and status."""
    await c.get_node(node_id(name)).write_data_value(ua.DataValue(ua.Variant(value, kind), StatusCode=None))


async def write_pattern(c: Client, value: int) -> None:
    await write(c, PATTERN, value)


async def call(c: Client, parent: str, method: str, *arguments) -> list:
    """`arguments`: (value, type)"""
    results = await call_method_with_variants(c.get_node(node_id(parent)), node_id(method),
                                              [ua.Variant(*a) for a in arguments])
    return [r.Value for r in results]


# ── Update ───────────────────────────────────────────────────────────────────
STATE = ("active_version", "active_slot", "standby_version", "step", "last_number", "last_status", "last_reason")


async def read_status(c: Client) -> dict:
    values = await c.read_values([c.get_node(node_id(f"update.{name}")) for name in STATE])
    return dict(zip(STATE, values))


async def open_package(c: Client) -> tuple:
    """The handle, as an argument for the other two"""
    return (await call(c, PACKAGE, f"{PACKAGE}.open", (WRITE_NEW, ua.VariantType.Byte)))[0], ua.VariantType.UInt32


async def write_package(c: Client, handle: tuple, data: bytes) -> None:
    await call(c, PACKAGE, f"{PACKAGE}.write", handle, (data, ua.VariantType.ByteString))


async def install_package(c: Client, package: bytes) -> None:
    await call(c, "update", "update.install", (hashlib.sha256(package).digest(), ua.VariantType.ByteString))


async def send_package(c: Client, package: bytes, install: bool = True) -> None:
    handle = await open_package(c)
    for at in range(0, len(package), PIECE):
        await write_package(c, handle, package[at:at + PIECE])
    await call(c, PACKAGE, f"{PACKAGE}.close", handle)
    if install:
        await install_package(c, package)


async def update_board(board: Board, package: bytes, user: str = "engineer", timeout: float = 120, show=print) -> dict:
    """Send a package and wait for the result. The board replaces the server meanwhile, so the
    connection breaks. The number of the last result tells the new result from the old one."""
    async with board.connect(user) as c:
        before = await read_status(c)
        start = time.monotonic()
        await send_package(c, package)
        show(f"Sent {len(package) / 1e6:.1f} MB in {time.monotonic() - start:.1f} s")
    deadline, step = time.monotonic() + timeout, ""
    while time.monotonic() < deadline:
        try:
            async with board.connect(user) as c:
                while time.monotonic() < deadline:
                    status = await read_status(c)
                    if status["last_number"] != before["last_number"]:
                        return status
                    if status["step"] and status["step"] != step:
                        step = status["step"]
                        show(f"  {step}")
                    await asyncio.sleep(0.2)
        except (OSError, asyncio.TimeoutError, ua.UaError, Refused):
            await asyncio.sleep(0.5)       # the server is being replaced
    raise TimeoutError("the board does not come back with a result")


# ── Attacks ──────────────────────────────────────────────────────────────────
@contextlib.asynccontextmanager
async def logged_in(board: Board, user: str):
    """For attacks that begin after the login: if that fails, they prove nothing."""
    connection = board.connect(user)
    try:
        c = await connection.__aenter__()
    except Refused as exc:
        raise AssertionError(f"The attack did not begin: {user} cannot log in ({exc})") from exc
    try:
        yield c
    finally:
        await connection.__aexit__(None, None, None)


async def attack_unencrypted(board: Board) -> None:
    """An operator who does without encryption: the password could be read on the network."""
    # Not the real password, because everybody could read it.
    async with board.connect("operator", "secret", secure=False) as c:
        await read_pattern(c)


async def attack_anonymous(board: Board) -> None:
    """A trusted PC, but nobody has logged in."""
    async with board.connect("") as c:
        await read_pattern(c)


async def attack_stranger(board: Board) -> None:
    """The right password on a PC that nobody has allowed. It has made its own CA with the
    same name."""
    with tempfile.TemporaryDirectory() as folder:
        own = pki.Pki(folder)
        own.init()
        async with board.connect("engineer", trust=own) as c:
            await read_pattern(c)


async def attack_revoked(board: Board) -> None:
    """A PC that was trusted once, but is lost (make revoke). It still has its certificate and
    knows the password."""
    async with board.connect("operator") as c:
        await read_pattern(c)


async def attack_guess(board: Board) -> None:
    """Six passwords for the observer; the last one is right, but comes too late."""
    async with logged_in(board, "observer"):
        pass
    for i in range(5):
        try:
            async with board.connect("observer", f"password{i}"):
                return
        except Refused:
            pass
    async with board.connect("observer") as c:
        await read_pattern(c)


async def attack_operator_update(board: Board) -> None:
    """An operator may switch the LEDs, but not send an update."""
    async with logged_in(board, "operator") as c:
        await send_package(c, b"x")


async def attack_engineer_leds(board: Board) -> None:
    """An engineer may update the board, but not switch the LEDs."""
    async with logged_in(board, "engineer") as c:
        await write_pattern(c, 0xFF)


ATTACKS = {name.removeprefix("attack_").replace("_", "-"): f
           for name, f in list(globals().items()) if name.startswith("attack_")}
# Another answer means that something else has stopped the attack.
ANSWERS = {"unencrypted": "BadSecurityPolicyRejected", "anonymous": "BadIdentityTokenInvalid",
           "stranger": "BadCertificateInvalid", "revoked": "BadSecurityChecksFailed",
           "guess": "BadUserAccessDenied", "operator-update": "BadNotExecutable",
           "engineer-leds": "BadUserAccessDenied"}


async def attack(board: Board, name: str) -> str:
    """Returns the answer of the board. Raises AssertionError if the attack worked, or if it
    has failed for another reason than it should."""
    try:
        await ATTACKS[name](board)
    except (Refused, ua.UaStatusCodeError) as exc:
        answer = str(exc) if isinstance(exc, Refused) else type(exc).__name__
        if answer != ANSWERS[name]:
            raise AssertionError(f"Refused, but with {answer} instead of {ANSWERS[name]}") from exc
        return answer
    raise AssertionError("The board let it happen!")


# ── Commands ─────────────────────────────────────────────────────────────────
async def run(args) -> int:
    board = Board(args.board, args.port, client=args.client)
    if args.cmd == "endpoints":
        for e in await board.endpoints():
            logins = ", ".join(t.TokenType.name for t in e.UserIdentityTokens)
            print(f"{e.SecurityMode.name:16} {e.SecurityPolicyUri.rpartition('#')[2]:22} login: {logins}")
        return 0
    if args.cmd == "attack":
        print(" ".join(ATTACKS[args.name].__doc__.split()))
        print(f"Refused: {await attack(board, args.name)}")
        return 0
    if args.cmd == "update":
        result = await update_board(board, pathlib.Path(args.package).read_bytes(), args.user)
        print(f"{result['last_status']}{': ' + result['last_reason'] if result['last_reason'] else ''}")
        print(f"Running: {result['active_version']} in {result['active_slot']}")
        return 0 if result["last_status"] == args.expect else 1
    async with board.connect(args.user) as c:
        if args.cmd == "browse":
            await show_tree(c.nodes.objects)
        elif args.cmd == "status":
            for name, value in (await read_status(c)).items():
                print(f"{name:16} {value}")
        elif args.cmd == "write":
            await write_pattern(c, int(args.value, 0))
        elif args.cmd == "invert":
            await call(c, FPGA, INVERT)
        if args.cmd in ("read", "write", "invert"):
            print(f"LEDs 0x{await read_pattern(c):02X}")
    return 0


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--board", required=True)
    p.add_argument("--port", type=int, default=4840)
    p.add_argument("--as", dest="user", choices=pki.ROLES, default="operator", help="who logs in")
    p.add_argument("--client", default="workstation", help="which certificate this PC uses")
    sub = p.add_subparsers(dest="cmd", required=True)
    for name in ("endpoints", "browse", "read", "invert", "status"):
        sub.add_parser(name)
    sub.add_parser("write").add_argument("value")
    s = sub.add_parser("update")
    s.add_argument("package")
    s.add_argument("--expect", default="committed", choices=["committed", "rejected", "rolled_back"])
    sub.add_parser("attack").add_argument("name", choices=ATTACKS)
    args = p.parse_args()
    logging.disable(logging.CRITICAL)      # asyncua reports every error, and so does this program
    try:
        return asyncio.run(run(args))
    except AssertionError as exc:
        sys.exit(str(exc))
    except (Refused, ua.UaStatusCodeError) as exc:
        sys.exit(f"The board refuses: {exc if isinstance(exc, Refused) else type(exc).__name__}")
    except (OSError, asyncio.TimeoutError, ua.UaError) as exc:
        sys.exit(f"No connection to {args.board}: {exc or type(exc).__name__}")


if __name__ == "__main__":
    sys.exit(main())
