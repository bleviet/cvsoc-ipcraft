"""Compare the GenICam description of the camera cores with their .mm.yml."""

import re
import xml.etree.ElementTree as ET
from pathlib import Path

import pytest
import yaml

DESCRIPTIONS = sorted(Path(__file__).parents[1].glob("*/sw/*_genicam.xml"))
NOT_READABLE = ("write-only", "write-self-clearing")


@pytest.mark.parametrize("path", DESCRIPTIONS, ids=lambda p: p.name)
def test_registers(path):
    core = path.parents[1]
    registers = yaml.safe_load((core / f"{core.name}.mm.yml").read_text())[0]["addressBlocks"][0]["registers"]
    prefix = "".join(word.capitalize() for word in core.name.split("_"))
    want = {}
    for r in registers:
        for f in r["fields"]:
            if r["access"] not in NOT_READABLE and f["access"] not in NOT_READABLE:
                high, low = map(int, re.findall(r"\d+", f["bits"]))
                want[f"{prefix}_{r['name']}_{f['name']}"] = (r["name"], r["offset"], high, low)

    root = ET.parse(path).getroot()
    got = {}
    for reg in root.iter("StructReg"):
        assert reg.findtext("AccessMode") == "RO"
        assert reg.findtext("pAddress") == f"{prefix}Base"
        for entry in reg.iter("StructEntry"):
            got[entry.get("Name")] = (reg.get("Comment"), int(reg.findtext("Address"), 16),
                                      31 - int(entry.findtext("MSB")), 31 - int(entry.findtext("LSB")))
    assert got == want
    assert [f.text for f in root.iter("pFeature")] == list(want)
