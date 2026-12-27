"""The image pipeline of cam_frame_writer against the model in isp_model.py."""

import pytest
from rtl import parts
from test_cam_frame_writer import simulate_camera


@pytest.mark.parametrize("part", parts(9))
def test_isp(part):
    simulate_camera(__file__, "isp_behavior", 640, part)
