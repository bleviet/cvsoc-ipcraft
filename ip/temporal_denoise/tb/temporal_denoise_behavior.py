"""temporal_denoise against its model. What it does when something goes wrong is
tested in temporal_denoise_faults.py: two files run at the same time."""

import random

import cocotb
import numpy as np
from avalon import Registers, start
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge, with_timeout

from denoise_model import Denoiser

BASE = 0x3F800000
HOLD_CYCLES = 2200                  # after a reset the core empties its FIFOs


class BurstMemory:
    """A memory with bursts, several reads at a time, and answers to writes."""

    def __init__(self, dut, seed=1, stall=0.2, latency=(5, 40)):
        self.dut, self.random = dut, random.Random(seed)
        self.words, self.stall, self.latency = {}, stall, latency
        self.reads = self.writes = 0          # words
        self.error_next = False
        for s in (dut.avr_readdatavalid, dut.avr_readdata, dut.avw_writeresponsevalid,
                  dut.avw_response):
            s.value = 0
        dut.avr_waitrequest.value = dut.avw_waitrequest.value = 1
        cocotb.start_soon(self._serve_reads())
        cocotb.start_soon(self._serve_writes())

    def _wait(self, signal):
        """A new waitrequest for the next cycle."""
        wait = int(self.random.random() < self.stall)
        signal.value = wait
        return wait

    async def _serve_reads(self):
        dut, now, wait, held, answers = self.dut, 0, 1, None, []
        while True:
            await RisingEdge(dut.clk)
            now += 1
            if dut.rst.value == 1:
                held, answers = None, []
            if str(dut.avr_read.value) == "1":
                request = address, count = int(dut.avr_address.value), int(dut.avr_burstcount.value)
                assert held in (None, request), "request changed during waitrequest"
                assert 1 <= count <= 16 and address % 128 == 0
                held = request if wait else None
                if not wait:
                    self.reads += count
                    due = now + self.random.randint(*self.latency)
                    answers += [(due, self.words.get(address + 8 * i, 0)) for i in range(count)]
            else:
                assert held is None, "request withdrawn"
            wait = self._wait(dut.avr_waitrequest)
            dut.avr_readdatavalid.value = 0
            if answers and answers[0][0] <= now and self.stall < 1:
                dut.avr_readdatavalid.value = 1
                dut.avr_readdata.value = answers.pop(0)[1]

    async def _serve_writes(self):
        dut, now, wait, held, beat, burst, acks = self.dut, 0, 1, None, 0, None, []
        while True:
            await RisingEdge(dut.clk)
            now += 1
            if dut.rst.value == 1:
                held, beat, acks = None, 0, []
            if str(dut.avw_write.value) == "1":
                address, count = int(dut.avw_address.value), int(dut.avw_burstcount.value)
                request = address, count, int(dut.avw_writedata.value)
                assert held in (None, request), "request changed during waitrequest"
                assert 1 <= count <= 16 and address % 128 == 0
                held = request if wait else None
                if not wait:
                    assert burst == (address, count) or beat == 0, "address changed in a burst"
                    burst = (address, count)
                    self.words[address + 8 * beat] = request[2]
                    self.writes += 1
                    beat = (beat + 1) % count
                    if beat == 0:
                        acks.append((now + self.random.randint(*self.latency), self.error_next))
                        self.error_next = False
            else:
                assert held is None, "request withdrawn"
                assert beat == 0, "write burst interrupted"
            wait = self._wait(dut.avw_waitrequest)
            dut.avw_writeresponsevalid.value = 0
            if acks and acks[0][0] <= now:
                dut.avw_writeresponsevalid.value = 1
                dut.avw_response.value = 2 if acks.pop(0)[1] else 0


