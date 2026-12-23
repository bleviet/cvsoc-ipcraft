"""hdmi_preview with a tiny screen, so that a frame takes a few thousand clocks."""

import pytest
from rtl import simulate

# The same as at the top of hdmi_preview_behavior.py
SCREEN = dict(H_ACTIVE=64, H_FP=4, H_SYNC=4, H_BP=8, V_ACTIVE=8, V_FP=1, V_SYNC=1, V_BP=2)


@pytest.mark.parametrize("module", ["hdmi_preview_registers", "hdmi_preview_behavior"])
def test_hdmi_preview(module):
    simulate(__file__, module, **SCREEN)
