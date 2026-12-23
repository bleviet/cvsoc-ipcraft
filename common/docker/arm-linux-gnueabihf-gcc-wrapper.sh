#!/usr/bin/env bash
# arm-linux-gnueabihf-gcc-wrapper.sh - lets VS Code ask the compiler in the container for its
# macros and include folders (IntelliSense). It does not build anything.
#
# The folders exist in the container only. `make intellisense` copies them to
# .intellisense/arm-linux-gnueabihf/, and the answer names the copies.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COPY="$REPO_ROOT/.intellisense/arm-linux-gnueabihf"

# In the answer a folder is a line that starts with a space and a slash.
docker run --rm -i --user "$(id -u):$(id -g)" -v "$REPO_ROOT:$REPO_ROOT" \
  cvsoc/tools:1.0 arm-linux-gnueabihf-gcc "$@" \
  2> >(sed -E "\\#^ $REPO_ROOT/#! s#^ (/[^ ]*)\$# $COPY\1#" >&2)
