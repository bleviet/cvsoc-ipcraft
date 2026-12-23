import cocotb
from avalon import Registers, start


@cocotb.test()
async def test_data_drives_the_leds(dut):
    """The LEDs are off after reset and follow the DATA register."""
    regs = Registers(dut)
    await start(dut)
    assert int(dut.led.value) == 0
    for pattern in (0x01, 0xA5, 0xFF, 0x00):
        await regs.write("DATA", LED=pattern)
        assert int(dut.led.value) == pattern
        assert await regs.read("DATA") == {"LED": pattern}


@cocotb.test()
async def test_version(dut):
    """Software can read which version of the core it talks to."""
    regs = Registers(dut)
    await start(dut)
    assert (await regs.read("VERSION"))["MAJOR"] == 1
