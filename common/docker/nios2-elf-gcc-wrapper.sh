#!/usr/bin/env bash
# nios2-elf-gcc-wrapper.sh - lets VS Code ask the compiler in the container for its
# macros and include folders (IntelliSense). It does not build anything.
#
# The folders exist in the container only. `make intellisense` copies them to
# .intellisense/nios2-elf/, and the answer names the copies.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COPY="$REPO_ROOT/.intellisense/nios2-elf"

# -m32 is for VS Code only: it does not know the Nios II and would take 64 bits.
ARGS=()
for arg in "$@"; do [ "$arg" = -m32 ] || ARGS+=("$arg"); done

# In the answer a folder is a line that starts with a space and a slash.
docker run --rm -i --user "$(id -u):$(id -g)" -v "$REPO_ROOT:$REPO_ROOT" \
  cvsoc/quartus:23.1 nios2-elf-gcc "${ARGS[@]}" \
  2> >(sed -E "\\#^ $REPO_ROOT/#! s#^ (/[^ ]*)\$# $COPY\1#" >&2)
