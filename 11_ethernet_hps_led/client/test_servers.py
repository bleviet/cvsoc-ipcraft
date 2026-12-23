#!/usr/bin/env python3
"""Runs the two LED servers on this PC and talks to them with the clients.

The servers use a file instead of the FPGA (--mock-mem). Start this with
`make test`, which builds them first.
"""

import signal
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

import send_led_pattern as raw
import send_led_pattern_pb as pb
from led_command_pb2 import CommandType, StatusCode

SERVERS = Path(__file__).parent.parent / "build/host"


def free_port():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def ask(port, packet):
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.settimeout(2)
        sock.sendto(packet, ("127.0.0.1", port))
        return sock.recv(128)


class ServerTest:
    program = None

    def setUp(self):
        self.registers = tempfile.NamedTemporaryFile()
        self.addCleanup(self.registers.close)
        self.port = free_port()
        self.server = subprocess.Popen(
            [SERVERS / self.program, "--port", str(self.port), "--mock-mem", self.registers.name],
            stdout=subprocess.PIPE, text=True)
        self.addCleanup(self.server.stdout.close)
        self.addCleanup(self.server.wait)
        self.addCleanup(self.server.kill)
        self.assertIn(str(self.port), self.server.stdout.readline())

    def data_register(self):
        return int.from_bytes(Path(self.registers.name).read_bytes()[:4], "little")

    def test_stops_and_turns_the_leds_off(self):
        self.set_leds(0x81)
        self.assertEqual(self.data_register(), 0x81)
        self.server.send_signal(signal.SIGTERM)
        self.assertEqual(self.server.wait(timeout=2), 0)
        self.assertEqual(self.data_register(), 0)


class RawServer(ServerTest, unittest.TestCase):
    program = "led_server"

    def set_leds(self, pattern):
        return raw.parse_response(ask(self.port, raw.build_request(raw.CMD_SET_PATTERN, pattern)))

    def test_sets_and_reads_the_leds(self):
        self.assertEqual(self.set_leds(0xA5), (raw.STATUS_OK, 0xA5))
        self.assertEqual(self.data_register(), 0xA5)
        reply = ask(self.port, raw.build_request(raw.CMD_GET_PATTERN))
        self.assertEqual(raw.parse_response(reply), (raw.STATUS_OK, 0xA5))

    def test_rejects_bad_requests(self):
        self.set_leds(0x3C)
        self.assertEqual(raw.parse_response(ask(self.port, b"\x07\xFF")),
                         (raw.STATUS_ERR_UNKNOWN_CMD, 0x3C))
        for packet in (b"", b"\x01", b"\x01\x02\x03", bytes(500)):
            self.assertEqual(raw.parse_response(ask(self.port, packet)),
                             (raw.STATUS_ERR_INVALID_LEN, 0x3C))


class ProtobufServer(ServerTest, unittest.TestCase):
    program = "led_server_pb"

    def set_leds(self, pattern):
        return self.ask(pb.build_request(CommandType.SET_PATTERN, pattern))

    def ask(self, packet):
        response = pb.parse_response(ask(self.port, packet))
        return response.status, response.pattern

    def test_sets_and_reads_the_leds(self):
        self.assertEqual(self.set_leds(0xA5), (StatusCode.OK, 0xA5))
        self.assertEqual(self.data_register(), 0xA5)
        self.assertEqual(self.ask(pb.build_request(CommandType.GET_PATTERN)),
                         (StatusCode.OK, 0xA5))

    def test_rejects_bad_requests(self):
        self.set_leds(0x3C)
        self.assertEqual(self.ask(b"\xFF\xFF"), (StatusCode.ERR_DECODE_FAIL, 0x3C))
        self.assertEqual(self.ask(b"\x08\x07"), (StatusCode.ERR_UNKNOWN_CMD, 0x3C))


if __name__ == "__main__":
    unittest.main(verbosity=2)
