"""pytest wrapper of button_controller_behavior.py, see ip/testing/behavior.py."""

from behavior import behavior_tests

test_behavior = behavior_tests(__file__, G_DEBOUNCE_CYCLES=8)
