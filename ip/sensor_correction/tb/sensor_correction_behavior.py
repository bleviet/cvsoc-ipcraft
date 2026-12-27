"""sensor_correction against its model, bit by bit."""

import cocotb
import numpy as np
from avalon import Registers, start
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles
from pixels import PixelSink, PixelSource, compare

import correction_model as model

FIELDS = ("valid", "sof", "sat", "data")
UNIT = np.full((3, 13, 17), 512)


def scene(width, lines, seed):
    """Ramps with noise, an edge, a saturated and a dark area, and defects: single ones, pairs,
    and some at the border."""
    rng = np.random.default_rng(seed)
    y, x = np.mgrid[0:lines, 0:width]
    image = 300 + 20 * x + 12 * y + rng.integers(0, 80, (lines, width))
    image[:, width // 2:] += 900
    image[lines // 2:, : width // 4] = rng.integers(0, 40, (lines - lines // 2, width // 4))
    image = np.clip(image, 0, 3927)
    image[2:8, -12:-4] = 3927
    sat = image == 3927
    for _ in range(12):
        image[rng.integers(0, lines), rng.integers(0, width)] = rng.choice([0, 3800])
    image[10, 20] = image[10, 22] = 3900                      # a pair of the same color
    image[0, 0], image[-1, -1], image[0, -1] = 3900, 0, 3900
    return image.astype(np.int64), sat


def bowl(seed):
    """Factors that grow towards the corners, another curve for each color."""
    y, x = np.mgrid[-6:7, -8:9]
    r2 = (y / 6) ** 2 + (x / 8) ** 2
    rng = np.random.default_rng(seed)
    return np.array([np.clip(512 * (1 + k * r2) + rng.integers(-3, 4, r2.shape), 0, 4095)
                     for k in (0.4, 0.3, 0.55)]).astype(np.int64)


async def setup(dut, hold=1):
    source = PixelSource(dut, "linear", ("sat", "data"), hold=hold, pause=2)
    cocotb.start_soon(Clock(dut.pix_clk, 10.4, unit="ns").start())
    regs = Registers(dut)
    await start(dut)
    return source, PixelSink(dut, "flat", ("sat", "xodd", "yodd", "data")), regs


async def load_mesh(regs, nodes, bank):
    for color, plane in enumerate(nodes):
        for y, row in enumerate(plane):
            for x, gain in enumerate(row):
                await regs.write("MESH", GAIN=int(gain), NODE_X=x, NODE_Y=y, COLOR=color, BANK=bank, WRITE=1)


async def configure(regs, width, lines, white=(200, 60, 900, 70, 800), limit=(200, 3), keep_detail=0, **ctrl):
    level, red_min, red_max, blue_min, blue_max = white
    step_x, step_y = model.grid_steps(width, lines)
    await regs.write("GRID", STEP_X=step_x, STEP_Y=step_y)
    await regs.write("DEFECT_LIMIT", OFFSET=limit[0], FACTOR=limit[1], KEEP_DETAIL=keep_detail)
    await regs.write("WHITE_RED", MIN=red_min, MAX=red_max)
    await regs.write("WHITE_BLUE", MIN=blue_min, MAX=blue_max)
    await regs.write("WHITE_LEVEL", MIN=level)
    await regs.write("CTRL", COMMIT=1, **ctrl)
    await ClockCycles(regs.dut.clk, 6)


async def read_zones(regs):
    out = []
    for y in range(6):
        row = []
        for x in range(8):
            words = []
            for value in range(4):
                await regs.write("ZONE_SELECT", ZONE_X=x, ZONE_Y=y, VALUE=value)
                await ClockCycles(regs.dut.clk, 2)
                words.append((await regs.read("ZONE_DATA"))["VALUE"])
            row.append((*words[:3], words[3] & 0xFFFF, words[3] >> 16))
        out.append(row)
    return out


@cocotb.test()
async def test_off(dut):
    """Everything off, as after the reset: the same pixels, in the same order."""
    source, sink, regs = await setup(dut)
    image, sat = scene(64, 32, 1)
    await source.send(dict(sat=sat, data=image))
    got = await sink.wait(1)
    compare(got["data"], image, "data")
    compare(got["sat"], sat, "sat")
    y, x = np.mgrid[0:32, 0:64]
    compare(got["xodd"], x % 2, "xodd")
    compare(got["yodd"], y % 2, "yodd")
    await ClockCycles(dut.clk, 8)
    assert (await regs.read("FRAMES"))["COUNT"] == 1


@cocotb.test()
async def test_defect_pixels(dut):
    source, sink, regs = await setup(dut)
    width, lines = 64, 32
    for n, (offset, factor) in enumerate(((200, 3), (0, 0), (4095, 15)), 1):
        image, sat = scene(width, lines, n)
        await configure(regs, width, lines, limit=(offset, factor), DEFECTS=1)
        await source.send(dict(sat=sat, data=image))
        want, mask = model.defects(image, offset, factor)
        got = await sink.wait(n)
        compare(got["data"], want, f"offset {offset}")
        compare(got["sat"], sat & ~mask, "sat")
        await ClockCycles(dut.clk, 8)
        assert (await regs.read("DEFECTS"))["PIXELS"] == mask.sum()
        if n == 1:
            assert mask[10, 20] and mask[10, 22], "a pair of defects was not found"
            assert 5 < mask.sum() < 40


@cocotb.test()
async def test_defects_keep_detail(dut):
    """Dots and lines that came through a lens stay, defects next to them do not."""
    source, sink, regs = await setup(dut)
    width, lines = 64, 32
    y, x = np.mgrid[0:lines, 0:width]
    light = np.zeros((lines, width))
    for cy, cx in ((8, 10), (9, 25), (20, 12), (23, 31)):                     # on all four colors
        light += np.exp(-((x - cx) ** 2 + (y - cy) ** 2) / (2 * 0.7 ** 2))
    light += np.exp(-(x - 45) ** 2 / (2 * 0.7 ** 2)) * ((y > 5) & (y < 25))   # a line with ends
    spots = ((15, 20), (14, 33), (15, 50), (28, 7))
    for n, (sign, base) in enumerate(((1, 400), (-1, 2800)), 1):
        image = base + sign * (2000 * light).astype(np.int64)
        for at in spots:
            image[at] = 4000 if sign > 0 else 5
        image += np.random.default_rng(n).integers(0, 8, image.shape)
        sat = np.zeros_like(image)
        want, mask = model.defects(image, 64, 3, keep_detail=True)
        _, plain = model.defects(image, 64, 3)
        assert set(zip(*np.nonzero(mask))) == set(spots) and plain.sum() >= mask.sum() + 4
        await configure(regs, width, lines, limit=(64, 3), keep_detail=1, DEFECTS=1)
        await source.send(dict(sat=sat, data=image))
        compare((await sink.wait(n))["data"], want, f"direction {sign}")
        await ClockCycles(dut.clk, 8)
        assert (await regs.read("DEFECTS"))["PIXELS"] == len(spots)
    for seed in (1, 2):                                                       # and anything else
        image, sat = scene(width, lines, seed)
        want, _ = model.defects(image, 20, 1, keep_detail=True)
        await configure(regs, width, lines, limit=(20, 1), keep_detail=1, DEFECTS=1)
        await source.send(dict(sat=sat, data=image))
        compare((await sink.wait(2 + seed))["data"], want, f"scene {seed}")


@cocotb.test()
async def test_vignetting(dut):
    """Interpolated factors per color, the other bank meanwhile, and a size without whole cells."""
    source, sink, regs = await setup(dut, hold=2)
    first, second = bowl(1), np.full((3, 13, 17), 4095)
    second[1] = 0
    await load_mesh(regs, first, 0)
    await load_mesh(regs, second, 1)
    for n, (width, lines, nodes, bank) in enumerate(((64, 32, first, 0), (72, 26, second, 1), (72, 26, first, 0)), 1):
        image, sat = scene(width, lines, n)
        await configure(regs, width, lines, VIGNETTING=1, BANK=bank)
        await source.send(dict(sat=sat, data=image))
        compare((await sink.wait(n))["data"], model.vignetting(image, nodes), f"frame {n}")


@cocotb.test()
async def test_white_zones(dut):
    """The sums of a frame stay readable while the next one is measured."""
    source, sink, regs = await setup(dut)
    width, lines, white = 80, 36, (200, 60, 900, 70, 800)
    await load_mesh(regs, bowl(2), 0)
    await configure(regs, width, lines, white=white, DEFECTS=1, VIGNETTING=1)
    seen = []
    for n in (1, 2, 3):
        image, sat = scene(width, lines, 10 + n)
        clean, mask = model.defects(image, 200, 3)
        want = model.zones(model.vignetting(clean, bowl(2)), sat & ~mask, white[0], white[1:3], white[3:5])
        await source.send(dict(sat=sat, data=image))
        await sink.wait(n)
        await ClockCycles(dut.clk, 8)
        reader = cocotb.start_soon(read_zones(regs))
        if n == 2:
            await source.send(dict(sat=sat, data=image))
            assert reader.done(), "this frame should end after the reading"
        got = await reader
        assert got == want, (n, got[0], want[0])
        seen.append(sum(z[3] for row in got for z in row))
        if n == 2:
            await sink.wait(3)
            sink.frames.pop()
    assert all(seen) and any(z[4] for row in got for z in row)


@cocotb.test()
async def test_settings_change_together(dut):
    """Nothing changes without COMMIT, and never within a frame."""
    source, sink, regs = await setup(dut)
    width, lines = 64, 32
    image, sat = scene(width, lines, 5)
    frame = dict(sat=sat, data=image)
    await load_mesh(regs, bowl(3), 0)
    await configure(regs, width, lines)
    await regs.write("CTRL", VIGNETTING=1)
    await source.send(frame)
    compare((await sink.wait(1))["data"], image, "before COMMIT")
    sending = cocotb.start_soon(source.send(frame))
    await ClockCycles(dut.pix_clk, 1000)
    await regs.write("CTRL", VIGNETTING=1, COMMIT=1)
    await sending
    compare((await sink.wait(2))["data"], image, "the frame of COMMIT")
    await source.send(frame)
    compare((await sink.wait(3))["data"], model.vignetting(image, bowl(3)), "after COMMIT")


@cocotb.test()
async def test_frame_that_ends_early(dut):
    """A frame with missing rows still ends, and does no harm to the next one."""
    source, sink, regs = await setup(dut)
    width, lines = 64, 32
    image, sat = scene(width, lines, 6)
    await configure(regs, width, lines, DEFECTS=1)
    await source.send(dict(sat=sat, data=image), rows=9)
    await sink.wait(1)
    await source.send(dict(sat=sat, data=image))
    want, mask = model.defects(image, 200, 3)
    compare((await sink.wait(2))["data"], want, "next frame")
    await ClockCycles(dut.clk, 8)
    assert (await regs.read("DEFECTS"))["PIXELS"] == mask.sum()
