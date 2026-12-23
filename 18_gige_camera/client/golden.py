"""The model of the test pattern that the simulation of the core uses, too."""

import pathlib
import sys

IP = pathlib.Path(__file__).resolve().parent.parent.parent / "ip"
sys.path.insert(0, str(IP / "cam_frame_writer" / "tb"))

import tpg_model  # noqa: E402, F401
