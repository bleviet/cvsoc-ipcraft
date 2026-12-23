#!/bin/bash
# Run a Python program that receives a UDP stream from the board.
#
# WSL2 is normally behind address translation (NAT): the board can answer it, but
# cannot send a stream to it. Then the program runs with the Python of Windows,
# which has the network adapter. Everywhere else this is just python3.
#
#   stream-python.sh client/viewer.py --host 192.168.1.100

set -e

if [ "$(wslinfo --networking-mode 2>/dev/null)" != nat ]; then
  exec python3 "$@"
fi

script=$(wslpath -w "$(realpath "$1")")
shift
# Without these, the output of a running program stays invisible, and Windows
# leaves its own compiled files in the project.
export PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
export WSLENV="${WSLENV:+$WSLENV:}PYTHONUNBUFFERED:PYTHONDONTWRITEBYTECODE"

# Start Python itself, not `uv run`: stopping that leaves its Python running.
windows_home=$(wslpath "$(cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\r')" 2>/dev/null || true)
for uv in "$(command -v uv.exe || true)" "$windows_home/.local/bin/uv.exe"; do
  if [ -x "$uv" ]; then
    python=$("$uv" python find --no-project 2>/dev/null | tr -d '\r' || true)
    if [ -n "$python" ]; then
      exec "$(wslpath "$python")" "$script" "$@"
    fi
  fi
done
# python.exe can exist without a working Python behind it.
if python.exe -c '' > /dev/null 2>&1; then
  exec python.exe "$script" "$@"
fi

echo "Error: WSL cannot receive the stream of the board, and Windows has no Python." >&2
echo "Install one on Windows (winget install astral-sh.uv, then uv python install), and try again." >&2
exit 1
