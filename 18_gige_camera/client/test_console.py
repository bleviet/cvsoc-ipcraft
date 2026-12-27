#!/usr/bin/env python3
"""Tests of the serial console in the viewer, with a pseudo terminal as the board.

Run via `make test`.
"""

import json
import os
import pathlib
import pty
import socket
import subprocess
import sys
import tempfile
import threading
import time
import tty
import unittest
import urllib.error
import urllib.request

import console
import serial_port
import viewer

HERE = pathlib.Path(__file__).resolve().parent


def wait_for(condition, timeout=5.0):
    deadline = time.monotonic() + timeout
    while not condition():
        if time.monotonic() > deadline:
            raise AssertionError("waited in vain")
        time.sleep(0.01)


class Board:
    """The other end of the cable. Its port has a fixed name, like a real one."""

    def __init__(self, link):
        self.link = pathlib.Path(link)
        self.plug()

    def plug(self):
        self.fd, port = pty.openpty()
        tty.setraw(self.fd)
        self.link.unlink(missing_ok=True)
        self.link.symlink_to(os.ttyname(port))
        os.close(port)

    def unplug(self):
        os.close(self.fd)
        self.link.unlink()

    def write(self, data):
        os.write(self.fd, data)

    def read(self, size):
        data = b""
        while len(data) < size:
            data += os.read(self.fd, size - len(data))
        return data