class Camera:
    """Sends frames and collects what comes back."""

    def __init__(self, dut, period_ns=10.4):
        self.dut = dut
        self.received, self.sofs, self.eols, self.eol_times = [], [], [], []
        for s in (dut.raw_start, dut.raw_valid, dut.raw_done, dut.raw_data,
                  dut.raw_width, dut.raw_lines):
            s.value = 0
        cocotb.start_soon(Clock(dut.pix_clk, period_ns, unit="ns").start())
        cocotb.start_soon(self._receive())

    async def _receive(self):
        dut, now = self.dut, 0
        while True:
            await FallingEdge(dut.pix_clk)
            now += 1
            if dut.clean_valid.value == 1:
                if dut.clean_sof.value == 1:
                    self.sofs.append(len(self.received))
                if dut.clean_eol.value == 1:
                    self.eols.append(len(self.received))
                    self.eol_times.append(now)
                self.received.append(int(dut.clean_data.value))

    async def send(self, frame, pixels=None, hold=1, blank=24, done=True, lead=300):
        """`pixels`: end after so many (or go on after the last), `hold`: cycles per pixel."""
        dut = self.dut
        h, w = frame.shape
        self.received, self.sofs, self.eols, self.eol_times = [], [], [], []
        values = [int(v) for v in frame.flat]
        values = values + [0x5A5] * max(0, (pixels or 0) - len(values))
        await FallingEdge(dut.pix_clk)
        dut.raw_width.value, dut.raw_lines.value = w, h
        dut.raw_start.value = 1
        await FallingEdge(dut.pix_clk)
        dut.raw_start.value = 0
        await ClockCycles(dut.pix_clk, lead)             # the line that d5m_capture drops
        for i, value in enumerate(values[:pixels]):
            if i % w == 0:
                await ClockCycles(dut.pix_clk, blank)
            await FallingEdge(dut.pix_clk)
            dut.raw_valid.value, dut.raw_data.value = 1, value
            if hold > 1:
                await FallingEdge(dut.pix_clk)
                dut.raw_valid.value = 0
                await ClockCycles(dut.pix_clk, hold - 1)
            elif i % w == w - 1 or i == len(values) - 1 or i + 1 == pixels:
                await FallingEdge(dut.pix_clk)
                dut.raw_valid.value = 0
        await ClockCycles(dut.pix_clk, blank)
        if done:
            await FallingEdge(dut.pix_clk)
            dut.raw_done.value = 1
            await FallingEdge(dut.pix_clk)
            dut.raw_done.value = 0
            await with_timeout(RisingEdge(dut.clean_done), 200, "us")
            await FallingEdge(dut.pix_clk)

    def frame(self, like):
        h, w = like.shape
        assert len(self.received) == w * h, len(self.received)
        assert self.sofs == [0]
        assert self.eols == [w * (y + 1) - 1 for y in range(h)]
        return np.array(self.received).reshape(h, w)

    async def blanking(self):
        """Until the noise is evaluated and the average is stored."""
        await ClockCycles(self.dut.pix_clk, 4800)


async def setup(dut, strength=4, enable=1, **memory):
    regs, mem, camera = Registers(dut), BurstMemory(dut, **memory), Camera(dut)
    await start(dut)
    await regs.write("BASE_ADDR", VALUE=BASE)
    await regs.write("STRENGTH", FRAMES=strength)
    await regs.write("CTRL", ENABLE=enable)
    await ClockCycles(dut.clk, HOLD_CYCLES)
    return regs, mem, camera


