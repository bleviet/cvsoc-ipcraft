"""pytest wrapper of led_runner_behavior.py, see ip/testing/behavior.py."""

from behavior import behavior_tests

test_behavior = behavior_tests(__file__, G_CLK_FREQ_HZ=8, G_STEP_FREQ_HZ=2)
