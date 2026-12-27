"""The serial console of the board for the viewer: keeps the port open and what has arrived.

One thread has the port. Everybody else asks for the output from a position on, so a page
that is loaded later, or for a second time, shows the start of the board, too.
Knows nothing about HTTP.
"""

import threading

import serial_port

BAUD = 115200                              # console=ttyS0,115200n8 of the kernel
HISTORY = 256 << 10
INPUT_MAX = 64 << 10
PIECE = 64                                 # bytes sent before reading again
RETRY = 1.0


class ConsoleError(Exception):
    """The text is for the user."""


class Console:
    def __init__(self, port="", baud=BAUD, ports=serial_port.ports, open_port=serial_port.SerialPort):
        """`port`: the one to offer first"""
        self._wish, self._baud, self._ports, self._open_port = port, baud, ports, open_port
        self._changed = threading.Condition()          # guards what follows
        self._output = bytearray()
        self._start = 0                    # position of its first byte since the start of the viewer
        self._input = bytearray()
        self._port_name = ""
        self._error = ""
        self._state = "closed"             # "open", "lost": the cable was pulled, tries again
        self._using = threading.Lock()     # one open() or close() at a time
        self._thread = None
        self._stop = threading.Event()

    # ── The port ──────────────────────────────────────────────────────────
    def ports(self):
        names = self._ports()
        return [self._wish] + [n for n in names if n != self._wish] if self._wish else names

    def state(self):
        names = self.ports()
        with self._changed:
            return dict(state=self._state, port=self._port_name, error=self._error, baud=self._baud,
                        ports=names)

    def open(self, name=""):
        """Without a name: stays with the port in use, or takes the first one."""
        with self._using:
            if self._state != "closed" and name in ("", self._port_name):
                return
            names = self.ports()
            name = name or next(iter(names), "")
            if not name:
                raise ConsoleError("No serial port found. Connect the UART socket of the board (J4) "
                                   "to this PC with a USB cable.")
            if name not in names:                  # a page must not open any file of this PC
                raise ConsoleError(f"{name} is not a serial port of this PC.")
            self._close()
            try:
                port = self._open_port(name, self._baud)
            except OSError as e:
                raise ConsoleError(str(e)) from None
            self._stop.clear()
            self._set("open", name)
            self._thread = threading.Thread(target=self._run, args=(port, name), daemon=True)
            self._thread.start()

    def close(self):
        with self._using:
            self._close()

    def _close(self):
        self._stop.set()
        if self._thread:
            self._thread.join()
            self._thread = None
        self._set("closed", "")

    def _set(self, state, name, error=""):
        with self._changed:
            self._state, self._port_name, self._error = state, name, error
            if state != "open":
                self._input.clear()        # nothing that was typed runs much later by surprise

    def _run(self, port, name):
        while not self._stop.is_set():
            try:
                if port is None:
                    port = self._open_port(name, self._baud)
                    self._set("open", name)
                self._send(port)
                data = port.read()
                if data:
                    self._add(data)
            except OSError as e:
                if port:
                    port.close()
                    port = None
                self._set("lost", name, str(e))
                self._stop.wait(RETRY)
        if port:
            port.close()

    # ── Data ──────────────────────────────────────────────────────────────
    def _send(self, port):
        with self._changed:
            piece = bytes(self._input[:PIECE])
        if piece:
            sent = port.write(piece)
            with self._changed:
                del self._input[:sent]

    def _add(self, data):
        with self._changed:
            self._output += data
            if len(self._output) > HISTORY:
                # Down to three quarters, and from the start of a line on
                cut = len(self._output) - HISTORY * 3 // 4
                cut = self._output.find(b"\n", cut, cut + 4096) + 1 or cut
                del self._output[:cut]
                self._start += cut
            self._changed.notify_all()

    def write(self, data):
        with self._changed:
            if self._state != "open":
                raise ConsoleError("The console is not connected.")
            if len(self._input) + len(data) > INPUT_MAX:
                raise ConsoleError("Too much text at once.")
            self._input += data

    def read(self, position, timeout=10.0):
        """What has arrived since `position`: (position of the first byte, bytes). Waits for
        something new. The position differs from the one asked for if that is not there (any more)."""
        def end():
            return self._start + len(self._output)
        with self._changed:
            if not self._start <= position <= end():
                position = self._start
            self._changed.wait_for(lambda: end() > position, timeout)
            position = max(position, self._start)
            return position, bytes(self._output[position - self._start:])
