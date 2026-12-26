#!/usr/bin/env python3
"""ota_daemon.py - receive updates of the FPGA design and led_server over HTTP.

    GET  /status    which versions are in the two slots, what happened before
    POST /update    a package made by common/software/firmware_update/pack.py

Slots, signatures and the way back are in common/software/firmware_update/. Here is only what
is special: how led_server is stopped, started and checked, and the HTTP server.
"""

import argparse
import http.server
import json
import logging
import os
import socket
import subprocess
import sys
import time

from firmware_update.bundle import MAX_PACKAGE
from firmware_update.signature import PublicKey
from firmware_update.slots import Health, Product, SlotManager

HTTP_STATUS = {"committed": 200, "rejected": 400, "rolled_back": 422, "busy": 409}


def probe_led_server(port: int, host: str = "127.0.0.1", attempts: int = 8) -> Health:
    """Ask led_server for the pattern on the LEDs (command 2 of its UDP protocol)."""
    error = ""
    for _ in range(attempts):
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.settimeout(0.4)
            try:
                sock.sendto(b"\x02\x00", (host, port))
                answer = sock.recv(16)
                if len(answer) == 2 and answer[0] == 0:
                    pattern = f"0x{answer[1]:02X}"
                    return Health(True, f"led_server answers, LEDs {pattern}", frozenset({"led_server"}),
                                  {"led_pattern": pattern})
                error = f"wrong answer {answer.hex()}"
            except OSError as exc:
                error = str(exc)
        time.sleep(0.2)
    return Health(False, f"led_server does not answer: {error}")


class LedProduct(Product):
    """The scripts of the board do the work, the same ones as at its start."""
    name = "led-demo"
    files = ("de10_nano.rbf", "led_server")
    executables = ("led_server",)

    def __init__(self, udp_port: int, fpga_script="/etc/init.d/S30fpga_load",
                 app_script="/etc/init.d/S40led_server"):
        self.udp_port, self.fpga_script, self.app_script = udp_port, fpga_script, app_script

    @staticmethod
    def run(*command, timeout=20) -> tuple:
        result = subprocess.run(command, capture_output=True, text=True, timeout=timeout)
        return result.returncode == 0, (result.stdout + result.stderr).strip()

    def stop(self):
        self.run(self.app_script, "stop")
        for _ in range(25):                    # it needs a moment, and it must be gone
            if not self.run("pidof", "led_server")[0]:
                return True, "led_server stopped"
            time.sleep(0.2)
        return False, "led_server still runs"

    def load_fpga(self, folder):
        return self.run(self.fpga_script, "program-slot", folder, timeout=90)

    def start(self, folder):
        return self.run(self.app_script, "start")

    def check_health(self):
        return probe_led_server(self.udp_port)


def make_handler(manager: SlotManager):
    class Handler(http.server.BaseHTTPRequestHandler):
        timeout = 60                           # a client that sends nothing more

        def reply(self, code: int, answer: dict) -> None:
            body = (json.dumps(answer, indent=2) + "\n").encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self) -> None:
            if self.path == "/status":
                self.reply(200, manager.status())
            else:
                self.reply(404, {"error": f"no {self.path}"})

        def do_POST(self) -> None:
            if self.path != "/update":
                self.reply(404, {"error": f"no {self.path}"})
                return
            length = self.headers.get("Content-Length", "")
            if not length.isdigit() or not 0 < int(length) <= MAX_PACKAGE:
                self.reply(413, {"ok": False, "error": "the size of the package is not allowed"})
                return
            result = manager.apply(self.rfile.read(int(length)))
            self.reply(HTTP_STATUS[result["status"]], result)

        def log_message(self, fmt: str, *args) -> None:
            print("[ota_daemon]", fmt % args, flush=True)

    return Handler


class Server(http.server.ThreadingHTTPServer):
    """IPv6 and IPv4. /status also answers during an update."""
    address_family = socket.AF_INET6
    daemon_threads = True

    def server_bind(self) -> None:
        self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        super().server_bind()


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--port", type=int, default=8090, help="HTTP port")
    p.add_argument("--udp-port", type=int, default=5005, help="port of led_server")
    p.add_argument("--fw-root", default="/opt/firmware", help="folder of the slots")
    p.add_argument("--key", default="/etc/firmware_update/key.json",
                   help="public key that updates must be signed with")
    p.add_argument("--allow-downgrade", action="store_true",
                   help="accept versions older than the running one")
    p.add_argument("--recover-only", action="store_true",
                   help="only choose the slot to start with (S30fpga_load)")
    p.add_argument("--give-up", metavar="REASON",
                   help="the valid version does not start: only change to the other one (S30fpga_load)")
    args = p.parse_args()
    logging.basicConfig(level=logging.INFO, format="[ota_daemon] %(message)s")

    manager = SlotManager(args.fw_root, LedProduct(args.udp_port), PublicKey.load(args.key),
                          args.allow_downgrade)
    if args.recover_only:
        recovery = manager.recover()
        print(recovery["reason"] or f"{recovery['active_slot']} is valid")
        return 0
    if args.give_up:
        return 0 if manager.give_up(args.give_up) else 1
    try:
        server = Server(("::", args.port), make_handler(manager))
    except OSError:                            # a kernel without IPv6
        server = http.server.ThreadingHTTPServer(("0.0.0.0", args.port), make_handler(manager))
    status = manager.status()
    print(f"[ota_daemon] port {args.port}, {status['active_slot']} with {status['active_version']}",
          flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
