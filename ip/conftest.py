"""Shared pytest setup: keep the simulator's files out of the cores.

`ipcraft verify` compares a core's folder with a fresh generation and reports
every extra file. So each test builds in a folder of its own,
ip/.sim/<core>/<test file>/<parameters of the test>/, and tests can run at the same time.
"""

import os
import pathlib
import sys

import pytest
from waves import wave_args

sys.dont_write_bytecode = True

# With WAVES=1 the generated Makefiles write a waveform into the folder of the
# core. testing/waves.py writes them to .sim/ and looks at SIM_WAVES.
# setdefault: pytest's worker processes load this file again.
os.environ.setdefault("SIM_WAVES", os.environ.get("WAVES", "0"))
os.environ["WAVES"] = "0"
os.environ.pop("MAKEFLAGS", None)  # would pass `make test WAVES=1` on, too

SIM_DIR = pathlib.Path(__file__).parent / ".sim"


@pytest.fixture(autouse=True)
def simulation_dir(request, monkeypatch):
    test_file = pathlib.Path(request.node.fspath)
    build = SIM_DIR / test_file.parent.parent.name / test_file.stem
    if hasattr(request.node, "callspec"):
        build /= request.node.callspec.id
    build.mkdir(parents=True, exist_ok=True)
    monkeypatch.setenv("SIM_BUILD", str(build))
    monkeypatch.setenv("COCOTB_RESULTS_FILE", str(build / "results.xml"))
    monkeypatch.setenv("PYTHONDONTWRITEBYTECODE", "1")
    # For the generated tests. Their Makefiles add to SIM_ARGS.
    waves = wave_args(build / request.node.name)
    monkeypatch.setenv("SIM_ARGS", " ".join(waves))
    if waves:
        # cocotb's Makefile sets 1 ps. A GHW file does not name its unit, and all viewers
        # take fs: 10 ns would look like 10 ps.
        monkeypatch.setenv("COCOTB_HDL_TIMEPRECISION", "1fs")