class ConsoleTest(unittest.TestCase):

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.name = f"{folder.name}/ttyBoard"
        self.board = Board(self.name)
        self.console = console.Console(self.name, ports=lambda: [])
        self.addCleanup(self.console.close)

    def output(self, text):
        """Wait until all of `text` has arrived."""
        wait_for(lambda: self.console.read(0, 0)[1].endswith(text))

    def test_both_directions(self):
        self.console.open()
        self.assertEqual(self.console.state()["state"], "open")
        self.board.write(b"login: ")
        self.output(b"login: ")
        everything = bytes(range(256)) * 8     # also 0x03, 0x11, 0x13 and 0xFF go through
        self.console.write(everything)
        self.assertEqual(self.board.read(len(everything)), everything)
        self.board.write(everything[:1024])
        self.output(everything[:1024])

    def test_positions(self):
        self.console.open()
        self.board.write(b"U-Boot\r\n")
        self.output(b"U-Boot\r\n")
        self.assertEqual(self.console.read(2, 0), (2, b"Boot\r\n"))
        self.assertEqual(self.console.read(8, 0), (8, b""))
        # A position from an earlier run of the viewer: everything from the start
        self.assertEqual(self.console.read(5000, 0), (0, b"U-Boot\r\n"))
        self.assertEqual(self.console.read(-1, 0), (0, b"U-Boot\r\n"))
        threading.Timer(0.1, self.board.write, (b"Linux",)).start()
        started = time.monotonic()
        position, data = self.console.read(8, 5)
        self.assertEqual((position, data[:1]), (8, b"L"))
        self.assertLess(time.monotonic() - started, 2)

    def test_history_has_a_limit(self):
        self.console.open()
        line = b"0123456789abcde\n"
        total = console.HISTORY * 2
        for _ in range(total // 1024):
            self.board.write(line * 64)
        wait_for(lambda: sum(map(len, [self.console.read(0, 0)[1]])) + self.console.read(0, 0)[0] == total)
        start, data = self.console.read(0, 0)
        self.assertLessEqual(len(data), console.HISTORY)
        self.assertGreater(len(data), console.HISTORY // 2)
        self.assertEqual((start % 16, data[:16]), (0, line))       # starts with a whole line

    def test_cable_pulled_and_back(self):
        self.console.open()
        self.board.write(b"before ")
        self.output(b"before ")
        self.board.unplug()
        wait_for(lambda: self.console.state()["state"] == "lost")
        with self.assertRaises(console.ConsoleError):
            self.console.write(b"reboot\n")    # must not run when the cable is back
        self.board.plug()
        wait_for(lambda: self.console.state()["state"] == "open")
        self.board.write(b"after")
        self.output(b"before after")
        self.board.unplug()
        wait_for(lambda: self.console.state()["state"] == "lost")
        self.console.close()                   # also while it is away
        self.assertEqual(self.console.state()["state"], "closed")
        self.board.plug()

    def test_port_in_use_or_missing(self):
        other = serial_port.SerialPort(self.name, console.BAUD)
        with self.assertRaisesRegex(console.ConsoleError, "in use by another program"):
            self.console.open()
        other.close()
        self.console.open()
        with self.assertRaisesRegex(OSError, "in use"):
            serial_port.SerialPort(self.name, console.BAUD)
        self.console.open()                    # a second page
        self.console.close()
        serial_port.SerialPort(self.name, console.BAUD).close()    # free again
        with self.assertRaisesRegex(console.ConsoleError, "not a serial port of this PC"):
            self.console.open("/etc/passwd")
        with self.assertRaisesRegex(console.ConsoleError, "No serial port found"):
            console.Console(ports=lambda: []).open()
        with self.assertRaisesRegex(OSError, "does not exist"):
            serial_port.SerialPort(self.name + "2", console.BAUD)
        with self.assertRaisesRegex(OSError, "not a serial port"):
            serial_port.SerialPort("/dev/null", console.BAUD)

    def test_input_has_a_limit(self):
        with self.assertRaisesRegex(console.ConsoleError, "not connected"):
            self.console.write(b"x")
        self.console.open()
        with self.assertRaisesRegex(console.ConsoleError, "Too much"):
            self.console.write(bytes(console.INPUT_MAX + 1))


class PageTest(unittest.TestCase):
    """The routes of the viewer, without a camera: then the console is needed most."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.board = Board(f"{folder.name}/ttyBoard")
        with socket.socket() as s, socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as silent:
            s.bind(("127.0.0.1", 0))
            silent.bind(("127.0.0.1", 0))
            self.port, camera = s.getsockname()[1], silent.getsockname()[1]
        # 0.0.0.0 reaches this PC, but is not the address of the simulation: the viewer stays
        self.viewer = subprocess.Popen(
            [sys.executable, str(HERE / "viewer.py"), "--host", "0.0.0.0", "--port", str(camera),
             "--http-port", str(self.port), "--serial", str(self.board.link), "--no-browser"],
            stdout=subprocess.PIPE, text=True, env=dict(os.environ, PYTHONUNBUFFERED="1"))
        self.addCleanup(self.viewer.stdout.close)
        self.addCleanup(self.viewer.wait, 10)
        self.addCleanup(self.viewer.terminate)
        lines = [self.viewer.stdout.readline()]
        while lines[-1] and not lines[-1].startswith("Viewer: "):
            lines.append(self.viewer.stdout.readline())
        self.assertIn("No answer from 0.0.0.0", lines[0])
        self.assertTrue(lines[-1], lines)

    def ask(self, path, data=None, **headers):
        request = urllib.request.Request(f"http://127.0.0.1:{self.port}{path}", data, headers)
        try:
            with urllib.request.urlopen(request, timeout=10) as r:
                return r.status, r.read(), r.headers
        except urllib.error.HTTPError as e:
            with e:
                return e.code, e.read(), e.headers

    def test_console_without_a_camera(self):
        code, body, _ = self.ask("/api/state")
        state = json.loads(body)
        self.assertEqual((code, state["camera"], state["console"]["state"]), (200, None, "closed"))
        self.assertIn("No answer", state["hint"])

        code, body, _ = self.ask("/api/console/open", b"{}")
        self.assertEqual((code, json.loads(body)["state"]), (200, "open"))
        self.board.write(b"=> ")
        code, body, headers = self.ask("/api/console?after=0&wait=5")
        while len(body) < 3:
            body += self.ask(f"/api/console?after={len(body)}&wait=5")[1]
        self.assertEqual((code, body, headers["X-Start"]), (200, b"=> ", "0"))
        self.assertEqual(self.ask("/api/console/input", b"boot\r\x03")[0], 200)
        self.assertEqual(self.board.read(6), b"boot\r\x03")

        # Not for other web pages: this is a shell of the board
        for path, data in (("/api/console/input", b"x"), ("/api/console/close", b"")):
            self.assertEqual(self.ask(path, data, Origin="http://example.org")[0], 403)
        self.assertEqual(self.ask("/api/console", Host="example.org")[0], 403)

        self.assertEqual(self.ask("/api/console/open", b'{"port": "/etc/passwd"}')[0], 400)
        self.assertEqual(self.ask("/api/console/open", b"[]")[0], 400)
        self.assertEqual(self.ask("/api/console/input", bytes(console.INPUT_MAX + 1))[0], 400)
        self.assertEqual(json.loads(self.ask("/api/console/close", b"")[1])["state"], "closed")
        self.assertEqual(self.ask("/api/console/input", b"x")[0], 400)

        # What needs the camera says so
        for path, data in (("/api/start", b""), ("/api/config", b"{}"), ("/api/registers", None),
                           ("/api/firmware", None), ("/api/firmware/package", b"x")):
            self.assertEqual(self.ask(path, data)[0], 504, path)
        self.assertEqual(self.ask("/frame?after=0")[0], 204)

    def test_files_of_the_page(self):
        for path, (file, _) in viewer.FILES.items():
            self.assertEqual(self.ask(path)[:2], (200, file.read_bytes()), path)
        for path in ("/viewer.py", "/vendor/xterm/LICENSE", "/../viewer.py"):
            self.assertEqual(self.ask(path)[0], 404, path)


class SimulationTest(unittest.TestCase):

    def test_says_what_to_start(self):
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as silent:
            silent.bind(("127.0.0.1", 0))
            port = silent.getsockname()[1]
        p = subprocess.run([sys.executable, str(HERE / "viewer.py"), "--host", "127.0.0.1", "--port", str(port),
                            "--http-port", "0", "--no-browser"], capture_output=True, text=True, timeout=20)
        self.assertEqual(p.returncode, 1)
        self.assertIn("make sim", p.stderr)
        self.assertIn("BOARD=", p.stderr)


if __name__ == "__main__":
    unittest.main()
