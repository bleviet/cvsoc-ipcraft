#!/usr/bin/env python3
"""Pack an update for this phase, also one with a fault to try the way back.

  --corrupt-payload   change a byte after signing, as in a bad transfer
  --bad-rbf           an FPGA design that is signed correctly, but does not load
"""

import argparse
import pathlib
import sys

from firmware_update.pack import make_package

PRODUCT = "led-demo"                          # as in daemon/ota_daemon.py


def create_bundle(key, rbf: bytes, app: bytes, version: str, description: str = "",
                  corrupt_payload: bool = False, bad_rbf: bool = False) -> bytes:
    if bad_rbf:
        # S30fpga_load knows this header. A design that is really wrong would do as well,
        # but could leave the FPGA in a state that needs a power cycle.
        rbf = b"UNCOMPRESSED_INVALID_RBF_HEADER\0" + b"\xDE\xAD\xBE\xEF" * 1024

    def damage(files):
        if corrupt_payload:
            files["de10_nano.rbf"] = bytes([rbf[0] ^ 0xFF]) + rbf[1:]

    return make_package(key, PRODUCT, version, {"de10_nano.rbf": rbf, "led_server": app},
                        description, after_signing=damage)


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--key", required=True, help="private key")
    p.add_argument("--rbf", required=True, help="FPGA design for Linux")
    p.add_argument("--app", required=True, help="led_server")
    p.add_argument("--version", required=True, help="such as 2.0.0")
    p.add_argument("--description", default="")
    p.add_argument("--output", required=True)
    p.add_argument("--corrupt-payload", action="store_true")
    p.add_argument("--bad-rbf", action="store_true")
    args = p.parse_args()
    package = create_bundle(args.key, pathlib.Path(args.rbf).read_bytes(),
                            pathlib.Path(args.app).read_bytes(), args.version, args.description,
                            args.corrupt_payload, args.bad_rbf)
    out = pathlib.Path(args.output)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(package)
    print(f"{out}: version {args.version}, {len(package)} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
