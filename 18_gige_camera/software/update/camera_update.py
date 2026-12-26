#!/usr/bin/env python3
"""camera_update.py - runs the camera from two slots and updates it. On the board:

    camera_update.py serve             start the camera, then wait for updates
    camera_update.py status            the versions, and what happened
    camera_update.py install <file>    install a package (make firmware)

A version is an FPGA design, camd and two kernel modules, which are optional because they must
fit the kernel: cam_buffers.ko makes the camera faster, and fpga_load.ko loads the design more
safely than the one of an older SD card image. Slots, signatures and the way
back are in common/software/firmware_update/.
"""

import argparse
import glob
import json
import logging
import os
import pathlib
import re
import signal
import subprocess
import sys
import threading
import time

import gev
from firmware_update import local_server
from firmware_update.signature import PublicKey
from firmware_update.slots import Health, Product, SlotManager

FIRMWARE_PATH = "/sys/module/firmware_class/parameters/path"    # where the kernel looks first
READY = b"GVCP on UDP"                                          # camd's last line at its start
MTU = 3796                                                      # the most the board can send
OTHERS = ("/etc/init.d/S4*led*", "/etc/init.d/S50ota_daemon")   # they use the FPGA, too


class CameraProduct(Product):
    name = "cvsoc-camera"
    files = ("de10_nano.rbf", "camd")
    executables = ("camd",)

    def __init__(self, root, log="/var/log/camd.log", port=gev.GVCP_PORT, camd_args=()):
        self.root, self.log, self.port, self.camd_args = root, log, port, list(camd_args)
        self.process = None

    @staticmethod
    def run(*command, timeout=90) -> tuple:
        result = subprocess.run(command, capture_output=True, text=True, timeout=timeout)
        return result.returncode == 0, (result.stdout + result.stderr).strip()

    # ── Stop, load, start ────────────────────────────────────────────────────
    def stop(self):
        for script in (s for pattern in OTHERS for s in glob.glob(pattern)):
            if os.access(script, os.X_OK):
                self.run(script, "stop")
        self.run("killall", "camd")
        for _ in range(50):                    # camd needs a moment to stop the camera
            self.collect()
            running, pids = self.run("pidof", "camd", "led_server", "led_opcua_server")
            if not running:
                return self._stop_cores()
            time.sleep(0.2)
        return False, f"still running: {pids}"

    def collect(self):
        """If camd has ended, take its result. Until then it stays in the list of processes,
        and `make load-fpga` and others would wait for its end."""
        process = self.process
        if process and process.poll() is not None:
            logging.info("camd ended with %d", process.returncode)
            self.process = None

    def _stop_cores(self):
        """camd does this when it ends, but not if it was killed or an older version. The camd
        of either slot can do it: one may be a program that does not work."""
        for camd in sorted(glob.glob(f"{self.root}/slot_*/camd")):
            try:
                if self.run(camd, "--stop-fpga", timeout=10)[0]:
                    return True, "camera stopped"
            except (OSError, subprocess.TimeoutExpired):
                pass
        return False, "no camd that can stop the cores in the FPGA"

    def load_fpga(self, folder):
        """The name for the kernel has the slot in it: if it does not find a file there, it
        looks for the same name in /lib/firmware, and that has a de10_nano.rbf, too."""
        root, slot = os.path.split(os.path.abspath(folder))
        if not os.path.isfile(f"{folder}/de10_nano.rbf"):
            return False, f"{slot} has no design"
        before = pathlib.Path(FIRMWARE_PATH).read_text().strip()
        pathlib.Path(FIRMWARE_PATH).write_text(root)
        try:
            design = f"firmware={slot}/de10_nano.rbf"
            self.run("rmmod", "fpga_load")
            if os.path.exists(f"{folder}/fpga_load.ko"):
                loaded, message = self.run("insmod", f"{folder}/fpga_load.ko", design)
                if loaded or not re.search("invalid module format|unknown symbol", message, re.I):
                    return loaded, message     # else it does not fit the kernel of the board
            return self.run("modprobe", "fpga_load", design)
        finally:
            pathlib.Path(FIRMWARE_PATH).write_text(before or "\n")

    def start(self, folder):
        notes = [self._load_driver(folder), self._set_mtu()]
        started, message = self._start_camd([f"{folder}/camd", "--fpga", *self.camd_args])
        return started, "; ".join(filter(None, [*notes, message]))

    def _load_driver(self, folder):
        self.run("rmmod", "cam_buffers")
        driver = f"{folder}/cam_buffers.ko"
        if not os.path.exists(driver):
            return "no driver cam_buffers"
        loaded, message = self.run("insmod", driver)
        return "" if loaded else f"without the driver cam_buffers: {message}"

    def _set_mtu(self):
        """Twice, because the network driver of Linux 6.6 restarts the port before it stores the
        new value. The link is away for some seconds then, so only if it is needed."""
        if pathlib.Path("/sys/class/net/eth0/mtu").read_text().strip() == str(MTU):
            return ""
        for size in (MTU - 4, MTU):
            done, message = self.run("ip", "link", "set", "eth0", "mtu", str(size))
        return "" if done else f"small packets only: {message}"

    def _start_camd(self, command, timeout=60):
        with open(self.log, "wb") as log:
            process = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=log,
                                       stderr=log, start_new_session=True)
        self.process = process
        deadline = time.monotonic() + timeout  # over a cable it looks for a pixel clock first
        while time.monotonic() < deadline:
            ended = process.poll()             # before the log, so that the log is complete
            text = pathlib.Path(self.log).read_bytes()
            if ended is not None:
                last = text.decode(errors="replace").strip().splitlines()[-1:]
                return False, f"camd ended with {ended}: {' '.join(last)}"
            if READY in text:
                return True, "camd started"
            time.sleep(0.2)
        return False, "camd does not get ready"

    # ── Does it work? ────────────────────────────────────────────────────────
    def check_health(self, patience=5.0):
        """Ask camd as a client does. Without a sensor the camera still counts as healthy, but
        SlotManager does not let an update lose a sensor that worked before."""
        cam = gev.Gvcp("127.0.0.1", self.port)
        try:
            version = cam.discover()["device_version"]
            works, notes = {"network"}, [version]
            if cam.read_float(gev.REG["SENSOR_PIXEL_CLOCK"]) > 0:
                works.add("sensor")
            if self._new_pictures(cam, patience if "sensor" in works else 0):
                works.add("pictures")
            notes += sorted(works - {"network"}) or ["no sensor"]
            return Health(True, ", ".join(notes), frozenset(works), {"camera_version": version})
        except (OSError, gev.GevError) as exc:
            return Health(False, f"camd does not answer: {exc}")
        finally:
            cam.close()

    @staticmethod
    def _new_pictures(cam, patience):
        """Do whole pictures arrive from the sensor?"""
        def good():
            frames, bad = cam.read_regs(gev.REG["CAPTURE_FRAMES"], gev.REG["CAPTURE_BAD_FRAMES"])
            return frames - bad
        try:
            first, deadline = good(), time.monotonic() + patience
            while time.monotonic() < deadline:
                time.sleep(0.1)
                if good() - first >= 3:
                    return True
        except gev.GevError as exc:
            if exc.status != gev.INVALID_ADDRESS:   # a camd from before this register
                raise
        return False


