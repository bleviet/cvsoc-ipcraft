#!/bin/sh
# debug-on-board.sh <port> <program> [arguments] - runs on the board, started by
# `make debug-server`: start a program under gdbserver, for one GDB.
#
# The servers of the image use the same network ports and LEDs. So they pause.

port=$1 program=$2
shift 2

services() {
  for script in /etc/init.d/S4*led*; do
    [ -x "$script" ] && "$script" "$1"
  done
}

# An open connection to our port: state 01 in the list of the kernel, ports in hex
connected() {
  grep -q ":$(printf %04X "$port") [0-9A-F]*:[0-9A-F]* 01 " /proc/net/tcp
}

# If GDB is gone without ending the program, gdbserver would let it run forever.
watch_gdb() {
  until connected; do sleep 1; done
  while connected; do sleep 1; done
  killall gdbserver
}

# HUP: the end of the SSH connection. The servers must not get it as well.
trap 'kill $watcher; trap "" HUP; services start' EXIT
trap 'exit 1' HUP INT TERM

services stop
watch_gdb 2>/dev/null &
watcher=$!
"$(dirname "$0")/gdbserver" --once "localhost:$port" "$program" "$@"
