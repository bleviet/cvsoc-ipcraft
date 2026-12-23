"""The register decoder of cam_frame_writer against its .mm.yml."""

import cocotb

from cam_frame_writer_behavior import SENSOR_WIDTH, setup
from register_map import check_register_map


@cocotb.test()
async def test_register_map(dut):
    _, csr = await setup(dut)
    # CTRL starts the writer and PHASE moves a clock: see the other tests.
    await check_register_map(
        csr.read, csr.write, __file__, skip=["CTRL", "PHASE"],
        reset_values={"WIDTH": SENSOR_WIDTH, "SENSOR_WIDTH": SENSOR_WIDTH},
    )
