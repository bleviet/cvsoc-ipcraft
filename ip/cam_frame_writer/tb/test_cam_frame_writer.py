"""cam_frame_writer with a small sensor, for speed. See ip/testing/rtl.py.

temporal_denoise is in the pixel path as in the FPGA (cam_frame_writer_sim.vhd).
"""

import pathlib

import pytest
import yaml
from rtl import simulate

# The input registers of the FPGA's pins are an Altera component.
MODELS = {"rtl/cam_ddr_in.vhd": "tb/cam_ddr_in_sim.vhd"}
FILTER = pathlib.Path(__file__).resolve().parents[2] / "temporal_denoise"


def simulate_camera(test_file, module, width):
    spec = yaml.safe_load((FILTER / "temporal_denoise.ip.yml").read_text())
    files = next(s for s in spec["fileSets"] if s["name"] == "RTL_Sources")["files"]
    simulate(test_file, module, MODELS, {"SENSOR_WIDTH": str(width)},
             models=[FILTER / f["path"] for f in files], top="cam_frame_writer_sim",
             SENSOR_WIDTH=width)


@pytest.mark.parametrize("module", ["cam_frame_writer_registers", "cam_frame_writer_behavior"])
def test_cam_frame_writer(module):
    simulate_camera(__file__, module, 640)
