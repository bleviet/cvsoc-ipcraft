#!/usr/bin/env python3
"""opcua_update.py - runs opcua_server from two slots and updates it. On the board, as root:

    opcua_update.py serve      start the server, then wait for updates

A version is an FPGA design and opcua_server. The server takes packages from the network but has
no rights to install them: it asks this service over a local socket. Slots, signatures and the
way back are in common/software/firmware_update/, shared with phases 16 and 18.
"""

import argparse
import json
import logging
import os
import pathlib
import shutil
import signal
import subprocess
import sys
import threading
import time

import clock
import probe
from firmware_update import board, local_server
from firmware_update.signature import PublicKey
from firmware_update.slots import Health, Product, SlotManager

READY = b" ready: "                        # opcua_server is set up
WAIT_MIN, WAIT_MAX = 5, 300                # seconds before looking whether it still runs


class OpcUaProduct(Product):
    name = "cvsoc-opcua"
    files = ("de10_nano.rbf", "opcua_server")
    executables = ("opcua_server",)

    def __init__(self, folder, run, socket, port=4840, user="opcua", log="/var/log/opcua_server.log"):
        self.folder, self.run, self.socket = folder, run, socket
        self.package = f"{run}/package.tar"
        self.port, self.user, self.log = port, user, log
        self.process = None

    def stop(self):
        if self.process and self.process.poll() is None:
            self.process.terminate()
            try:
                self.process.wait(10)
            except subprocess.TimeoutExpired:
                self.process.kill()        # it only uses the bridge, and that is closed later
                self.process.wait(5)
        self.process = None
        # Also what somebody has started who has broken into the server: it could keep the port
        # and so prevent the update that closes the hole.
        return board.end_user(self.user) if self.user else (True, "opcua_server stopped")

    def is_running(self):
        return self.process is not None and self.process.poll() is None

    def load_fpga(self, folder):
        return board.load_design(folder)

    def command(self, folder) -> list:
        return [f"{folder}/opcua_server", "--folder", self.folder, "--port", str(self.port),
                "--update-socket", self.socket, "--package", self.package,
                *(["--user", self.user] if self.user else [])]

    def start(self, folder):
        # The only place where the server can write
        os.makedirs(self.run, mode=0o700, exist_ok=True)
        if self.user:
            shutil.chown(self.run, self.user, self.user)
        self.process, started, message = board.start_program(self.command(folder), self.log, READY, 30)
        return started, message

    def check_health(self):
        """A version that would also talk without encryption is not a good one."""
        try:
            offers = probe.endpoints("127.0.0.1", self.port)
        except (OSError, probe.ProbeError) as exc:
            return Health(False, f"opcua_server does not answer: {exc}")
        open_doors = [policy for mode, policy in offers if mode != probe.SIGN_AND_ENCRYPT]
        if not offers or open_doors:
            return Health(False, f"connections without encryption: {', '.join(open_doors) or 'unknown'}")
        if not self.is_running():
            return Health(False, "opcua_server has ended")
        return Health(True, f"opcua_server answers, {len(offers)} encrypted endpoints", frozenset({"opcua"}))


def restart_if_ended(manager: SlotManager) -> bool:
    """Start the server again if it has crashed: without it nobody can send the update that
    repairs it. Returns whether it was necessary."""
    if not manager.lock.acquire(blocking=False):
        return False                       # an update stops and starts it
    ended = not manager.product.is_running()
    manager.lock.release()
    if ended:
        logging.warning("opcua_server has ended")
        # With the FPGA, as after switching on: if that has failed, the server must not touch it.
        print(json.dumps(manager.boot()), flush=True)
    return ended


def watch(manager: SlotManager, clock_file: str) -> None:
    save_at, wait = 0, WAIT_MIN
    while True:
        if clock_file and time.monotonic() >= save_at:
            clock.save(clock_file)
            save_at = time.monotonic() + clock.EVERY
        time.sleep(wait)
        # Each time longer, if it does not help
        wait = min(2 * wait, WAIT_MAX) if restart_if_ended(manager) else WAIT_MIN


def serve(manager: SlotManager, clock_file: str = "") -> int:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s", stream=sys.stdout)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    product = manager.product
    if clock_file:
        clock.restore(clock_file)
    server = local_server.make_server(product.socket, manager, product.user, product.package)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        print(json.dumps(manager.boot()), flush=True)
        watch(manager, clock_file)
    finally:
        with manager.lock:                 # not in the middle of an update
            product.stop()


def main() -> int:
    here = pathlib.Path(__file__).resolve().parent
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("command", choices=["serve"])
    p.add_argument("--slots", default="/opt/opcua/slots")
    p.add_argument("--key", default=str(here / "key.json"), help="public key of the updates")
    p.add_argument("--folder", default="/etc/opcua", help="keys, certificates and users of the server")
    p.add_argument("--run", default="/run/opcua", help="for packages; belongs to the server")
    p.add_argument("--socket", default="/run/opcua_update.sock")
    p.add_argument("--port", type=int, default=4840)
    args = p.parse_args()
    product = OpcUaProduct(args.folder, args.run, args.socket, args.port)
    return serve(SlotManager(args.slots, product, PublicKey.load(args.key)), f"{args.folder}/clock")


if __name__ == "__main__":
    sys.exit(main())
