#!/usr/bin/env python3
"""Show patterns on the LEDs from Python.

    fpga_led.py                    all patterns, one after the other
    fpga_led.py --value 0xAA       set the LEDs and end
    fpga_led.py --pattern chase    one pattern, until Ctrl+C
    fpga_led.py --uio              use the kernel's UIO driver, not /dev/mem

/dev/mem shows all physical addresses to root. /dev/uio0 shows only the registers
of the LED core, which the device tree describes (common/buildroot/board/).
"""

import argparse
import mmap
import os
import sys
import time

BRIDGE = 0xFF200000  # the lightweight bridge from the ARM cores to the FPGA
LEDS = 0x0000        # address of the core on it: see 05_hps_led/qsys/system.tcl

# Registers of the core: see ip/led_controller/docs/led_controller_registers.md
DATA = 0x00

PATTERNS = {
    "chase": [1 << i for i in range(8)],
    "breathe": [(1 << i) - 1 for i in [1, 2, 3, 4, 5, 6, 7, 8, 7, 6, 5, 4, 3, 2, 1, 0]],
    "stripes": [0xAA, 0x55],
    "blink": [0xFF, 0x00],
}
PATTERNS["all"] = [step for steps in list(PATTERNS.values()) for step in steps]


class Leds:
    def __init__(self, path, offset):
        fd = os.open(path, os.O_RDWR | os.O_SYNC)
        # As 32-bit words, so that every access is one transfer on the bus.
        self._registers = memoryview(mmap.mmap(fd, mmap.PAGESIZE, offset=offset)).cast("I")
        os.close(fd)

    def write(self, value):
        self._registers[DATA // 4] = value & 0xFF

    def read(self):
        return self._registers[DATA // 4]


def main():
    parser = argparse.ArgumentParser(description="Show patterns on the LEDs of the FPGA.")
    parser.add_argument("--uio", nargs="?", const="/dev/uio0", metavar="DEVICE",
                        help="use this UIO device (default: /dev/uio0)")
    parser.add_argument("-v", "--value", type=lambda text: int(text, 0),
                        help="set the LEDs to this value, e.g. 0xAA, and end")
    parser.add_argument("-p", "--pattern", choices=PATTERNS, default="all")
    parser.add_argument("-s", "--speed", type=float, default=0.1, help="seconds per step")
    args = parser.parse_args()

    try:
        leds = Leds(args.uio, 0) if args.uio else Leds("/dev/mem", BRIDGE + LEDS)
    except OSError as error:
        sys.exit(f"Error: {error}. Run this as root on the board.")

    print(f"LEDs are 0x{leds.read():02X}")
    if args.value is not None:
        leds.write(args.value)
        return

    print(f"Pattern: {args.pattern}. Ctrl+C stops it.")
    try:
        while True:
            for step in PATTERNS[args.pattern]:
                leds.write(step)
                time.sleep(args.speed)
    except KeyboardInterrupt:
        leds.write(0)


if __name__ == "__main__":
    main()
