import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge


@cocotb.test()
async def test_real_and_virtual_buttons(dut):
    """A button counts as pressed if the pin is low or the computer presses it."""
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start(start_high=False))
    dut.pin_n.value = 0b11
    await ClockCycles(dut.clk, 4)
    for pins in range(4):
        for virtual in range(4):
            dut.pin_n.value = pins
            dut.altsource_probe_inst.value.value = virtual
            await ClockCycles(dut.clk, 3)
            await FallingEdge(dut.clk)
            assert int(dut.button_n.value) == pins & ~virtual & 0b11
