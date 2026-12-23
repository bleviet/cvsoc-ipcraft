import cocotb
from avalon import Memory, Registers, start
from cocotb.triggers import ClockCycles

WRITE, VERIFY = 0, 1


async def run(dut, regs, mode, base, words, pattern):
    await regs.write("BASE_ADDR", VALUE=base)
    await regs.write("LENGTH", WORDS=words)
    await regs.write("PATTERN", VALUE=pattern)
    await regs.write("CTRL", START=1, MODE=mode)
    for _ in range(50 * words + 20):
        status = await regs.read("STATUS")
        if status["DONE"]:
            return status
    raise AssertionError("the run did not finish")


@cocotb.test()
async def test_write_then_verify(dut):
    regs, memory = Registers(dut), Memory(dut)
    await start(dut)
    status = await run(dut, regs, WRITE, 0x1000, 64, 0xCAFE0000)
    assert status == {"DONE": 1, "ERROR": 0, "ERROR_COUNT": 0}
    assert memory.words == {0x1000 + 4 * i: 0xCAFE0000 + i for i in range(64)}
    assert memory.writes == 64, "each word is written exactly once"

    status = await run(dut, regs, VERIFY, 0x1000, 64, 0xCAFE0000)
    assert status == {"DONE": 1, "ERROR": 0, "ERROR_COUNT": 0}
    assert memory.reads == 64, "each word is read exactly once"


@cocotb.test()
async def test_errors_are_counted(dut):
    regs, memory = Registers(dut), Memory(dut, seed=2)
    await start(dut)
    await run(dut, regs, WRITE, 0x200, 16, 0x100)
    memory.words[0x200] ^= 1
    memory.words[0x210] ^= 0x80000000
    memory.words[0x23C] = 0
    status = await run(dut, regs, VERIFY, 0x200, 16, 0x100)
    assert status == {"DONE": 1, "ERROR": 1, "ERROR_COUNT": 3}
    # The next run starts with a clean result.
    status = await run(dut, regs, WRITE, 0x200, 16, 0x100)
    assert status == {"DONE": 1, "ERROR": 0, "ERROR_COUNT": 0}


@cocotb.test()
async def test_running_and_done(dut):
    regs, memory = Registers(dut), Memory(dut, seed=3)
    await start(dut)
    await regs.write("LENGTH", WORDS=20)
    await regs.write("CTRL", START=1, MODE=WRITE)
    await ClockCycles(dut.clk, 3)
    assert (await regs.read("CTRL"))["RUNNING"] == 1
    assert (await regs.read("STATUS"))["DONE"] == 0
    await ClockCycles(dut.clk, 200)
    assert (await regs.read("CTRL"))["RUNNING"] == 0
    assert (await regs.read("STATUS"))["DONE"] == 1
    assert memory.writes == 20, "START ran once"


@cocotb.test()
async def test_length_zero(dut):
    regs, memory = Registers(dut), Memory(dut)
    await start(dut)
    await run(dut, regs, WRITE, 0, 0, 0)
    assert memory.writes == 0
