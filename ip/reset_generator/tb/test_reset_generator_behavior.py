"""pytest wrapper of reset_generator_behavior.py, see ip/testing/behavior.py."""

from behavior import behavior_tests

test_behavior = behavior_tests(__file__, G_RESET_CYCLES=10)
