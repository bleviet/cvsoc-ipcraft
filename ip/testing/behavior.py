"""Run the hand-written behavior tests of a core next to the generated ones.

IPCraft generates tb/<core>_test.py, which checks the register map. What the
core does with its registers is tested in tb/<core>_behavior.py. A file
tb/test_<core>_behavior.py makes each of its cocotb tests a pytest test:

    from behavior import behavior_tests

    test_behavior = behavior_tests(__file__, G_DEBOUNCE_CYCLES=8)

The keyword arguments override generics, so that times are short in simulation.
With WAVES=1 each test writes a waveform, ip/.sim/<core>/<test file>/<test>.ghw.
"""

import os
import pathlib
import re
import subprocess

import pytest


def behavior_tests(test_file, **generics):
    tb_dir = pathlib.Path(test_file).parent
    module = pathlib.Path(test_file).stem.removeprefix("test_")
    source = (tb_dir / f"{module}.py").read_text()
    names = re.findall(r"@cocotb\.test\([^)]*\)\s+async def (\w+)", source)
    assert names, f"no cocotb tests in {module}.py"

    @pytest.mark.parametrize("name", names)
    def test_behavior(name):
        sim_args = [f"-g{k}={v}" for k, v in generics.items()]
        if os.environ.get("SIM_WAVES") == "1":
            sim_args.append(f"--wave={os.environ['SIM_BUILD']}/{name}.ghw")
        env = {
            **os.environ,
            "PYTHONPATH": str(pathlib.Path(__file__).parent),
            "SIM_ARGS": " ".join(sim_args),
            "COCOTB_TESTCASE": name,
        }
        result = subprocess.run(
            ["make", f"MODULE={module}"],
            cwd=tb_dir, env=env, capture_output=True, text=True,
        )
        assert result.returncode == 0, (result.stdout + result.stderr)[-4000:]

    return test_behavior
