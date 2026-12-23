#!/usr/bin/env bash
# arm-none-eabi-gdb-wrapper.sh - the GDB for the ARM cores as a program on this PC,
# for VS Code (miDebuggerPath in .vscode/launch.json). `make gdb` uses the same one.

exec "$(dirname "${BASH_SOURCE[0]}")/gdb-container.sh" cvsoc/tools:1.0 arm-none-eabi-gdb "$@"
