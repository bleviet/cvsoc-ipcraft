#!/usr/bin/env python3
"""simulate.py - the board on this PC (make sim): the real server and the real update service.
Only the FPGA is a file, and nobody has root rights to give up.

    simulate.py <folder> --port 4840     <folder> has etc/, key.json and slots/ (make sim)
"""

import argparse
import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[2] / "common" / "software"))

import opcua_update  # noqa: E402
from firmware_update.signature import PublicKey  # noqa: E402
from firmware_update.slots import SlotManager  # noqa: E402


class SimulatedBoard(opcua_update.OpcUaProduct):
    def __init__(self, home, port):
        self.home = pathlib.Path(home).resolve()
        super().__init__(f"{self.home}/etc", f"{self.home}/run", f"{self.home}/update.sock", port,
                         user="", log=f"{self.home}/opcua_server.log")

    def load_fpga(self, folder):
        assert self.process is None, "loading an FPGA while a program uses it stops the board"
        good = not pathlib.Path(folder, "de10_nano.rbf").read_bytes().startswith(b"BROKEN")
        return good, "loaded" if good else "the FPGA does not take the design"

    def command(self, folder):
        return [*super().command(folder), "--simulation", f"{self.home}/registers"]


def make_manager(home, port) -> SlotManager:
    return SlotManager(f"{home}/slots", SimulatedBoard(home, port), PublicKey.load(f"{home}/key.json"))


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("home")
    p.add_argument("--port", type=int, default=4840)
    args = p.parse_args()
    try:
        sys.exit(opcua_update.serve(make_manager(args.home, args.port)))
    except KeyboardInterrupt:
        pass
