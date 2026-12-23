"""The live connection to the board: its LEDs, buttons and switches.

Runs `make board-link` (common/make/quartus.mk), which reads the pins of the
FPGA over the USB-Blaster and presses the virtual buttons, see board_link.tcl.
Only one program can use the USB-Blaster. So the link makes room for every step
that needs it (pause, resume), and ends when no page shows the board any more.
"""

import os
import re
import signal
import subprocess
import threading
import time

PINS = re.compile(r"^@ pins ([01]) ([01]{8}) ([01]{2}) ([01]{4})$")
BUTTONS = re.compile(r"^@ buttons ([01])$")
ERROR = re.compile(r"^(?:Error: |ERROR: |usbipd: error: |The USB-Blaster |Windows does not see )")

START_TIME = 60  # seconds until the first pins must be there
IDLE_TIME = 20   # seconds without a page before the link ends
HOLD_TIME = 10   # longest press, if the page is closed with a button held down


class BoardLink:
    """States: off, starting, on, paused (a step uses the USB-Blaster), error."""

    def __init__(self, command, kill_containers=None, env=None):
        """`command` returns (argv, folder) of the program to run."""
        self.command, self.kill_containers, self.env = command, kill_containers, env
        self.change = threading.Condition()
        self.state, self.message = "off", None
        self.pins, self.buttons = None, False
        self.number = 0       # counts the changes, for those who wait for one
        self.wanted = False   # a page has asked for the board
        self.paused_by = None
        self.proc = None
        self.watchers, self.last_seen = 0, 0.0
        self.release = None   # timer that ends a forgotten press

    # what the page sees

    def view(self):
        with self.change:
            data = {"number": self.number, "state": self.state, "message": self.message, "buttons": self.buttons}
            if self.pins:
                configured, leds, keys, switches = self.pins
                data.update(configured=configured == "1", leds=int(leds[::-1], 2),
                            keys=[k == "0" for k in keys], switches=[s == "1" for s in switches])
            return data

    def wait(self, number, timeout):
        """The next view that is newer than `number`, or None after `timeout`."""
        with self.change:
            if self.change.wait_for(lambda: self.number != number, timeout):
                return self.view()
        return None

    def _show(self, **changes):
        with self.change:
            for name, value in changes.items():
                setattr(self, name, value)
            self.number += 1
            self.change.notify_all()

    # requests

    def connect(self):
        with self.change:
            self.wanted, self.last_seen = True, time.time()
            if self.paused_by is None and self.proc is None:
                self._start()

    def disconnect(self):
        with self.change:
            self.wanted = False
        self._stop()
        self._show(state="off", message=None, pins=None, buttons=False)

    def pause(self, title):
        """Free the USB-Blaster for the step `title`. Returns when it is free."""
        with self.change:
            self.paused_by = title
        self._stop()
        if self.wanted:
            self._show(state="paused", message=title, pins=None, buttons=False)

    def resume(self):
        with self.change:
            self.paused_by = None
            if self.wanted and self.proc is None:
                self._start()

    def press(self, mask):
        """Hold the virtual buttons down: bit 0 is KEY0. 0 releases them."""
        with self.change:
            if self.release:
                self.release.cancel()
                self.release = None
            if self.state != "on" or not self.buttons:
                return False
            if mask:
                self.release = threading.Timer(HOLD_TIME, self.press, [0])
                self.release.daemon = True
                self.release.start()
            try:
                self.proc.stdin.write(f"press {mask}\n".encode())
                self.proc.stdin.flush()
            except OSError:
                return False
            return True

    def watch(self, on):
        """A page starts or stops to show the board."""
        with self.change:
            self.watchers += 1 if on else -1
            self.last_seen = time.time()

    # the program

    def _start(self):
        argv, folder = self.command()
        self._show(state="starting", message=None, pins=None, buttons=False)
        try:
            self.proc = subprocess.Popen(argv, cwd=folder, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                         stderr=subprocess.STDOUT, start_new_session=True, env=self.env() if self.env else None)
        except OSError as e:
            return self._show(state="error", message=str(e))
        threading.Thread(target=self._read, args=(self.proc,), daemon=True).start()
        threading.Thread(target=self._guard, args=(self.proc,), daemon=True).start()

    def _read(self, proc):
        errors = []
        for raw in proc.stdout:
            line = raw.decode("utf-8", "replace").strip()
            if m := PINS.match(line):
                errors.clear()
                if self.proc is proc:
                    self._show(state="on", message=None, pins=m.groups())
            elif m := BUTTONS.match(line):
                if self.proc is proc:
                    self._show(buttons=m[1] == "1")
            elif ERROR.match(line):
                errors.append(line)
        proc.wait()
        proc.stdout.close()
        try:
            proc.stdin.close()
        except OSError:
            pass
        with self.change:
            if self.proc is not proc:
                return  # it was stopped
            self.proc = None
            self.wanted = False
            self._show(state="error", pins=None, buttons=False,
                       message=errors[0] if errors else "The connection to the board has ended.")

    def _guard(self, proc):
        """End a start that hangs, and a link that nobody looks at."""
        started = time.time()
        while proc.poll() is None:
            time.sleep(0.5)
            now = time.time()
            if self.proc is not proc:
                return
            if self.state == "starting" and now - started > START_TIME:
                self._stop()
                with self.change:
                    self.wanted = False
                return self._show(state="error", message="The board did not answer. Check its power and the USB cable.")
            if not self.watchers and now - self.last_seen > IDLE_TIME:
                return self.disconnect()

    def _stop(self):
        """End the program and wait for it, so that the USB-Blaster is free."""
        with self.change:
            proc, self.proc = self.proc, None
            if self.release:
                self.release.cancel()
                self.release = None
        if proc is None:
            return
        try:
            proc.stdin.close()  # the program releases the buttons and ends
        except OSError:
            pass
        try:
            proc.wait(timeout=8)  # it also finishes its start first
        except subprocess.TimeoutExpired:
            for sig in (signal.SIGTERM, signal.SIGKILL):
                try:
                    if self.kill_containers:
                        self.kill_containers()
                    os.killpg(proc.pid, sig)
                    proc.wait(timeout=5)
                    break
                except (ProcessLookupError, subprocess.TimeoutExpired):
                    continue

    def close(self):
        self.disconnect()
