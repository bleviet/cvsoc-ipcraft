import cocotb
from avalon import start
from cocotb.triggers import FallingEdge


@cocotb.test()
async def test_light_moves_and_wraps(dut):
    """One LED is on, it moves every 4 cycles and returns to LED 0."""
    await start(dut)
    patterns = []
    for _ in range(4 * 10):
        await FallingEdge(dut.clk)
        value = int(dut.led.value)
        if not patterns or patterns[-1][0] != value:
            patterns.append([value, 0])
        patterns[-1][1] += 1
    values = [p[0] for p in patterns]
    assert values[:9] == [1, 2, 4, 8, 16, 32, 64, 128, 1]
    assert all(count == 4 for _, count in patterns[1:-1])
