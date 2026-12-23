#!/usr/bin/env python3
"""Write .intellisense/ for the C/C++ extension of VS Code (make intellisense).

compile_commands.json says for every C file how it is compiled: each phase has
its own main.c, system.h and flags. The flags come from the Makefiles:

  processors in the FPGA, ARM without Linux   make compile-flags in the phase
  programs for Linux                          make -n in software/<program>
  Zephyr                                      the file that its build writes

The header files of the two compilers in the containers are copied next to it,
see common/docker/*-gcc-wrapper.sh.
"""

import json
import os
import re
import shlex
import shutil
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
OUT = REPO / ".intellisense"
IMAGES = {
    "arm-linux-gnueabihf-gcc": "cvsoc/tools:1.0",
    "nios2-elf-gcc": "cvsoc/quartus:23.1",
}


def run(*command, cwd=REPO):
    return subprocess.run(command, cwd=cwd, check=True, text=True,
                          stdout=subprocess.PIPE).stdout


def copy_headers(compiler, image):
    """Copy the include folders of a compiler out of its container."""
    target = OUT / compiler.removesuffix("-gcc")
    if target.exists():
        return
    folders = [line[1:] for line in subprocess.run(
        ["docker", "run", "--rm", image, "bash", "-c", f"{compiler} -xc -E -v - </dev/null"],
        check=True, text=True, capture_output=True).stderr.splitlines() if line.startswith(" /")]
    folders = [f for f in folders if " " not in f]
    partial = target.with_suffix(".partial")
    shutil.rmtree(partial, ignore_errors=True)
    for folder in folders:
        # The compiler names them like bin/../lib/include: that needs a bin, too.
        (partial / folder[1:].split("/..")[0]).mkdir(parents=True, exist_ok=True)
    tar = subprocess.Popen(["docker", "run", "--rm", image, "tar", "-chf", "-", "-C", "/",
                            *(os.path.normpath(f)[1:] for f in folders)],
                           stdout=subprocess.PIPE)
    subprocess.run(["tar", "-C", partial, "-xf", "-"], stdin=tar.stdout, check=True)
    if tar.wait() != 0:
        sys.exit(f"Cannot read the header files of {compiler} from {image}")
    partial.rename(target)


def entry(compiler, folder, flags, source):
    wrapper = REPO / "common/docker" / f"{compiler}-wrapper.sh"
    # In the container the repository is /work.
    flags = [re.sub(r"^(-I)?/work(?=/)", rf"\g<1>{REPO}", f) for f in flags]
    if compiler == "nios2-elf-gcc":
        flags.append("-m32")  # for VS Code, see the wrapper
    source = (folder / source).resolve()
    return {"directory": str(folder), "file": str(source),
            "arguments": [str(wrapper), *flags, "-c", str(source)]}


def bare_metal(phase):
    line = run("make", "-s", "--no-print-directory", "-C", str(phase), "compile-flags")
    compiler, folder, flags, sources = line.strip().split("|")
    if "/build" in f"/{folder}" and not (phase / "build/bsp/system.h").exists():
        print(f"  {phase.name}: system.h is missing until you run make -C {phase.name} app")
    flags = [f for f in shlex.split(flags) if not f.startswith("-Wl,")]
    return [entry(compiler, (phase / folder).resolve(), flags, s) for s in sources.split()]


def linux_program(folder):
    compiler = "arm-linux-gnueabihf-gcc"
    lines = run("make", "-n", "-B", "--no-print-directory", f"CC={compiler}", cwd=folder)
    entries = []
    for line in lines.replace("\\\n", " ").splitlines():
        if not line.startswith(compiler):
            continue
        words = shlex.split(line)[1:]
        if "-o" in words:
            del words[words.index("-o"):words.index("-o") + 2]
        sources = [w for w in words if w.endswith(".c")]
        flags = [w for w in words if w not in sources and not w.startswith("-l")]
        entries += [entry(compiler, folder, flags, s) for s in sources]
    return entries


def main():
    entries = []
    for makefile in sorted(REPO.glob("[0-9]*/Makefile")):
        phase = makefile.parent
        if re.search(r"make/(hps|nios2)\.mk", makefile.read_text()):
            entries += bare_metal(phase)
        for program in sorted(phase.glob("software/*/Makefile")):
            entries += linux_program(program.parent)
    zephyr = REPO / "12_zephyr_led/build/compile_commands.json"
    if zephyr.exists():
        entries += json.loads(zephyr.read_text())

    for compiler, image in IMAGES.items():
        copy_headers(compiler, image)

    # Files that several phases compile: the first one counts.
    unique = {}
    for e in entries:
        unique.setdefault(e["file"], e)
    (OUT / "compile_commands.json").write_text(json.dumps(list(unique.values()), indent=1) + "\n")
    print(f"IntelliSense knows {len(unique)} C files.")


if __name__ == "__main__":
    main()
