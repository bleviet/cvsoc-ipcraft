"""pytest wrapper of led_blinker_behavior.py, see ip/testing/behavior.py."""

from behavior import behavior_tests

test_behavior = behavior_tests(__file__, G_CLK_FREQ_HZ=20, G_BLINK_FREQ_HZ=1)
