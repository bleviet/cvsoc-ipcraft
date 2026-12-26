"""temporal_denoise with incomplete frames, a memory that is too slow, and a reset."""

import cocotb
import numpy as np
from cocotb.triggers import ClockCycles

from denoise_model import Denoiser
from temporal_denoise_behavior import BASE, HOLD_CYCLES, compare, scene, setup


@cocotb.test()
async def test_incomplete_frames(dut):
    """A frame that is too short or too long comes out too short, and does no
    harm to the next ones."""
    regs, mem, camera = await setup(dut)
    rng = np.random.default_rng(5)
    good = [scene(rng, 80, 16, n) for n in range(8)]
    for pixels in (700, 80 * 16 - 1, 80 * 16 + 7, 3):
        await camera.send(good[0])
        await camera.blanking()
        await camera.send(good[1], pixels=pixels)
        assert len(camera.received) < 80 * 16
        await camera.blanking()
        await camera.send(good[2])
        assert (camera.frame(good[2]) == good[2]).all(), "the average starts again"
        await camera.blanking()
        await camera.send(good[3])
        assert (camera.frame(good[3]) != good[3]).any()
        await camera.blanking()
        assert (await regs.read("STATUS"))["AVERAGED"] == 1

    # A frame without an end, then the next one
    await camera.send(good[4], pixels=500, done=False)
    await camera.send(good[5])
    assert (camera.frame(good[5]) == good[5]).all()
    await camera.blanking()
    for f, averaged in ((good[6], 0), (good[7], 1)):
        await camera.send(f)
        camera.frame(f)
        await camera.blanking()
        assert (await regs.read("STATUS"))["AVERAGED"] == averaged


@cocotb.test()
async def test_average_comes_too_late(dut):
    """The memory stops answering in the middle of a frame: the rest passes."""
    regs, mem, camera = await setup(dut)
    rng = np.random.default_rng(6)
    frames = [scene(rng, 640, 24, n, flat=True) for n in range(4)]
    await camera.send(frames[0])
    await camera.blanking()

    async def interrupt():
        await ClockCycles(dut.pix_clk, 3000)
        mem.stall = 1
        await ClockCycles(dut.pix_clk, 12000)
        mem.stall = 0.2
    task = cocotb.start_soon(interrupt())
    await camera.send(frames[1])
    got = camera.frame(frames[1])
    assert (got[:4] != frames[1][:4]).any() and (got[-8:] == frames[1][-8:]).all()
    await task
    await camera.blanking()
    assert (await regs.read("FAULTS"))["READ_LATE"] == 1
    assert (await regs.read("STATUS"))["AVERAGED"] == 0
    for f in frames[2:]:
        await camera.send(f)
        camera.frame(f)
        await camera.blanking()
    assert (await regs.read("STATUS"))["AVERAGED"] == 1
    assert (await regs.read("FAULTS"))["READ_LATE"] == 1


@cocotb.test()
async def test_average_is_stored_too_late(dut):
    """The memory takes nothing for a whole frame: no pixel is lost, the frame that
    comes meanwhile passes, and the filter starts again."""
    regs, mem, camera = await setup(dut)
    rng = np.random.default_rng(7)
    frames = [scene(rng, 640, 24, n, flat=True) for n in range(5)]
    mem.stall = 1
    for f in frames[:2]:
        await camera.send(f)
        assert (camera.frame(f) == f).all()
    mem.stall = 0
    await ClockCycles(dut.pix_clk, 30000)
    for f in frames[2:]:
        await camera.send(f)
        camera.frame(f)
        await camera.blanking()
    assert (await regs.read("STATUS"))["AVERAGED"] == 1
    faults = await regs.read("FAULTS")
    assert faults["READ_LATE"] == 0 and faults["WRITE_LATE"] >= 1


@cocotb.test()
async def test_write_error(dut):
    regs, mem, camera = await setup(dut)
    rng = np.random.default_rng(8)
    averaged = []
    for n in range(4):
        mem.error_next = n == 1
        f = scene(rng, 80, 8, 0)
        await camera.send(f)
        camera.frame(f)
        await camera.blanking()
        averaged.append((await regs.read("STATUS"))["AVERAGED"])
    assert averaged == [0, 1, 0, 1]
    assert (await regs.read("FAULTS"))["WRITE_LATE"] == 1


@cocotb.test()
async def test_reset_in_a_frame(dut):
    """The ARM processors restart: the interrupted frame leaves nothing behind."""
    regs, mem, camera = await setup(dut)
    rng = np.random.default_rng(9)
    frames = [scene(rng, 160, 24, n, flat=True) for n in range(5)]
    await camera.send(frames[0])
    await camera.blanking()
    sending = cocotb.start_soon(camera.send(frames[1]))
    await ClockCycles(dut.pix_clk, 2500)
    dut.rst.value = 1
    await ClockCycles(dut.clk, 20)
    dut.rst.value = 0
    await sending
    await ClockCycles(dut.clk, HOLD_CYCLES)
    await regs.write("BASE_ADDR", VALUE=BASE)
    await regs.write("CTRL", ENABLE=1)
    model = Denoiser()
    model.random = int(dut.u_core.filter_inst.random.value)
    model.noise.levels = [int(v.value) for v in dut.u_core.filter_inst.noise_inst.levels]
    for f in frames[2:]:
        await compare(dut, regs, mem, camera, model, f, 4)
    assert model.averaged
