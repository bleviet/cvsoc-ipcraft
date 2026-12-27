"""image_enhance against its model, bit by bit."""

import pathlib
import sys

import cocotb
import numpy as np
from avalon import Registers, start
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles
from pixels import PixelSink, PixelSource, compare

sys.path.append(str(pathlib.Path(__file__).parents[2] / "sensor_correction" / "tb"))
import enhance_model as model  # noqa: E402

RGB = ("r", "g", "b")


def scene(width, lines, seed):
    """Ramps with noise, strong and weak edges, black and white areas."""
    rng = np.random.default_rng(seed)
    y, x = np.mgrid[0:lines, 0:width]
    base = 100 + 30 * x + 15 * y
    image = np.stack([base * f + rng.integers(-60, 60, base.shape) for f in (1.0, 0.8, 0.5)], axis=-1)
    image[:, width // 2:width // 2 + 6] += 1500
    image[lines // 2:lines // 2 + 5, 3:12] = 4095
    image[2:7, 5:15] = 0
    image[-4:, -9:] = rng.integers(0, 4096, (4, 9, 3))
    return np.clip(image, 0, 4095).astype(np.int64)


def frame(image):
    return {name: image[..., c] for c, name in enumerate(RGB)}


class Source(PixelSource):
    """The memories of the statistics are cleared after each frame, see histograms.vhd."""

    async def send(self, *args, **kwargs):
        await ClockCycles(self.dut.pix_clk, 260)
        await super().send(*args, **kwargs)


async def setup(dut, hold=1, pause=2):
    source = Source(dut, "rgb", RGB, hold=hold, pause=pause, eol=True)
    cocotb.start_soon(Clock(dut.pix_clk, 10.4, unit="ns").start())
    regs = Registers(dut)
    await start(dut)
    return source, PixelSink(dut, "graded", RGB), regs


async def configure(regs, image, meter=(0, 4095, 0, 4095), sharpen=(24, 80, 20, 6), **ctrl):
    lines, width, _ = image.shape
    step_x, step_y = model.grid_steps(width, lines)
    amount, limit, offset, slope = sharpen
    await regs.write("SHARPEN", AMOUNT=amount, LIMIT=limit)
    await regs.write("CORING", OFFSET=offset, SLOPE=slope)
    await regs.write("GRID", STEP_X=step_x, STEP_Y=step_y)
    await regs.write("METER_X", FIRST=meter[0], LAST=meter[1])
    await regs.write("METER_Y", FIRST=meter[2], LAST=meter[3])
    await regs.write("CTRL", COMMIT=1, **ctrl)
    await ClockCycles(regs.dut.clk, 6)


async def load_mesh(regs, nodes, bank):
    for y, row in enumerate(nodes):
        for x, gain in enumerate(row):
            await regs.write("MESH", GAIN=int(gain), NODE_X=x, NODE_Y=y, BANK=bank, WRITE=1)


async def load_lut(regs, shaper, nodes, image):
    """Only the entries of the shaper that the image needs: 4096 writes take long here."""
    for value in np.unique(image):
        await regs.write("SHAPER", INPUT=int(value), OUTPUT=int(shaper[value]), WRITE=1)
    for r, g, b in np.ndindex(17, 17, 17):
        red, green, blue = map(int, nodes[r, g, b])
        await regs.write("LUT_COLOR", RED=red, GREEN=green)
        await regs.write("LUT_NODE", BLUE=blue, NODE_R=r, NODE_G=g, NODE_B=b, WRITE=1)


async def result(regs, register, **select):
    await regs.write("RESULT_SELECT", **select)
    await ClockCycles(regs.dut.clk, 3)
    return next(iter((await regs.read(register)).values()))


def check(got, image, text=""):
    for c, name in enumerate(RGB):
        compare(got[name], image[..., c], f"{text} {name}")


@cocotb.test()
async def test_off(dut):
    """Everything off, as after the reset: the same pixels, in the same order."""
    source, sink, regs = await setup(dut)
    for n, (width, lines) in enumerate(((64, 32), (50, 9)), 1):
        image = scene(width, lines, n)
        await source.send(frame(image))
        check(await sink.wait(n), image)
    await ClockCycles(dut.clk, 8)
    assert (await regs.read("FRAMES"))["COUNT"] == 2


@cocotb.test()
async def test_sharpen(dut):
    source, sink, regs = await setup(dut)
    image = scene(64, 32, 3)
    for n, values in enumerate(((24, 80, 20, 6), (255, 255, 0, 0), (40, 10, 4095, 255), (16, 128, 0, 40)), 1):
        await configure(regs, image, sharpen=values, SHARPEN=1)
        await source.send(frame(image))
        want = model.sharpen(image, *values)
        assert (want != image).any() == (n != 3)
        check(await sink.wait(n), want, str(values))


@cocotb.test()
async def test_local_tone(dut):
    """The mesh with its two banks, and the tiles that software needs to fill it."""
    source, sink, regs = await setup(dut, hold=2)
    rng = np.random.default_rng(4)
    first, second = rng.integers(256, 1500, (13, 17)), rng.integers(0, 4096, (13, 17))
    await load_mesh(regs, first, 0)
    await load_mesh(regs, second, 1)
    for n, (size, nodes, bank) in enumerate((((64, 32), first, 0), ((52, 26), second, 1), ((52, 26), first, 0)), 1):
        image = scene(*size, n)
        await configure(regs, image, TONE=1, TONE_BANK=bank)
        await source.send(frame(image))
        check(await sink.wait(n), model.tone(image, nodes), f"frame {n}")
        await ClockCycles(dut.clk, 8)
        want = model.tiles(image)
        for y in range(0, 12, 1 if n == 2 else 5):
            for x in range(16):
                got = (await result(regs, "TILE_SUM", TILE_X=x, TILE_Y=y),
                       await result(regs, "TILE_PIXELS", TILE_X=x, TILE_Y=y))
                assert got == want[y][x], (n, x, y, got, want[y][x])


@cocotb.test()
async def test_histograms(dut):
    """The whole image and a window. The counts start from zero in each frame, and stay
    readable while the next frame is measured."""
    source, sink, regs = await setup(dut)
    meter = (10, 40, 5, 20)
    for n in (1, 2, 3):
        image = scene(64, 32, 20 + n)
        image[8:12] = image[8:12, :1]                     # many equal values in a row
        image[12:14, ::2] = 700                           # and in turns
        await configure(regs, image, meter=meter, SHARPEN=1)
        await source.send(frame(image))
        await sink.wait(n)
        await ClockCycles(dut.clk, 8)
        bright = model.luma(image)
        whole = model.histogram(bright)
        part = model.histogram(bright[meter[2]:meter[3] + 1, meter[0]:meter[1] + 1])
        assert sum(part) == 31 * 16
        if n < 3:
            cocotb.start_soon(source.send(frame(image), rows=20))
        for i in range(0, 256, 1 if n == 3 else 7):
            got = (await result(regs, "BIN_PIXELS", BIN=i), await result(regs, "BIN_PIXELS", BIN=i, WINDOW=1))
            assert got == (whole[i], part[i]), (n, i, got, whole[i], part[i])
            if len(sink.frames) > n:                      # the next frame is complete
                break
        assert i > 100
        if n < 3:
            await sink.wait(n + 1)
            sink.frames.pop()


@cocotb.test()
async def test_color_table(dut):
    """Random colors at the nodes: every corner and every order of the fractions counts."""
    source, sink, regs = await setup(dut)
    rng = np.random.default_rng(6)
    image = scene(48, 24, 7)
    image[:, :10] = image[:, :10, :1]                     # greys: equal fractions
    shaper = np.minimum(np.round(4096 * (np.arange(4096) / 4096) ** 0.45), 4095).astype(np.int64)
    nodes = rng.integers(0, 4096, (17, 17, 17, 3))
    await load_lut(regs, shaper, nodes, image)
    await configure(regs, image, LUT=1)
    await source.send(frame(image))
    check(await sink.wait(1), model.color_lut(image, shaper, nodes))


@cocotb.test()
async def test_all_steps(dut):
    """The steps in their order. COMMIT in the middle of a frame has to wait for the next."""
    source, sink, regs = await setup(dut)
    rng = np.random.default_rng(8)
    image = scene(48, 24, 9)
    nodes = rng.integers(400, 700, (13, 17))
    grid = np.stack(np.meshgrid(*[np.minimum(np.arange(17) * 256, 4095)] * 3, indexing="ij"), axis=-1)
    colors = np.clip(grid[..., ::-1] + 100, 0, 4095)      # red and blue exchanged, brighter
    want = model.tone(model.sharpen(image, 24, 80, 20, 6), nodes)
    await load_mesh(regs, nodes, 1)
    shaper = np.arange(4096)
    await load_lut(regs, shaper, colors, want)
    sending = cocotb.start_soon(source.send(frame(image)))
    await ClockCycles(dut.pix_clk, 600)
    await configure(regs, image, SHARPEN=1, TONE=1, TONE_BANK=1, LUT=1)
    assert not sending.done()
    await sending
    check(await sink.wait(1), image, "the frame of COMMIT")
    await source.send(frame(image))
    check(await sink.wait(2), model.color_lut(want, shaper, colors), "the next frame")


@cocotb.test()
async def test_frame_that_ends_early(dut):
    """A frame with missing rows still ends, and does no harm to the next one."""
    source, sink, regs = await setup(dut)
    image = scene(64, 32, 11)
    await configure(regs, image, SHARPEN=1)
    await source.send(frame(image), rows=9)
    await sink.wait(1)
    await source.send(frame(image))
    check(await sink.wait(2), model.sharpen(image, 24, 80, 20, 6), "next frame")
    await ClockCycles(dut.clk, 8)
    bright = model.histogram(model.luma(image))
    for i in range(0, 256, 9):
        assert await result(regs, "BIN_PIXELS", BIN=i) == bright[i]
