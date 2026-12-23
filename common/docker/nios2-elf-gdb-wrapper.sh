#!/usr/bin/env bash
# nios2-elf-gdb-wrapper.sh - the GDB for the Nios II as a program on this PC, for
# VS Code (miDebuggerPath in .vscode/launch.json): that of a local Quartus 23.1, or
# else that of the container. `make gdb` uses the same one.

LOCAL="${ALTERA_LITE_ROOT:-$HOME/tools/altera_lite}/23.1std/nios2eds/bin/gnu/H-x86_64-pc-linux-gnu/bin/nios2-elf-gdb"

[ -x "$LOCAL" ] && exec "$LOCAL" "$@"
exec "$(dirname "${BASH_SOURCE[0]}")/gdb-container.sh" cvsoc/quartus:23.1 nios2-elf-gdb "$@"
