"""Pixel streams of the camera cores: a source and a sink for the conduits on pix_clk."""

import cocotb
import numpy as np
from cocotb.triggers import FallingEdge


class PixelSource:
    """Sends frames like the sensor: rows of pixels with a pause after each, and `done`.

    `prefix` names the conduit, `fields` its data signals. A frame is a dict with an array
    [y, x] for each of them.
    """

    def __init__(self, dut, prefix, fields, hold=1, pause=12, eol=False):
        self.dut, self.fields, self.hold, self.pause = dut, fields, hold, pause
        self.port = lambda name: getattr(dut, f"{prefix}_{name}")
        self.eol = eol
        for name in ("width", "lines", "valid", "sof", "done", *fields, *(["eol"] if eol else [])):
            self.port(name).value = 0

    async def send(self, frame, rows=None):
        """`rows`: only so many of them, for a frame that ends early."""
        port, clk = self.port, self.dut.pix_clk
        lines, width = next(iter(frame.values())).shape
        port("width").value, port("lines").value = width, lines
        for y in range(lines if rows is None else rows):
            for x in range(width):
                await FallingEdge(clk)
                port("valid").value = 1
                port("sof").value = int(x == 0 and y == 0)
                if self.eol:
                    port("eol").value = int(x == width - 1)
                for name in self.fields:
                    port(name).value = int(frame[name][y, x])
                for _ in range(self.hold - 1):
                    await FallingEdge(clk)
                    port("valid").value = port("sof").value = 0
            for _ in range(self.pause):
                await FallingEdge(clk)
                port("valid").value = port("sof").value = 0
        port("done").value = 1
        await FallingEdge(clk)
        port("done").value = 0


class PixelSink:
    """Collects frames: a dict of flat lists per frame, closed by `done`."""

    def __init__(self, dut, prefix, fields):
        self.dut, self.fields, self.frames = dut, fields, []
        self.port = lambda name: getattr(dut, f"{prefix}_{name}")
        cocotb.start_soon(self._collect())

    async def _collect(self):
        frame = {name: [] for name in self.fields}
        while True:
            await FallingEdge(self.dut.pix_clk)
            if self.port("valid").value == 1:
                first = not frame[self.fields[0]]
                assert (self.port("sof").value == 1) == first, "sof at the wrong pixel"
                for name in self.fields:
                    frame[name].append(int(self.port(name).value))
            if self.port("done").value == 1:
                assert self.port("valid").value == 0, "done together with a pixel"
                self.frames.append(frame)
                frame = {name: [] for name in self.fields}

    async def wait(self, count, cycles=200000):
        for _ in range(cycles):
            if len(self.frames) >= count:
                return self.frames[count - 1]
            await FallingEdge(self.dut.pix_clk)
        raise AssertionError(f"{len(self.frames)} of {count} frames came")


def compare(got, want, text=""):
    want = np.asarray(want)
    got = np.array(got)
    assert got.size == want.size, f"{text}: {got.size} pixels instead of {want.size}"
    got = got.reshape(want.shape)
    bad = np.argwhere(got != want)
    if len(bad):
        y, x = bad[0]
        raise AssertionError(f"{text}: {len(bad)} pixels differ, first ({x}, {y}): "
                             f"{got[y, x]} instead of {want[y, x]}")