def scene(rng, w, h, n, noise=60, flat=False):
    """Two halves of different brightness, noise, and a bright square that moves."""
    x, y = np.arange(w), np.arange(h)[:, None]
    light = np.where(x < w // 2, 700, 2600) + 0 * y
    if not flat:
        light = np.where((x >= 7 * n) & (x < 7 * n + 14) & (y >= 4) & (y < 12), 3700, light)
    return np.clip(light + np.rint(rng.normal(0, noise, (h, w))).astype(int), 0, 4095)


async def compare(dut, regs, mem, camera, model, frame, strength, **timing):
    want = model.frame(frame, strength)
    await camera.send(frame, **timing)
    got = camera.frame(frame)
    wrong = np.argwhere(got != want)
    assert not len(wrong), f"{len(wrong)} pixels, first (y, x) = {wrong[0]}: " \
                           f"{got[tuple(wrong[0])]}, not {want[tuple(wrong[0])]}"
    await camera.blanking()
    assert (await regs.read("STATUS"))["AVERAGED"] == model.averaged
    assert (await regs.read("MOTION"))["BLOCKS"] == model.motion
    words = model.words()
    assert [mem.words.get(BASE + 8 * i) for i in range(len(words))] == words
    return got


@cocotb.test()
async def test_off_passes_pixels_unchanged(dut):
    regs, mem, camera = await setup(dut, enable=0)
    rng = np.random.default_rng(1)
    for h, hold in ((8, 1), (6, 3), (2, 1)):
        frame = rng.integers(0, 4096, (h, 72))
        await camera.send(frame, hold=hold)
        assert (camera.frame(frame) == frame).all()
        await camera.blanking()
    assert (mem.reads, mem.writes) == (0, 0)
    assert (await regs.read("FRAMES"))["COUNT"] == 0


@cocotb.test()
async def test_matches_model(dut):
    """Bit for bit, with motion, for sizes that do not fit the blocks."""
    regs, mem, camera = await setup(dut)
    rng = np.random.default_rng(2)
    for w, h, strength, hold in ((160, 24, 4, 1), (72, 18, 12, 2), (64, 22, 15, 1)):
        model = Denoiser()
        model.random = int(dut.u_core.filter_inst.random.value)
        model.noise.levels = [int(v.value) for v in
                              dut.u_core.filter_inst.noise_inst.levels]
        await regs.write("STRENGTH", FRAMES=strength)
        for n in range(7):
            await compare(dut, regs, mem, camera, model, scene(rng, w, h, n), strength, hold=hold)
            assert model.averaged == (n > 0)
        assert model.motion > 0, "the square moved"
    assert await regs.read("FAULTS") == {"READ_LATE": 0, "WRITE_LATE": 0}
    assert (await regs.read("FRAMES"))["COUNT"] == 18


@cocotb.test()
async def test_last_lines_keep_the_pace(dut):
    """The 4 lines after the sensor's last one do not come faster than the others:
    the FIFO of cam_frame_writer cannot hold them (RGB8: 3 bytes per pixel)."""
    regs, mem, camera = await setup(dut)
    rng = np.random.default_rng(5)
    for w, blank in ((80, 24), (80, 400), (160, 90)):
        await camera.send(scene(rng, w, 12, 0), blank=blank)
        gaps = np.diff(camera.eol_times)
        assert len(gaps) == 11
        pace = gaps[:6].max()
        assert pace >= w + blank
        assert gaps[-4:].min() >= pace, gaps
        assert gaps[-4:].max() <= pace + 40, gaps
        await camera.blanking()
    assert await regs.read("FAULTS") == {"READ_LATE": 0, "WRITE_LATE": 0}


@cocotb.test()
async def test_noise_goes_down_and_brightness_stays(dut):
    regs, mem, camera = await setup(dut, strength=12)
    rng = np.random.default_rng(3)
    for n in range(16):
        frame = scene(rng, 160, 16, n, flat=True)
        await camera.send(frame)
        got = camera.frame(frame)
        await camera.blanking()
    truth = scene(rng, 160, 16, 0, noise=0, flat=True)
    assert np.std(got - truth) < 0.4 * np.std(frame - truth), np.std(got - truth)
    assert abs(np.mean(got - truth)) < 3
    noise = (await regs.read("NOISE"))["VALUE"]
    assert abs(noise - 48) < 12, noise            # mean of |normal(0, 60)|


@cocotb.test()
async def test_small_change_is_not_lost(dut):
    """A step far below the noise limit: the average has only 12 bits, but arrives."""
    regs, mem, camera = await setup(dut, strength=12)
    frame = np.full((8, 80), 1000)
    await camera.send(frame)
    await camera.blanking()
    for _ in range(40):
        await camera.send(frame + 5)
        await camera.blanking()
    assert abs(np.mean(camera.frame(frame)) - 1005) < 0.3


@cocotb.test()
async def test_starts_again(dut):
    """After RESTART, another size, or switching off, the first frame is unchanged."""
    regs, mem, camera = await setup(dut)
    rng = np.random.default_rng(4)

    async def frame(w=80, h=8):
        f = scene(rng, w, h, 0)
        await camera.send(f)
        same = (camera.frame(f) == f).all()
        await camera.blanking()
        averaged = (await regs.read("STATUS"))["AVERAGED"]
        assert same != averaged
        return averaged

    assert [await frame(), await frame()] == [0, 1]
    await regs.write("CTRL", ENABLE=1, RESTART=1)
    assert (await regs.read("CTRL")) == {"ENABLE": 1, "RESTART": 0}
    assert [await frame(), await frame()] == [0, 1]
    assert [await frame(h=12), await frame(h=12)] == [0, 1]
    assert [await frame(w=88, h=12), await frame(w=88, h=12)] == [0, 1]
    await regs.write("CTRL", ENABLE=0)
    assert await frame(w=88, h=12) == 0
    await regs.write("CTRL", ENABLE=1)
    assert [await frame(w=88, h=12), await frame(w=88, h=12)] == [0, 1]
