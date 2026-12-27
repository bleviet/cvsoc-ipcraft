"""cam_frame_writer with a small sensor, for speed. See ip/testing/rtl.py.

temporal_denoise, sensor_correction and image_enhance are in the pixel path as in the
FPGA (cam_frame_writer_sim.vhd).
"""

import pathlib

import pytest
import yaml
from rtl import parts, simulate

# The input registers of the FPGA's pins are an Altera component.
MODELS = {"rtl/cam_ddr_in.vhd": "tb/cam_ddr_in_sim.vhd"}
IP = pathlib.Path(__file__).resolve().parents[2]
PIXEL_CORES = ("temporal_denoise", "sensor_correction", "image_enhance")


def simulate_camera(test_file, module, width, part="1of1"):
    files = []
    for core in PIXEL_CORES:
        spec = yaml.safe_load((IP / core / f"{core}.ip.yml").read_text())
        rtl = next(s for s in spec["fileSets"] if s["name"] == "RTL_Sources")["files"]
        files += [IP / core / f["path"] for f in rtl]
    simulate(test_file, module, MODELS, {"SENSOR_WIDTH": str(width)},
             models=files, top="cam_frame_writer_sim", part=part,
             SENSOR_WIDTH=width)


def test_registers():
    simulate_camera(__file__, "cam_frame_writer_registers", 640)


@pytest.mark.parametrize("part", parts(7))
def test_cam_frame_writer(part):
    simulate_camera(__file__, "cam_frame_writer_behavior", 640, part)
