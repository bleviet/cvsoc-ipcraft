import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


async def reset_dut(dut):
    """Apply reset sequence to reset_generator."""
    dut.rst.value = 1
    await Timer(100, unit="ns")
    dut.rst.value = 0
    await RisingEdge(dut.clk)
    await RisingEdge(dut.clk)
    dut._log.info("Reset complete")


@cocotb.test()
async def test_basic_smoke(dut):
    """
    Basic smoke test: verify clock and reset behaviour for reset_generator.
    Extend this test with stimulus specific to your design.
    """
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    for _ in range(20):
        await RisingEdge(dut.clk)

