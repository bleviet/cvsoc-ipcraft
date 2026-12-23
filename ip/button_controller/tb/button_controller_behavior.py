import cocotb
from avalon import Registers, start
from cocotb.triggers import ClockCycles

SETTLE = 12  # two synchronizer registers, 8 debounce cycles, the register


async def setup(dut):
    dut.button_n.value = 0b11
    regs = Registers(dut)
    await start(dut)
    await ClockCycles(dut.clk, SETTLE)
    return regs


@cocotb.test()
async def test_press_is_captured_until_cleared(dut):
    regs = await setup(dut)
    await regs.write("IRQ_MASK", ENABLE=0b11)
    assert int(dut.irq.value) == 0

    dut.button_n.value = 0b10  # press button 0
    await ClockCycles(dut.clk, SETTLE)
    assert await regs.read("DATA") == {"PRESSED": 0b01}
    assert int(dut.irq.value) == 1

    dut.button_n.value = 0b11  # the release is not an event
    await ClockCycles(dut.clk, SETTLE)
    assert await regs.read("DATA") == {"PRESSED": 0}
    assert await regs.read("EDGE_CAPTURE") == {"PRESSED": 0b01}
    assert int(dut.irq.value) == 1

    await regs.write("EDGE_CAPTURE", PRESSED=0b10)  # the other bit: no effect
    assert int(dut.irq.value) == 1
    await regs.write("EDGE_CAPTURE", PRESSED=0b01)
    assert int(dut.irq.value) == 0
    assert await regs.read("EDGE_CAPTURE") == {"PRESSED": 0}


@cocotb.test()
async def test_mask_blocks_the_interrupt_only(dut):
    regs = await setup(dut)
    await regs.write("IRQ_MASK", ENABLE=0b01)
    dut.button_n.value = 0b01  # press button 1, which is masked
    await ClockCycles(dut.clk, SETTLE)
    assert await regs.read("EDGE_CAPTURE") == {"PRESSED": 0b10}
    assert int(dut.irq.value) == 0
    await regs.write("IRQ_MASK", ENABLE=0b10)
    assert int(dut.irq.value) == 1


@cocotb.test()
async def test_bouncing_counts_once(dut):
    """Pulses shorter than the debounce time are ignored."""
    regs = await setup(dut)
    for _ in range(5):
        dut.button_n.value = 0b10
        await ClockCycles(dut.clk, 5)
        dut.button_n.value = 0b11
        await ClockCycles(dut.clk, 3)
    await ClockCycles(dut.clk, SETTLE)
    assert await regs.read("EDGE_CAPTURE") == {"PRESSED": 0}
    dut.button_n.value = 0b10
    await ClockCycles(dut.clk, SETTLE)
    assert await regs.read("EDGE_CAPTURE") == {"PRESSED": 0b01}
