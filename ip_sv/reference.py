"""Runs the VHDL core next to its SystemVerilog variant and compares them.

GHDL translates the VHDL core with its generics to Verilog, so both run in Verilator. A
checker is bound into the variant, the names that a test bench uses stay the same. It
compares every output on every edge of every clock; the first difference ends the test.
"""

import re
import subprocess

import yaml


def vhdl_sources(ip, core, models=None):
    spec = yaml.safe_load((ip / core / f"{core}.ip.yml").read_text())
    files = next(s for s in spec["fileSets"] if s["name"] == "RTL_Sources")["files"]
    paths = [str((ip / core / f["path"]).resolve().relative_to(ip)) for f in files]
    return [ip / (models or {}).get(path, path) for path in paths]


def add_copies(verilog, vhdl):
    """GHDL (6.0-dev) leaves out some copies of a signal, `read_int <= avs_read`, when it writes
    Verilog, without a message. When it writes the same netlist as VHDL they are there."""
    def add(match):
        module, body = match.group(1), match.group(0)
        text = re.search(rf"^architecture \w+ of {module} is\n(.*?)^end ", vhdl, re.M | re.S).group(1)
        lines = []
        for target, source in re.findall(r"^  (\S+) <= (\S+); -- \(i?signal\)$", text, re.M):
            target, source = (n.strip("\\").removeprefix("wrap_") for n in (target, source))
            driven = re.search(rf"^\s+(assign )?\\?{re.escape(target)}\s*<?= ", body, re.M)
            if not driven and "." not in source:     # outputs of instances are connected directly
                lines.append(f"  assign \\{target} = \\{source} ;\n")
        return body.removesuffix("endmodule") + "".join(lines) + "endmodule"
    return re.sub(r"^module (\w+).*?^endmodule", add, verilog, flags=re.M | re.S)


def check_driven(path, top):
    """Without this a broken translation would look like a broken core."""
    lint = subprocess.run(["verilator", "--lint-only", "-Wno-fatal", "-Wno-lint", "-Wno-style",
                           "-Wwarn-UNDRIVEN", "--top", f"ref_{top}", str(path)],
                          capture_output=True, text=True)
    undriven = re.findall(r"^%(?:Warning-UNDRIVEN|Error).*", lint.stderr, re.M)
    assert not undriven, "\n".join(["GHDL's translation is incomplete:", *undriven])


def reference(files, top, generics, folder):
    """Writes ref_<top>.v and the checker, returns their paths."""
    work = folder / "ghdl"
    work.mkdir(parents=True, exist_ok=True)
    files = list(dict.fromkeys(map(str, files)))
    options = ["--std=08", f"--workdir={work}"]
    subprocess.run(["ghdl", "-a", *options, *files], check=True)
    values = [f"-g{k}={v}" for k, v in generics.items()]
    text, vhdl = (subprocess.run(["ghdl", "synth", *options, f"--out={language}", *values, top],
                                 check=True, capture_output=True, text=True).stdout
                  for language in ("verilog", "vhdl"))
    text = add_copies(text, vhdl)

    ports = re.search(rf"^module {top}\s*\((.*?)\);", text, re.M | re.S).group(1)
    ports = re.findall(r"(input|output)\s+(?:wire |reg )?\s*(\[\d+:\d+\] )?(\w+)", ports)
    modules = re.findall(r"^module (\w+)", text, re.M)
    text = re.sub(rf"\b({'|'.join(modules)})\b", r"ref_\1", text)
    design = folder / f"ref_{top}.v"
    # Names in VHDL may be reserved words of SystemVerilog.
    design.write_text(f'`begin_keywords "1364-2005"\n{text}\n`end_keywords\n')
    check_driven(design, top)

    outputs = [(size, name) for way, size, name in ports if way == "output"]
    clocks = [name for way, _, name in ports if way == "input" and re.search(r"clk$|clk_in$", name)]
    lines = [f"module ref_check ({', '.join(f'input logic {size}{name}' for _, size, name in ports)});",
             *(f"  logic {size}ref_{name};" for size, name in outputs), "  int edges = 0;",
             f"  ref_{top} ref_i ("
             + ", ".join(f".{name}({'ref_' if way == 'output' else ''}{name})" for way, _, name in ports)
             + ");",
             f"  always @({' or '.join(clocks)}) begin", "    edges <= edges + 1;"]
    for _, name in outputs:
        lines += [f"    if ({name} !== ref_{name})",
                  f'      $fatal(1, "{top}.{name}: %h, in VHDL %h", {name}, ref_{name});']
    lines += ["  end", f'  final $display("reference: {len(outputs)} outputs, %0d edges", edges);',
              "endmodule", f"bind {top} ref_check ref_check_i (.*);", ""]
    checker = folder / "ref_check.sv"
    checker.write_text("\n".join(lines))
    return [design, checker]
