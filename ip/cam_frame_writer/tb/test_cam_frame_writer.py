"""cam_frame_writer with a small sensor, for speed. See ip/testing/rtl.py."""

import pytest
from rtl import simulate

# The input registers of the FPGA's pins are an Altera component.
MODELS = {"rtl/cam_ddr_in.vhd": "tb/cam_ddr_in_sim.vhd"}


@pytest.mark.parametrize("module", ["cam_frame_writer_registers", "cam_frame_writer_behavior"])
def test_cam_frame_writer(module, width=640):
    simulate(__file__, module, MODELS, {"SENSOR_WIDTH": str(width)}, SENSOR_WIDTH=width)
