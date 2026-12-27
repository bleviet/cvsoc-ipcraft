#!/usr/bin/env python3
"""Updates the firmware of the camera over its GigE Vision connection.

  python3 client/firmware.py --host 192.168.1.100 status
  python3 client/firmware.py --host 192.168.1.100 install build/firmware/camera-0.4.0.tar

The package goes to the camera through the features FileAccessControl of the GenICam
standard, and FirmwareInstall starts the update. The camera checks the signature, not this
program. The viewer does the same with a button. Stop it before you use the command line:
only one program can control the camera.
"""

import argparse
import contextlib
import io
import json
import pathlib
import sys
import tarfile
import threading
import time

import gev
from camera_files import (FIRMWARE_STATUS, FIRMWARE_UPDATE, MODE_READ, MODE_WRITE,
                          FileError as FirmwareError, Files)

MAX_PACKAGE = 64 << 20
PATIENCE = 180                                 # s; the new version may fail, and the old one starts again


def read_status(files):
    """The versions on the camera, and how the last update ended (SlotManager.status())."""
    try:
        opened = files.open(FIRMWARE_STATUS, MODE_READ)
    except gev.GevError as e:
        if e.status == gev.INVALID_ADDRESS:
            raise FirmwareError("the program of this camera is too old for updates from here") from None
        raise
    if not opened:
        raise FirmwareError("the camera runs without its update service")
    try:
        return json.loads(files.read(FIRMWARE_STATUS))
    except ValueError:
        raise FirmwareError("the update service gave no clear answer") from None
    finally:
        files.close(FIRMWARE_STATUS)


def describe(package):
    """What a package says about itself, to show it. The camera checks whether it is true."""
    try:
        with tarfile.open(fileobj=io.BytesIO(package), mode="r:") as tar:
            manifest = json.load(tar.extractfile("manifest.json"))
        return dict(product=str(manifest["product"]), version=str(manifest["version"]),
                    description=str(manifest.get("description") or ""), size=len(package))
    except (tarfile.TarError, KeyError, ValueError, TypeError, AttributeError, OSError):
        raise FirmwareError("this file is not an update package") from None


