"""Checks of the generated Platform Designer components that no simulation covers."""

import re
from pathlib import Path

import pytest
import yaml

ROOT = Path(__file__).parents[2]
COMPONENTS = sorted(Path(__file__).parents[1].glob("*/altera/*_hw.tcl"))


@pytest.mark.parametrize("path", COMPONENTS, ids=lambda p: p.name)
def test_address_units(path):
    """Platform Designer takes an unknown unit for WORDS without an error. A master
    with byte addresses then accesses four times the address."""
    text = path.read_text()
    ports = dict(re.findall(r"^add_interface_port (\S+) \S+ address (Input|Output) ", text, re.M))
    units = dict(re.findall(r"^set_interface_property (\S+) addressUnits (\S+)", text, re.M))
    assert units == {name: "WORDS" if way == "Input" else "SYMBOLS" for name, way in ports.items()}


@pytest.mark.parametrize("path", sorted(ROOT.glob("ip*/*/altera/*_hw.tcl")),
                         ids=lambda p: str(p.relative_to(ROOT)))
def test_resets(path):
    """The component has the resets of the .ip.yml and no others: Quartus stops when a
    component has a port that the RTL does not have. No interface is declared twice."""
    core = path.parents[1]
    spec = yaml.safe_load((core / f"{core.name}.ip.yml").read_text())
    interfaces = re.findall(r"^add_interface (\S+) (\S+)", path.read_text(), re.M)
    names = [name for name, _ in interfaces]
    assert len(names) == len(set(names))
    assert [n for n, kind in interfaces if kind == "reset"] == [r["name"] for r in spec.get("resets", [])]
