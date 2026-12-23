import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge


@cocotb.test()
async def test_reset_is_released_once(dut):
    """The reset is active from the start and falls after G_RESET_CYCLES."""
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start(start_high=False))
    levels = []
    for _ in range(40):
        await FallingEdge(dut.clk)
        levels.append(int(dut.rst.value))
    cycles = int(dut.G_RESET_CYCLES.value)
    assert levels[:cycles] == [1] * cycles
    assert levels[cycles + 1:] == [0] * (40 - cycles - 1)