def install(files, package, report, reconnect):
    """Send a package, start the update and wait for the result: {status, reason,
    active_version}, as in SlotManager.apply(). report(phase, percent, message) is called on
    the way. The camera restarts, so reconnect() has to take control of it again."""
    before = read_status(files)
    if before.get("busy"):
        raise FirmwareError("the camera is still busy with another update or its start")
    report("sending", 0, "Sending the package")
    if not files.open(FIRMWARE_UPDATE, MODE_WRITE):
        raise FirmwareError("the camera does not take a package now")
    files.write(FIRMWARE_UPDATE, package,
                lambda done: report("sending", 100 * done // len(package), "Sending the package"))
    if not files.close(FIRMWARE_UPDATE):
        raise FirmwareError("the camera could not store the package")
    report("installing", 100, "The camera checks the package")
    with files.lock:
        files.gvcp.write_reg(gev.REG["FIRMWARE_INSTALL"], 1)

    deadline = time.monotonic() + PATIENCE
    while time.monotonic() < deadline:
        time.sleep(0.5)
        try:
            status = read_status(files)
        except gev.GevError as e:
            if e.status != gev.ACCESS_DENIED:
                raise
            reconnect()                        # another camd runs now, and knows no client
            continue
        except (OSError, FirmwareError):       # the camera is away, or it is just starting
            report("installing", 100, "The camera restarts")
            continue
        result = status.get("last_result")     # with a number, so two never are the same
        if result and result != before.get("last_result") and not status["busy"]:
            return result
        report("installing", 100, status["step"] or "The camera works on the update")
    raise FirmwareError("the camera did not report a result. Its version now is shown above")


def result_text(result):
    """The result of install() as a sentence."""
    version, reason = result["active_version"], result.get("reason")
    if result["status"] == "committed":
        return f"The camera runs version {version} now."
    if result["status"] == "rolled_back":
        return f"The new version did not work ({reason}). The camera is back at version {version}."
    return f"The camera rejected the package: {reason}. It still runs version {version}."


class Updater:
    """An update in the background, for the viewer. phase: idle, sending, installing, done
    or failed."""

    def __init__(self, gvcp, lock):
        self.files = Files(gvcp, lock)
        self.package = self.info = None
        self.status, self.note = None, ""      # what the camera said last
        self.phase, self.percent, self.message = "idle", 0, ""
        self.starting = threading.Lock()

    @property
    def running(self):
        return self.phase in ("sending", "installing")

    def _report(self, phase, percent, message):
        self.phase, self.percent, self.message = phase, percent, message

    def progress(self):
        return dict(phase=self.phase, percent=self.percent, message=self.message)

    def state(self):
        """Everything for the page. Asks the camera, except during an update."""
        if not self.running:
            try:
                self.status, self.note = read_status(self.files), ""
            except (FirmwareError, gev.GevError) as e:
                self.status, self.note = None, str(e)
            except OSError:
                self.status, self.note = None, "the camera does not answer"
        return dict(self.progress(), camera=self.status, note=self.note, package=self.info)

    def load(self, package):
        with self.starting:
            if self.running:
                raise FirmwareError("an update is under way")
            self.package = self.info = None
            self._report("idle", 0, "")
            self.info = describe(package)
            self.package = package

    def start(self):
        with self.starting:
            if self.running:
                raise FirmwareError("an update is under way")
            if not self.package:
                raise FirmwareError("no package chosen")
            self._report("sending", 0, "Sending the package")
        threading.Thread(target=self._run, args=(self.package,), daemon=True).start()

    def _run(self, package):
        # The heartbeat of the viewer notices the restart, takes control and starts the stream.
        try:
            result = install(self.files, package, self._report, reconnect=lambda: None)
            phase, message = "done" if result["status"] == "committed" else "failed", result_text(result)
        except (FirmwareError, gev.GevError) as e:
            phase, message = "failed", f"No update: {e}."
        except OSError:
            phase, message = "failed", "No update: the camera does not answer."
        except Exception as e:                 # or the page would wait for ever
            phase, message = "failed", f"No update: {type(e).__name__}: {e}"
        self.package = self.info = None
        self._report(phase, 100, message)


def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--host", required=True, help="camera address")
    p.add_argument("--port", type=int, default=gev.GVCP_PORT)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("status")
    sub.add_parser("install").add_argument("package", type=pathlib.Path)
    args = p.parse_args()

    gvcp = gev.Gvcp(args.host, args.port)
    files = Files(gvcp)
    try:
        package = args.package.read_bytes() if args.cmd == "install" else None
        if package is not None:
            describe(package)
        gvcp.take_control()
        try:
            if package is None:
                status = read_status(files)
                print(f"running  {status['active_version']}")
                print(f"other    {status['standby_version'] or 'none'}")
                if status.get("last_result"):
                    print(result_text(status["last_result"]))
                return 0
            shown = [""]

            def report(phase, percent, message):
                line = f"{message} {percent} %" if phase == "sending" else message
                if line != shown[0] and (phase != "sending" or percent % 10 == 0):
                    print(line, flush=True)
                    shown[0] = line
            result = install(files, package, report, reconnect=gvcp.take_control)
            print(result_text(result))
            return 0 if result["status"] == "committed" else 1
        finally:
            with contextlib.suppress(OSError, gev.GevError):
                gvcp.release()
    except gev.GevError as e:
        if e.status != gev.ACCESS_DENIED:
            raise
        sys.exit("Another program controls the camera. Stop it first, for example the viewer.")
    except FirmwareError as e:
        sys.exit(f"No update: {e}")
    except OSError as e:
        sys.exit(f"No update: {e}")


if __name__ == "__main__":
    sys.exit(main())
