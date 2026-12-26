"""The registers of the FPGA cores, as the GenICam description of the camera lists them.

The camera brings its own description, so the list fits the program that it runs. IPCraft
generates that part from the memory maps in ip/ (ip/<core>/sw/<core>_genicam.xml).
"""

import struct
import xml.etree.ElementTree as ET

NS = "{http://www.genicam.org/GenApi/Version_1_1}"


def fpga_cores(xml):
    """[{name, text, registers: [{name, address, text, fields: [{name, low, width, text}]}]}]

    Empty for a camera whose description has no such part."""
    root = ET.fromstring(xml)
    bases = {n.get("Name"): int(n.findtext(NS + "Value"), 0)
             for n in root.iter(NS + "Integer") if n.find(NS + "Value") is not None}
    cores = []
    for group in root.iter(NS + "Group"):
        registers = []
        for reg in group.iter(NS + "StructReg"):
            fields = []
            for entry in reg.iter(NS + "StructEntry"):
                # Bit 0 of a big-endian register is LSB 31.
                low, high = (31 - int(entry.findtext(NS + tag)) for tag in ("LSB", "MSB"))
                fields.append(dict(name=entry.findtext(NS + "DisplayName").split(".")[-1], low=low,
                                   width=high - low + 1, text=entry.findtext(NS + "ToolTip") or ""))
            registers.append(dict(
                name=reg.get("Comment"), text=reg.findtext(NS + "ToolTip") or "", fields=fields,
                address=int(reg.findtext(NS + "Address"), 0) + bases[reg.findtext(NS + "pAddress")]))
        if registers:
            cores.append(dict(name=group.get("Comment"), registers=registers,
                              text=group.findtext(f"{NS}Category/{NS}ToolTip") or ""))
    return cores


def with_values(gvcp, cores):
    """The same list with the value of every register and field, read now."""
    result = []
    for core in cores:
        addresses = [r["address"] for r in core["registers"]]
        first, end = min(addresses), max(addresses) + 4
        block = gvcp.read_mem(first, end - first)          # one packet for up to 128 registers
        registers = []
        for r in core["registers"]:
            value, = struct.unpack_from(">I", block, r["address"] - first)
            registers.append(dict(r, value=value, fields=[
                dict(f, value=value >> f["low"] & (1 << f["width"]) - 1) for f in r["fields"]]))
        result.append(dict(core, registers=registers))
    return result
