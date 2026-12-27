"""The DE10-Nano has no clock that runs without power: it starts in 1970, and then no
certificate is valid yet. So the time is written to a file every hour, and at the start the
board goes on from there. That is too early, but never by more than the board was off.
`make provision` sets the right time, and a time server (NTP) would keep it.
"""

import os
import time

EVERY = 3600


def restore(path: str) -> None:
    """Never puts the clock back."""
    try:
        saved = os.stat(path).st_mtime
    except OSError:
        return
    if saved > time.time():
        time.clock_settime(time.CLOCK_REALTIME, saved)


def save(path: str) -> None:
    with open(path, "a"):
        os.utime(path)
