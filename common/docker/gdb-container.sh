#!/usr/bin/env bash
# gdb-container.sh <image> <gdb> [arguments] - a GDB in a container for VS Code.
#
# The repository has the same path in the container, so the paths that VS Code
# gives to GDB are right there. --network host: GDB reaches the server that
# `make gdb-server` starts.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
NAME="cvsoc-gdb-$$"
image=$1; shift

# If VS Code ends while the program runs, neither its debug adapter (our parent) nor
# GDB notices it, and they keep the server and the USB-Blaster busy. So watch the
# process that started the adapter, and remove the container when it is gone.
OWNER=$(ps -o ppid= -p $PPID | tr -d ' ')
setsid bash -c "while kill -0 $OWNER && kill -0 $$; do sleep 1; done; docker kill $NAME" \
  </dev/null >/dev/null 2>&1 &

exec docker run --rm -i --name "$NAME" --network host --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -v "$REPO_ROOT:$REPO_ROOT" "$image" "$@"
