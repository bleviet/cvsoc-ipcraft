#!/usr/bin/env python3
"""Compare a phase here (with IPCraft) with the same phase of cvsoc (without).

  make compare PHASE=15            lines written by hand and generated
  make compare PHASE=15 DIFF=1     the differences of the files written by hand

Needs a checkout of cvsoc beside this repository, or CVSOC=<path>.
"""

import argparse
import re
import subprocess
import sys
import tempfile
from collections import defaultdict
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]

# (kind, pattern of the path inside a phase or core); the first match counts.
KINDS = [
    ("Description (YAML)", r"\.(ip|mm)\.yml$"),
    ("Platform Designer component", r"_hw\.tcl$"),
    ("Register documentation", r"_registers\.md$"),
    ("Offsets and masks for C", r"sw/\w+_regs\.h$"),
    ("Driver", r"^ip/\w+/sw/"),
    ("Tests of the cores", r"^ip/\w+/tb/|^\w+/sim/"),
    ("VHDL: top level of the FPGA", r"de10_nano_top\.vhd$"),
    ("VHDL: cores", r"\.vhd$"),
    ("Platform Designer system", r"/qsys/\w+\.tcl$"),
    ("Software", r"/(software|client|daemon|proto)/"),
    ("Build and other files", r""),
]


def tracked(repo, folder):
    """Files that are in version control or would be, relative to `repo`."""
    out = subprocess.run(["git", "-C", repo, "ls-files", "-co", "--exclude-standard", "--", folder],
                         check=True, capture_output=True, text=True).stdout
    return [f for f in out.splitlines() if (repo / f).is_file()]


def lines(path):
    """The lines of a file, or none if it is not text."""
    try:
        return path.read_text(encoding="utf-8").splitlines(keepends=True)
    except UnicodeDecodeError:
        return []


def split_yaml(text):
    """IPCraft adds `versionHistory`, the released register layouts, to the .mm.yml."""
    for i, line in enumerate(text):
        if re.match(r" *versionHistory:", line):
            return text[:i], text[i:]
    return text, []


def cores_of(phase):
    """The cores that a phase names in its Makefile."""
    m = re.search(r"^CORES *:= *(.+)$", (REPO / phase / "Makefile").read_text(), re.M)
    return m.group(1).split() if m else []


def with_ipcraft(phase):
    """(files by hand, files generated): path -> lines."""
    hand, generated = {}, {}
    for f in tracked(REPO, phase):
        if not f.endswith(".md"):
            hand[f] = lines(REPO / f)
    for core in cores_of(phase):
        for f in tracked(REPO, f"ip/{core}"):
            inside = f.split("/", 2)[2]
            if inside.startswith((".ipcraft/", ".vscode/")):
                continue  # IPCraft's own notes and editor settings
            text = lines(REPO / f)
            if (REPO / "ip" / core / ".ipcraft/baseline" / inside).exists():
                generated[f] = text
            elif f.endswith(".mm.yml"):
                hand[f], generated[f] = split_yaml(text)
            else:
                hand[f] = text
    return hand, generated


def without_ipcraft(cvsoc, phase):
    return {f: lines(cvsoc / f) for f in tracked(cvsoc, phase)
            if not f.endswith((".md", ".gitignore"))}


def count(files):
    """kind -> number of lines"""
    result = defaultdict(int)
    for path, text in files.items():
        result[next(kind for kind, pattern in KINDS if re.search(pattern, path))] += len(text)
    return result


def table(phase, before, hand, generated):
    columns = [count(before), count(hand), count(generated)]
    print(f"{phase}, lines of code\n")
    print(f"{'':30}{'cvsoc':>9}{'cvsoc-ipcraft':>26}")
    print(f"{'':30}{'by hand':>9}{'by hand':>14}{'generated':>12}")
    for kind, _ in KINDS:
        row = [c.get(kind, 0) for c in columns]
        if any(row):
            print(f"{kind:30}{row[0] or '-':>9}{row[1] or '-':>14}{row[2] or '-':>12}")
    total = [sum(c.values()) for c in columns]
    print(f"{'Total':30}{total[0]:>9}{total[1]:>14}{total[2]:>12}\n")
    cores = cores_of(phase)
    if cores:
        print(f"Cores counted here: {', '.join(cores)}. Other phases use them too.")
    print("Not counted: common/ and the documentation written by hand, in both.")
    print(f"The differences themselves: make compare PHASE={phase.split('_')[0]} DIFF=1")


def show_diff(before, hand):
    with tempfile.TemporaryDirectory() as tmp:
        for side, files in (("without", before), ("with", hand)):
            for path, text in files.items():
                target = Path(tmp, side, path)
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text("".join(text), encoding="utf-8")
        # Exit code 1 only says that there are differences.
        return subprocess.run(["git", "diff", "--no-index", "--find-renames=30%", "--stat", "--patch",
                               "without", "with"], cwd=tmp).returncode > 1


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("phase", help="number or folder of the phase, such as 15 or 04b")
    p.add_argument("--cvsoc", type=Path, default=REPO.parent / "cvsoc")
    p.add_argument("--diff", action="store_true", help="show the differences")
    args = p.parse_args()

    found = [d.name for d in REPO.glob(f"{args.phase.split('_')[0]}_*") if (d / "Makefile").exists()]
    if not found:
        sys.exit(f"Error: there is no phase {args.phase}; see 'make phases'")
    phase = found[0]
    if not (args.cvsoc / phase).is_dir():
        sys.exit(f"Error: {args.cvsoc} has no {phase}. Get cvsoc first:\n"
                 f"  git clone https://github.com/bleviet/cvsoc.git {args.cvsoc}\n"
                 "or name its folder: make compare PHASE=... CVSOC=<path>")
    before = without_ipcraft(args.cvsoc.resolve(), phase)
    hand, generated = with_ipcraft(phase)
    if args.diff:
        return show_diff(before, hand)
    return table(phase, before, hand, generated)


if __name__ == "__main__":
    sys.exit(main())
