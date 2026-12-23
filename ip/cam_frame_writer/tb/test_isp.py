"""The image pipeline of cam_frame_writer against the model in isp_model.py."""

from rtl import simulate
from test_cam_frame_writer import MODELS


def test_isp():
    simulate(__file__, "isp_behavior", MODELS, {"SENSOR_WIDTH": "640"}, SENSOR_WIDTH=640)
