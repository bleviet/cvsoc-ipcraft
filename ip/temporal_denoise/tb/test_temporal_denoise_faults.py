"""pytest wrapper of temporal_denoise_faults.py, see ip/testing/behavior.py."""

from behavior import behavior_tests

test_faults = behavior_tests(__file__, G_MAX_WIDTH=640)
