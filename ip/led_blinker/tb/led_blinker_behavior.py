import cocotb
from avalon import start
from cocotb.triggers import FallingEdge


@cocotb.test()
async def test_blink_period(dut):
    """With 20 clock cycles per period the LED changes every 10 cycles."""
    await start(dut)
    levels = []
    for _ in range(100):
        await FallingEdge(dut.clk)
        levels.append(int(dut.led.value))
    changes = [i for i in range(1, 100) if levels[i] != levels[i - 1]]
    assert len(changes) >= 9
    assert {b - a for a, b in zip(changes, changes[1:])} == {10}
