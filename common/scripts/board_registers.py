#!/usr/bin/env python3
"""Tests the registers of the cores on the board, over the USB-Blaster.

    board_registers.py <phase> <OpenOCD command ...>        make test-registers starts it

It halts the program of the phase, resets the cores and accesses their registers as the
ARM processor does, over the lightweight bridge: reset values, writes of 1, 2 and 4 bytes,
fields that software cannot write. The expected values come from the register model that
IPCraft generates for the simulation. The program must run before: it opens the bridge.
"""

import importlib.util
import pathlib
import random
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
BRIDGE = 0xFF200000
sys.dont_write_bytecode = True  # `make verify` would report the cache files
WRITES = 100  # random ones for each core
BYTE_ENABLES = [0xF] * 4 + [0x3, 0xC, 0x1, 0x2, 0x4, 0x8]


def register_model(core):
    tb = ROOT / "ip" / core / "tb"
    spec = importlib.util.spec_from_file_location("register_model", tb / "register_model.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.RegisterModel(module.load_manifest(tb / "verification_manifest.json"))


class Script:
    """Commands for OpenOCD, and what the reads must return"""

    def __init__(self):
        self.lines, self.expected = [], []

    def read(self, address, expected, what):
        self.lines.append(f"echo [format {{READ {len(self.expected)} %08x}} [fpgasoc.bus_read {address:#x}]]")
        self.expected.append((expected, what))

    def write(self, address, value, byte_enable):
        size = {4: "mww", 2: "mwh", 1: "mwb"}[bin(byte_enable).count("1")]
        lane = (byte_enable & -byte_enable).bit_length() - 1
        bits = {"mww": 32, "mwh": 16, "mwb": 8}[size]
        part = value >> (8 * lane) & ((1 << bits) - 1)
        self.lines.append(f"fpgasoc.bus {size} {address + lane:#x} {part:#x}")


def test_core(script, name, core, base):
    model = register_model(core)

    def check(reg, what):
        script.read(base + reg["offset"], model.expected_read(reg["offset"]), f"{name}.{reg['name']} {what}")

    for reg in model.readable_registers():
        check(reg, "after the reset")
    # A field that clears itself starts something. The model does not know what.
    starts = {reg["offset"]: sum(f["mask"] for f in reg["fields"] if f["writeEffect"] == "setOnOne")
              for reg in model.registers}
    rng = random.Random(1)
    for step in range(WRITES):
        reg = rng.choice(model.registers)  # also those that software can only read
        value = rng.getrandbits(32) & ~starts[reg["offset"]]
        byte_enable = rng.choice(BYTE_ENABLES)
        script.write(base + reg["offset"], value, byte_enable)
        model.apply_write(reg["offset"], value, byte_enable)
        # Another register too: a write must not change a neighbour.
        for checked in (reg, rng.choice(model.registers)):
            check(checked, f"after write {step} of {value:#010x} to {reg['name']}, byte enable {byte_enable:#x}")


def main():
    phase, *openocd = sys.argv[1:]
    system = (ROOT / phase / "qsys/system.tcl").read_text()
    cores = [(name, core, BRIDGE + int(base, 16))
             for name, core, base in re.findall(r"^add_core +(\S+) +(\S+) +(0x\w+)", system, re.M)
             if (ROOT / "ip" / core / "tb/verification_manifest.json").exists()]
    script = Script()
    script.lines += [
        "init", "poll off", "hps_connect", "fpgasoc.bus arp_examine", "fpgasoc.cpu.0 arp_examine", "halt",
        # RSTMGR.MISCMODRST.S2F: the reset that the FPGA gets from the HPS
        "fpgasoc.bus mww 0xFFD05020 [expr {[fpgasoc.bus_read 0xFFD05020] | 0x40}]", "sleep 10",
        "fpgasoc.bus mww 0xFFD05020 [expr {[fpgasoc.bus_read 0xFFD05020] & ~0x40}]", "sleep 10",
    ]
    for name, core, base in cores:
        test_core(script, name, core, base)
    path = ROOT / phase / "build/board_registers.tcl"
    path.parent.mkdir(exist_ok=True)
    path.write_text("\n".join(script.lines + ["shutdown", ""]))

    run = subprocess.run([*openocd, "-c", "gdb_port disabled", "-f", str(path)],
                         capture_output=True, text=True, timeout=300)
    read = {int(i): int(value, 16) for i, value in re.findall(r"^READ (\d+) (\w+)", run.stdout + run.stderr, re.M)}
    if len(read) != len(script.expected):
        sys.exit(f"{(run.stdout + run.stderr)[-3000:]}\nOnly {len(read)} of {len(script.expected)} reads were made.")
    wrong = [(i, what) for i, (expected, what) in enumerate(script.expected) if read[i] != expected]
    for i, what in wrong[:20]:
        print(f"WRONG {what}: {read[i]:#010x} instead of {script.expected[i][0]:#010x}")
    for name, core, base in cores:
        mine = [what for _, what in script.expected if what.startswith(f"{name}.")]
        bad = sum(what.startswith(f"{name}.") for _, what in wrong)
        print(f"{core} at {base:#x}: {len(mine) - bad} of {len(mine)} reads right, {WRITES} writes")
    sys.exit(bool(wrong) or not cores)


if __name__ == "__main__":
    main()
