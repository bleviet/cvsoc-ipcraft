"""Runs the tests of the VHDL cores in ip/ on their SystemVerilog variants, with Verilator.

With REFERENCE=1 the VHDL core runs next to the variant (reference.py).
"""

import fcntl
import hashlib
import os
import pathlib
import re
import shutil
import sys

import pytest
import yaml
from cocotb_tools.runner import get_runner
from reference import reference, vhdl_sources
from rtl import cocotb_tests

HERE = pathlib.Path(__file__).parent
IP = HERE.parent / "ip"
CORES = sorted(path.parent.name for path in HERE.glob("*/*.ip.yml"))
# The camera is tested with the three cores in its pixel path.
PIXEL_CORES = ["temporal_denoise", "sensor_correction", "image_enhance"]
# Models of components that only the tools of Altera have
MODELS = {"cam_frame_writer/rtl/cam_ddr_in.sv": "cam_frame_writer/tb/cam_ddr_in_sim.sv"}
EXTRA = {"virtual_buttons": ["virtual_buttons/tb/altsource_probe.sv"]}
# Long test benches run in parts, each with every n-th test.
PARTS = {"cam_frame_writer_behavior": 7, "isp_behavior": 9}
# Every other warning is an error.
LINT = ["-Wall", "-Wno-DECLFILENAME", "-Wno-UNUSEDSIGNAL", "-Wno-UNUSEDPARAM",
        "-Wno-PINCONNECTEMPTY", "-Wno-SYNCASYNCNET"]
REFERENCE = os.environ.get("REFERENCE") == "1"
# Its input is a signal inside a model, which the test bench sets in one of the two only.
NO_REFERENCE = ["virtual_buttons"]
sys.dont_write_bytecode = True  # `make verify` of ip/ would report the cache files


def spec(folder, core):
    return yaml.safe_load((folder / core / f"{core}.ip.yml").read_text())


def sources(core):
    files = next(s for s in spec(HERE, core)["fileSets"] if s["name"] == "RTL_Sources")["files"]
    paths = [str((HERE / core / f["path"]).resolve().relative_to(HERE)) for f in files]
    return [MODELS.get(p, p) for p in paths] + EXTRA.get(core, [])


def generics(core):
    """The small sizes and short times that the test files in ip/ set for the simulation"""
    text = "".join(p.read_text() for p in (IP / core / "tb").glob("test_*.py"))
    return {name: int(value) for name, value in re.findall(r"\b([A-Z]\w+)=(\d+)", text)}


def simulations():
    """(core, module in ip/<core>/tb/, generics) of every test bench"""
    for core in CORES:
        tb = IP / core / "tb"
        if core == "cam_frame_writer":
            for module, width in [("cam_frame_writer_registers", 640),
                                  ("cam_frame_writer_behavior", 640),
                                  ("cam_frame_writer_behavior", 2592), ("isp_behavior", 640)]:
                yield core, module, {"SENSOR_WIDTH": width}
            continue
        for kind in "behavior", "faults", "registers":
            if (tb / f"{core}_{kind}.py").exists():
                yield core, f"{core}_{kind}", generics(core)
        if (tb / f"{core}_test.py").exists():  # generated: the registers with the defaults
            yield core, f"{core}_test", {}


def simulation_count(core, module):
    """As in ip/: behavior_tests() there starts a simulation for each test, because settings
    of a core can outlast its reset. The other test benches run in one or in a few."""
    tb = IP / core / "tb"
    wrapper = tb / f"test_{module}.py"
    if wrapper.exists() and "behavior_tests(__file__" in wrapper.read_text():
        return len(cocotb_tests(tb / f"{module}.py"))
    return PARTS.get(module, 1)


def cases():
    for core, module, values in simulations():
        count = simulation_count(core, module)
        for part in range(count):
            name = "-".join([module, *(str(v) for v in values.values() if core == "cam_frame_writer"),
                             *([f"{part + 1}of{count}"] if count > 1 else [])])
            yield pytest.param(core, module, values, part, count, id=f"{core}-{name}")


def vhdl_files(core, top):
    if core != "cam_frame_writer":
        return vhdl_sources(IP, core)
    models = {k.replace(".sv", ".vhd"): v.replace(".sv", ".vhd") for k, v in MODELS.items()}
    return [f for c in [*PIXEL_CORES, core] for f in vhdl_sources(IP, c, models)] \
        + [IP / core / "tb" / f"{top}.vhd"]


def build(core, values):
    """Compiles a design once for all its tests, which can run in several processes."""
    compare = REFERENCE and core not in NO_REFERENCE
    top = "cam_frame_writer_sim" if core == "cam_frame_writer" else core
    files = sources(core)
    if core == "cam_frame_writer":
        files = [f for c in PIXEL_CORES for f in sources(c)] + files + [f"{core}/tb/{top}.sv"]
    files = [HERE / f for f in dict.fromkeys(files)]
    vhdl = [HERE / "reference.py", *vhdl_files(core, top)] if compare else []
    digest = hashlib.sha256(repr((LINT, values)).encode())
    for path in files + vhdl:
        digest.update(path.read_bytes())
    folder = HERE / ".sim" / core / "-".join(["reference" if compare else "build",
                                                    *(f"{k}{v}" for k, v in values.items())])
    folder.mkdir(parents=True, exist_ok=True)
    stamp = folder / "built"
    with open(folder / "lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if not stamp.exists() or stamp.read_text() != digest.hexdigest():
            stamp.unlink(missing_ok=True)
            lint = LINT
            if compare:  # the translation is not made to be free of warnings
                files += reference(vhdl[1:], top, values, folder)
                lint = ["-Wno-fatal", "-Wno-lint", "-Wno-style", "-Wno-MULTIDRIVEN"]
            get_runner("verilator").build(
                sources=files, hdl_toplevel=top, parameters=values, build_dir=folder, always=True,
                build_args=[*lint, "--timescale", "1ns/1ps", "--build-jobs", "4"],
            )
            stamp.write_text(digest.hexdigest())
    return top, folder


@pytest.mark.parametrize("core", CORES)
def test_same_interface(core):
    """The variant differs only in its files, its pack and the path of the registers."""
    ours, theirs = spec(HERE, core), spec(IP, core)
    for description in ours, theirs:
        del description["fileSets"], description["scaffold_pack"]
    if "memoryMaps" in theirs:
        theirs["memoryMaps"]["import"] = f"../../ip/{core}/{theirs['memoryMaps']['import']}"
    assert ours == theirs


@pytest.mark.parametrize("core,module,values,part,count", list(cases()))
def test_simulation(core, module, values, part, count, monkeypatch, request):
    tb = IP / core / "tb"
    monkeypatch.syspath_prepend(tb)
    top, folder = build(core, values)
    run = folder.parent / f"{folder.name}-tests" / request.node.callspec.id
    run.mkdir(parents=True, exist_ok=True)
    manifest = tb / "verification_manifest.json"
    if manifest.exists():
        shutil.copy(manifest, run)
    # Under pytest the runner fails the test if a cocotb test fails.
    get_runner("verilator").test(
        hdl_toplevel=top, hdl_toplevel_lang="verilog", test_module=module, build_dir=folder,
        testcase=cocotb_tests(tb / f"{module}.py")[part::count], test_dir=run,
        results_xml=str(run / "results.xml"), parameters=values,
        extra_env={"PYTHONDONTWRITEBYTECODE": "1",
                   **{k: str(v) for k, v in values.items() if k == "SENSOR_WIDTH"}},
    )
