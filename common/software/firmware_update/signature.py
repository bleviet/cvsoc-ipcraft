"""Check an RSA signature (PKCS #1 v1.5 with SHA-256, RFC 8017).

Only the check, which needs no secret and so no protection against measuring its time. The
expected block is built and compared as a whole. Taking the received block apart instead is
what made many implementations accept forged signatures.
"""

import hashlib
import json

# DigestInfo of SHA-256: the hash follows it (RFC 8017, 9.2, note 1)
SHA256_INFO = bytes.fromhex("3031300d060960864801650304020105000420")
MIN_BITS = 2048


class PublicKey:
    """The file is JSON, {"n": "<hexadecimal>", "e": 65537}: pack.py writes it."""

    def __init__(self, n: int, e: int):
        if n.bit_length() < MIN_BITS or e < 65537 or not e & 1:
            raise ValueError("the public key is too weak or damaged")
        self.n, self.e = n, e

    @classmethod
    def load(cls, path) -> "PublicKey":
        with open(path, encoding="ascii") as f:
            key = json.load(f)
        return cls(int(key["n"], 16), int(key["e"]))

    def verify(self, data: bytes, signature: bytes) -> bool:
        size = (self.n.bit_length() + 7) // 8
        value = int.from_bytes(signature, "big")
        if len(signature) != size or value >= self.n:
            return False
        tail = b"\x00" + SHA256_INFO + hashlib.sha256(data).digest()
        want = b"\x00\x01" + b"\xff" * (size - 2 - len(tail)) + tail
        return pow(value, self.e, self.n).to_bytes(size, "big") == want
