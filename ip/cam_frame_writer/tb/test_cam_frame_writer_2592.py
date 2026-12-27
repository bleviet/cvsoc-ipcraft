"""cam_frame_writer with the width of the real sensor: other colour bar limits."""

import pytest
from rtl import parts
from test_cam_frame_writer import simulate_camera


@pytest.mark.parametrize("part", parts(7))
def test_cam_frame_writer_2592(part):
    simulate_camera(__file__, "cam_frame_writer_behavior", 2592, part)
