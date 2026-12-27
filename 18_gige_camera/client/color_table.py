#!/usr/bin/env python3
"""3D color tables (.cube files) for the camera.

  python3 client/color_table.py write warm warm.cube          # an example to try
  python3 client/color_table.py --host 192.168.1.100 send warm.cube
  python3 client/gev.py --host 192.168.1.100 set ColorTable=1

A .cube file says for a grid of colors which color to show instead. Photo and film programs
write them. The camera does this with every pixel, in the FPGA, and keeps the table until it
restarts. The viewer sends files, too. Stop it before you use the command line: only one
program can control the camera.
"""

import argparse
import colorsys
import pathlib
import sys

import gev
from camera_files import COLOR_TABLE, MODE_WRITE, FileError, Files

MAX_SIZE = 16 << 20                            # FILE_COLOR_TABLE_MAX in file_access.h


def _saturate(r, g, b, factor):
    grey = 0.2126 * r + 0.7152 * g + 0.0722 * b
    return tuple(grey + factor * (v - grey) for v in (r, g, b))


def _contrast(v):
    return v * v * (3 - 2 * v)                 # dark parts darker, bright parts brighter


def _keep_red(r, g, b):
    hue = colorsys.rgb_to_hsv(r, g, b)[0]
    return (r, g, b) if hue < 0.05 or hue > 0.95 else _saturate(r, g, b, 0)


# Colors as a monitor gets them, 0 to 1
LOOKS = {
    "neutral": lambda r, g, b: (r, g, b),      # changes nothing
    "vivid": lambda r, g, b: _saturate(_contrast(r), _contrast(g), _contrast(b), 1.3),
    "warm": lambda r, g, b: (r ** 0.9, g, b ** 1.15),
    "cool": lambda r, g, b: (r ** 1.15, g, b ** 0.9),
    "sepia": lambda r, g, b: tuple(_saturate(r, g, b, 0)[0] ** e for e in (0.8, 1.0, 1.3)),
    "red-only": _keep_red,                     # all the rest is grey
}


def cube(look, size=17):
    """The text of a .cube file. Red changes fastest."""
    lines = [f'TITLE "{look}"', f"LUT_3D_SIZE {size}"]
    axis = [i / (size - 1) for i in range(size)]
    for b in axis:
        for g in axis:
            for r in axis:
                lines.append(" ".join(f"{min(max(v, 0), 1):.6f}" for v in LOOKS[look](r, g, b)))
    return "\n".join(lines) + "\n"


def send(files, data):
    """Give the camera the content of a .cube file. It is used while ColorTable is 1."""
    if len(data) > MAX_SIZE:
        raise FileError("this file is too large for a color table")
    try:
        opened = files.open(COLOR_TABLE, MODE_WRITE)
    except gev.GevError as e:
        if e.status in (gev.INVALID_PARAMETER, gev.INVALID_ADDRESS):
            raise FileError("the program of this camera is too old for color tables") from None
        raise
    if not opened:
        raise FileError("this camera has no color table")
    files.write(COLOR_TABLE, data)
    if not files.close(COLOR_TABLE):
        raise FileError("this is not a .cube file with a 3D table")


def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--host", help="camera address, for send")
    p.add_argument("--port", type=int, default=gev.GVCP_PORT)
    sub = p.add_subparsers(dest="cmd", required=True)
    write = sub.add_parser("write", help="write an example")
    write.add_argument("look", choices=LOOKS)
    write.add_argument("file", type=pathlib.Path)
    sub.add_parser("send").add_argument("file", type=pathlib.Path)
    args = p.parse_args()

    if args.cmd == "write":
        args.file.write_text(cube(args.look))
        return 0
    if not args.host:
        p.error("send needs --host")
    gvcp = gev.Gvcp(args.host, args.port)
    try:
        gvcp.take_control()
        try:
            send(Files(gvcp), args.file.read_bytes())
        finally:
            gvcp.release()
    except gev.GevError as e:
        if e.status != gev.ACCESS_DENIED:
            raise
        sys.exit("Another program controls the camera. Stop it first, for example the viewer.")
    except FileError as e:
        print(f"{args.file}: {e}", file=sys.stderr)
        return 1
    except OSError as e:
        print(f"No answer from the camera, or no such file: {e}", file=sys.stderr)
        return 1
    print("The camera has the table. Switch it on with ColorTable=1.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
