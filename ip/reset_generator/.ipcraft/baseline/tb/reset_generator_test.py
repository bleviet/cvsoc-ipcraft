import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge


@cocotb.test()
async def test_basic_smoke(dut):
    """
    Basic smoke test for reset_generator.
    Extend this test with stimulus specific to your design.
    """
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())

    for _ in range(20):
        await RisingEdge(dut.clk)

