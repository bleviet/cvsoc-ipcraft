"""The register decoder of hdmi_preview against its .mm.yml."""

import cocotb

from hdmi_preview_behavior import setup
from register_map import check_register_map


@cocotb.test()
async def test_register_map(dut):
    _, csr, _ = await setup(dut, 64, 8)
    await check_register_map(csr.read, csr.write, __file__)
