"""pytest wrapper of virtual_buttons_behavior.py, see ip/testing/rtl.py."""

from rtl import simulate


def test_core():
    simulate(__file__, "virtual_buttons_behavior", models=["tb/altsource_probe.vhd"])
