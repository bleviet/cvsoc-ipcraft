"""Simulate a core with a hand-written test bench: cocotb tests on GHDL.

    from rtl import simulate

    def test_core():
        simulate(__file__, "my_core_behavior", G_WIDTH=8)

Runs all cocotb tests of tb/my_core_behavior.py on the core of the folder. The
sources come from the .ip.yml, in its order. `replace` exchanges a file with a
model of it: {"rtl/vendor.vhd": "tb/vendor_sim.vhd"}, `models` adds files for
components that only the tools of Altera have. `top` names a file in tb/ that is
the top level instead of the core. With WAVES the run writes a
waveform (waves.py) next to its results in ip/.sim/.

A long test bench can run in parts at the same time, each with every n-th test:

    @pytest.mark.parametrize("part", parts(4))
    def test_core(part):
        simulate(__file__, "my_core_behavior", part=part)
"""

import os
import pathlib
import re

import yaml
from cocotb_tools.runner import get_runner
from waves import wave_args


def cocotb_tests(path):
    """The names of the cocotb tests in a file"""
    names = re.findall(r"@cocotb\.test\([^)]*\)\s+async def (\w+)", path.read_text())
    assert names, f"no cocotb tests in {path.name}"
    return names


def parts(count):
    return [f"{i + 1}of{count}" for i in range(count)]


def simulate(test_file, module, replace=None, env=None, models=(), top=None, part="1of1",
             **generics):
    tb = pathlib.Path(test_file).resolve().parent
    core = tb.parent
    spec = yaml.safe_load((core / f"{core.name}.ip.yml").read_text())
    rtl = next(s for s in spec["fileSets"] if s["name"] == "RTL_Sources")["files"]
    sources = [core / (replace or {}).get(f["path"], f["path"]) for f in rtl]
    before = [core / m for m in models]
    after = [core / f"tb/{top}.vhd"] if top else []
    sources = list(dict.fromkeys(p.resolve() for p in before + sources + after))
    number, count = map(int, part.split("of"))
    names = cocotb_tests(tb / f"{module}.py")[number - 1::count]
    # conftest.py names a folder for each test.
    build = pathlib.Path(os.environ["SIM_BUILD"]) / module
    results = build / "results.xml"

    runner = get_runner("ghdl")
    common = dict(hdl_toplevel=top or core.name, build_dir=build, parameters=generics)
    runner.build(sources=sources, build_args=["--std=08"], always=True, **common)
    # Under pytest the runner fails the test if a cocotb test fails.
    runner.test(
        test_module=module, testcase=names, test_dir=build, results_xml=str(results),
        test_args=["--std=08", f"--workdir={build}"],
        plusargs=wave_args(build / module),
        extra_env={"PYTHONPATH": f"{tb}:{pathlib.Path(__file__).parent}", **(env or {})},
        **common,
    )
