"""What products on this board have in common: load an FPGA design, start a program."""

import contextlib
import os
import pathlib
import pwd
import re
import signal
import subprocess
import time

FIRMWARE_PATH = "/sys/module/firmware_class/parameters/path"    # where the kernel looks first
DESIGN = "de10_nano.rbf"


def run(*command, timeout=90) -> tuple:
    """(worked, output)"""
    result = subprocess.run(command, capture_output=True, text=True, timeout=timeout)
    return result.returncode == 0, (result.stdout + result.stderr).strip()


def load_design(folder) -> tuple:
    """Load <folder>/de10_nano.rbf. If the folder has a fpga_load.ko, too, that one does it.

    The name for the kernel has the slot in it: if it does not find a file there, it looks for
    the same name in /lib/firmware, and that has a de10_nano.rbf, too."""
    root, slot = os.path.split(os.path.abspath(folder))
    if not os.path.isfile(f"{folder}/{DESIGN}"):
        return False, f"{slot} has no design"
    before = pathlib.Path(FIRMWARE_PATH).read_text().strip()
    pathlib.Path(FIRMWARE_PATH).write_text(root)
    try:
        design = f"firmware={slot}/{DESIGN}"
        run("rmmod", "fpga_load")
        if os.path.exists(f"{folder}/fpga_load.ko"):
            loaded, message = run("insmod", f"{folder}/fpga_load.ko", design)
            if loaded or not re.search("invalid module format|unknown symbol", message, re.I):
                return loaded, message     # else it does not fit the kernel of the board
        return run("modprobe", "fpga_load", design)
    finally:
        pathlib.Path(FIRMWARE_PATH).write_text(before or "\n")


def start_program(command, log, ready: bytes, timeout: float) -> tuple:
    """Start a program in the background and wait until it writes `ready` to its log.
    Returns (process, worked, message)."""
    name = os.path.basename(command[0])
    with open(log, "wb") as f:
        process = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=f, stderr=f,
                                   start_new_session=True)
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        ended = process.poll()             # before the log, so that the log is complete
        text = pathlib.Path(log).read_bytes()
        if ended is not None:
            last = text.decode(errors="replace").strip().splitlines()[-1:]
            return process, False, ": ".join([f"{name} ended with {ended}", *last])
        if ready in text:
            return process, True, f"{name} started"
        time.sleep(0.2)
    return process, False, f"{name} does not get ready"


def processes_of(uid: int) -> list:
    """The numbers of all processes that have this user in any role. Not from the owner of
    /proc/<number>: that is root for a program that has given up root."""
    found = []
    for path in pathlib.Path("/proc").glob("[0-9]*/status"):
        try:
            fields = dict(line.split(":", 1) for line in path.read_text().splitlines() if ":" in line)
        except OSError:
            continue                       # it has just ended
        if str(uid) in fields["Uid"].split() and not fields["State"].strip().startswith("Z"):
            found.append(int(path.parent.name))
    return found


def end_user(name: str, timeout: float = 5) -> tuple:
    """End everything that runs as this user, whatever it is called. Whoever has broken into a
    program can have started others, which do not end when they are asked to."""
    uid = pwd.getpwnam(name).pw_uid
    if uid == 0:
        raise ValueError("not all programs of root")
    deadline = time.monotonic() + timeout
    while pids := processes_of(uid):
        if time.monotonic() > deadline:
            return False, f"processes of {name} still run: {pids}"
        for pid in pids:
            with contextlib.suppress(ProcessLookupError):
                os.kill(pid, signal.SIGKILL)
        time.sleep(0.05)
    return True, f"nothing runs as {name}"
