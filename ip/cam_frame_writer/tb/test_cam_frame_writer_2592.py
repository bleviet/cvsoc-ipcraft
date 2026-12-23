"""cam_frame_writer with the width of the real sensor: other colour bar limits."""

from rtl import simulate
from test_cam_frame_writer import MODELS


def test_cam_frame_writer_2592():
    simulate(__file__, "cam_frame_writer_behavior", MODELS, {"SENSOR_WIDTH": "2592"},
             SENSOR_WIDTH=2592)
