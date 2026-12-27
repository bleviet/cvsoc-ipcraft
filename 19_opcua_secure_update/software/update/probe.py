"""Ask an OPC UA server which connections it offers, as every client may without a login.

That needs three messages and no encryption (OPC UA part 6): Hello, OpenSecureChannel and
GetEndpoints. So the update service can check a new version without any library.
"""

import socket
import struct
import time

SINCE_1601 = 11_644_473_600               # OPC UA counts from there, in steps of 100 ns
NONE = b"http://opcfoundation.org/UA/SecurityPolicy#None"
SIGN_AND_ENCRYPT = 3


class ProbeError(Exception):
    pass


def text(data) -> bytes:
    return struct.pack("<i", -1) if data is None else struct.pack("<i", len(data)) + data


def node(number: int) -> bytes:
    return struct.pack("<BBH", 1, 0, number)


def request(number: int, body: bytes) -> bytes:
    """An encoded request: no session, handle 1, 5 seconds"""
    header = b"\0\0" + struct.pack("<qII", int((time.time() + SINCE_1601) * 1e7), 1, 0) + text(None) + struct.pack("<I", 5000) + b"\0\0\0"
    return node(number) + header + body


class Reader:
    def __init__(self, data: bytes):
        self.data, self.at = data, 0

    def take(self, form: str) -> int:
        value, = struct.unpack_from("<" + form, self.data, self.at)
        self.at += struct.calcsize("<" + form)
        return value

    def text(self) -> bytes:
        size = max(self.take("i"), 0)
        if size > len(self.data) - self.at:
            raise ProbeError("damaged answer")
        self.at += size
        return self.data[self.at - size:self.at]

    def list(self, read) -> list:
        size = max(self.take("i"), 0)
        if size > 1000:
            raise ProbeError("damaged answer")
        return [read() for _ in range(size)]

    def localized(self) -> None:
        mask = self.take("B")
        for bit in (1, 2):
            if mask & bit:
                self.text()

    def response(self, number: int) -> None:
        """Step over the header of an answer without diagnostics."""
        kind, _, got = self.take("B"), self.take("B"), self.take("H")
        self.take("q"), self.take("I")
        status = self.take("I")
        if kind != 1 or got != number or status:
            raise ProbeError(f"answer {got} with status 0x{status:08X}")
        if self.take("B"):
            raise ProbeError("unexpected diagnostics")
        self.list(self.text)
        self.at += 3                       # an empty extension object

    def endpoint(self) -> tuple:
        self.text()                        # address, then the description of the server
        self.text(), self.text(), self.localized(), self.take("I"), self.text(), self.text()
        self.list(self.text)
        self.text()                        # certificate
        mode, policy = self.take("I"), self.text()

        def login():
            self.text(), self.take("I"), self.text(), self.text(), self.text()
        self.list(login)
        self.text(), self.take("B")
        return mode, policy.decode(errors="replace").rpartition("#")[2]


def endpoints(host: str, port: int, timeout: float = 3) -> list:
    """[(security mode, name of the policy)]"""
    url = f"opc.tcp://{host}:{port}".encode()
    with socket.create_connection((host, port), timeout=timeout) as s, s.makefile("rb") as f:
        def exchange(kind: bytes, body: bytes) -> bytes:
            s.sendall(kind + b"F" + struct.pack("<I", 8 + len(body)) + body)
            head = f.read(8)
            size = struct.unpack("<I", head[4:])[0] if len(head) == 8 else 0
            answer = f.read(size - 8) if 8 < size <= 1 << 20 else b""
            if len(head) < 8 or len(answer) != size - 8 or head[3:4] != b"F":
                raise ProbeError("no complete answer")
            if head[:3] == b"ERR":
                raise ProbeError(f"error 0x{struct.unpack_from('<I', answer)[0]:08X}")
            return answer

        try:
            exchange(b"HEL", struct.pack("<5I", 0, 65536, 65536, 1 << 20, 0) + text(url))
            answer = exchange(b"OPN", struct.pack("<I", 0) + text(NONE) + text(None) + text(None) +
                              struct.pack("<II", 1, 1) +
                              request(446, struct.pack("<III", 0, 0, 1) + text(None) + struct.pack("<I", 60000)))
            r = Reader(answer)
            r.take("I"), r.text(), r.text(), r.text(), r.take("Q")
            r.response(449)
            r.take("I")
            channel, token = r.take("I"), r.take("I")
            answer = exchange(b"MSG", struct.pack("<4I", channel, token, 2, 2) +
                              request(428, text(url) + text(None) + text(None)))
            r = Reader(answer)
            r.take("Q"), r.take("Q")
            r.response(431)
            return r.list(r.endpoint)
        except (struct.error, IndexError):
            raise ProbeError("damaged answer") from None
