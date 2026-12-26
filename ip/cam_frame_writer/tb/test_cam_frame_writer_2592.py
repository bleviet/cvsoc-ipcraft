"""cam_frame_writer with the width of the real sensor: other colour bar limits."""

from test_cam_frame_writer import simulate_camera


def test_cam_frame_writer_2592():
    simulate_camera(__file__, "cam_frame_writer_behavior", 2592)