def serve(manager, socket_path) -> int:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s", stream=sys.stdout)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    # First, so that status answers while the camera starts.
    server = local_server.make_server(socket_path, manager)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    result = manager.boot()
    print(json.dumps(result), flush=True)
    while True:                                # without a version, too: wait for a package
        time.sleep(0.5)
        manager.product.collect()


def show(answer: dict) -> int:
    for step in answer.pop("steps", []):
        print(f"  {step}")
    for key, value in answer.items():
        if key != "history" and value not in (None, ""):
            print(f"{key:20} {value}")
    return 0 if answer.get("ok", "error" not in answer) else 1


def main() -> int:
    here = pathlib.Path(__file__).resolve().parent
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--socket", default="/run/camera_update.sock")
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("serve")
    s.add_argument("--root", default=str(here / "slots"), help="folder of the slots")
    s.add_argument("--key", default=str(here / "key.json"), help="public key of the updates")
    s.add_argument("--camd-args", default="", help='options of camd, such as "--ae-target 70"')
    sub.add_parser("status")
    sub.add_parser("install").add_argument("package")
    args = p.parse_args()
    if args.cmd == "serve":
        product = CameraProduct(args.root, camd_args=args.camd_args.split())
        return serve(SlotManager(args.root, product, PublicKey.load(args.key)), args.socket)
    try:
        if args.cmd == "status":
            return show(local_server.request(args.socket, command="status"))
        for _ in range(60):                    # at the start of the board the camera starts first
            answer = local_server.request(args.socket, command="install",
                                          package=os.path.abspath(args.package))
            if answer.get("status") != "busy":
                break
            time.sleep(1)
        return show(answer)
    except OSError as exc:
        sys.exit(f"The update service does not answer: {exc}")


if __name__ == "__main__":
    sys.exit(main())
