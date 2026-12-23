"""Checks of the generated Platform Designer components that no simulation covers."""

import re
from pathlib import Path

import pytest

COMPONENTS = sorted(Path(__file__).parents[1].glob("*/altera/*_hw.tcl"))


@pytest.mark.parametrize("path", COMPONENTS, ids=lambda p: p.name)
def test_address_units(path):
    """Platform Designer takes an unknown unit for WORDS without an error. A master
    with byte addresses then accesses four times the address."""
    text = path.read_text()
    ports = dict(re.findall(r"^add_interface_port (\S+) \S+ address (Input|Output) ", text, re.M))
    units = dict(re.findall(r"^set_interface_property (\S+) addressUnits (\S+)", text, re.M))
    assert units == {name: "WORDS" if way == "Input" else "SYMBOLS" for name, way in ports.items()}
