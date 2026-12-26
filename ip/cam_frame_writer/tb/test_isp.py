"""The image pipeline of cam_frame_writer against the model in isp_model.py."""

from test_cam_frame_writer import simulate_camera


def test_isp():
    simulate_camera(__file__, "isp_behavior", 640)
