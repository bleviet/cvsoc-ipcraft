#!/usr/bin/env python3
"""pki.py - who is trusted. On the PC of the one who sets up the boards:

    pki.py init                  a certificate authority (CA), a client and the users
    pki.py client <name>         one more client, for example another PC
    pki.py revoke <name>         this client does not count any more
    pki.py device <folder>       what a board needs to know: no secrets of the CA or the clients

Everything is in .keys/opcua/, which Git ignores. ca.key.pem is the most valuable file: who has it
can make clients that every board trusts.
"""

import argparse
import datetime
import hashlib
import json
import os
import pathlib
import secrets
import sys

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import ExtendedKeyUsageOID, NameOID

HOME = pathlib.Path(__file__).resolve().parents[2] / ".keys" / "opcua"
CLIENT_URI = "urn:cvsoc:opcua-client:"
ROLES = ("observer", "operator", "engineer")     # users.c says what they may do
ROUNDS = 100_000                                 # of PBKDF2: makes guessing passwords slow
CA_DAYS, CLIENT_DAYS = 3650, 730


def write_secret(path: pathlib.Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as f:
        f.write(data)


def new_key(path: pathlib.Path) -> rsa.RSAPrivateKey:
    key = rsa.generate_private_key(public_exponent=65537, key_size=3072)
    write_secret(path, key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                         serialization.NoEncryption()))
    return key


def certificate(name: str, key, issuer: x509.Name, issuer_key, days: int, extensions) -> x509.Certificate:
    now = datetime.datetime.now(datetime.timezone.utc)
    builder = (x509.CertificateBuilder()
               .subject_name(x509.Name([x509.NameAttribute(NameOID.ORGANIZATION_NAME, "cvsoc"),
                                        x509.NameAttribute(NameOID.COMMON_NAME, name)]))
               .issuer_name(issuer).public_key(key.public_key())
               .serial_number(x509.random_serial_number())
               # An hour ago: the clocks of two devices never agree completely.
               .not_valid_before(now - datetime.timedelta(hours=1))
               .not_valid_after(now + datetime.timedelta(days=days))
               .add_extension(x509.SubjectKeyIdentifier.from_public_key(key.public_key()), critical=False))
    for extension, critical in extensions:
        builder = builder.add_extension(extension, critical=critical)
    return builder.sign(issuer_key, hashes.SHA256())


def key_usage(ca: bool) -> x509.KeyUsage:
    return x509.KeyUsage(digital_signature=not ca, content_commitment=not ca, key_encipherment=not ca,
                         data_encipherment=not ca, key_agreement=False, key_cert_sign=ca, crl_sign=ca,
                         encipher_only=False, decipher_only=False)


class Pki:
    def __init__(self, home=HOME, name="cvsoc OPC UA CA"):
        self.home, self.name = pathlib.Path(home), name

    # ── Certificates ─────────────────────────────────────────────────────────
    def init(self) -> bool:
        """Returns False if there is one already: it is never replaced."""
        if (self.home / "ca.crt.pem").exists():
            return False
        key = new_key(self.home / "ca.key.pem")
        subject = x509.Name([x509.NameAttribute(NameOID.ORGANIZATION_NAME, "cvsoc"),
                             x509.NameAttribute(NameOID.COMMON_NAME, self.name)])
        ca = certificate(self.name, key, subject, key, CA_DAYS,
                         [(x509.BasicConstraints(ca=True, path_length=0), True), (key_usage(ca=True), True)])
        (self.home / "ca.crt.pem").write_bytes(ca.public_bytes(serialization.Encoding.PEM))
        self._write_revoked([])
        self.client("workstation")
        write_secret(self.home / "passwords.json", json.dumps(
            {role: secrets.token_urlsafe(12) for role in ROLES}, indent=2).encode() + b"\n")
        return True

    def _ca(self) -> tuple:
        key = serialization.load_pem_private_key((self.home / "ca.key.pem").read_bytes(), None)
        return key, x509.load_pem_x509_certificate((self.home / "ca.crt.pem").read_bytes())

    def client_files(self, name: str) -> tuple:
        folder = self.home / "clients"
        return folder / f"{name}.crt.der", folder / f"{name}.key.pem"

    def client(self, name: str) -> bool:
        """Returns False if there is one already. One that is revoked gets a new certificate."""
        ca_key, ca = self._ca()
        crt, key_file = self.client_files(name)
        if crt.exists():
            if self._serial(name) not in self._revoked():
                return False
            crt.unlink()
            key_file.unlink()
        key = new_key(key_file)
        issued = certificate(name, key, ca.subject, ca_key, CLIENT_DAYS, [
            (x509.BasicConstraints(ca=False, path_length=None), True), (key_usage(ca=False), True),
            (x509.ExtendedKeyUsage([ExtendedKeyUsageOID.CLIENT_AUTH]), False),
            # OPC UA compares this name with the one that the client gives.
            (x509.SubjectAlternativeName([x509.UniformResourceIdentifier(CLIENT_URI + name)]), False)])
        crt.write_bytes(issued.public_bytes(serialization.Encoding.DER))
        return True

    def clients(self) -> list:
        return sorted(p.name.removesuffix(".crt.der") for p in (self.home / "clients").glob("*.crt.der"))

    # ── Revoked certificates ─────────────────────────────────────────────────
    def _write_revoked(self, serials) -> None:
        ca_key, ca = self._ca()
        now = datetime.datetime.now(datetime.timezone.utc)
        builder = (x509.CertificateRevocationListBuilder().issuer_name(ca.subject)
                   .last_update(now - datetime.timedelta(hours=1))
                   .next_update(now + datetime.timedelta(days=CA_DAYS)))
        for serial in serials:
            builder = builder.add_revoked_certificate(
                x509.RevokedCertificateBuilder().serial_number(serial).revocation_date(now).build())
        crl = builder.sign(ca_key, hashes.SHA256())
        (self.home / "ca.crl.pem").write_bytes(crl.public_bytes(serialization.Encoding.PEM))

    def _serial(self, name: str) -> int:
        return x509.load_der_x509_certificate(self.client_files(name)[0].read_bytes()).serial_number

    def _revoked(self) -> set:
        return {entry.serial_number for entry in x509.load_pem_x509_crl((self.home / "ca.crl.pem").read_bytes())}

    def revoke(self, name: str) -> None:
        self._write_revoked(self._revoked() | {self._serial(name)})

    # ── Users ────────────────────────────────────────────────────────────────
    def passwords(self) -> dict:
        return json.loads((self.home / "passwords.json").read_text())

    def users(self) -> str:
        """The file for the board (users.h). In this tutorial each role has one user."""
        lines = []
        for role, password in self.passwords().items():
            salt = secrets.token_bytes(16)
            check = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, ROUNDS)
            lines.append(f"{role}:{role}:{ROUNDS}:{salt.hex()}:{check.hex()}\n")
        return "".join(lines)

    def device(self, folder) -> None:
        folder = pathlib.Path(folder)
        for name in ("trusted", "revoked", "issuers"):
            (folder / name).mkdir(parents=True, exist_ok=True)
        (folder / "trusted" / "ca.crt.pem").write_bytes((self.home / "ca.crt.pem").read_bytes())
        # Replaced as a whole: a server may be reading it.
        new = folder / "ca.crl.new"
        new.write_bytes((self.home / "ca.crl.pem").read_bytes())
        new.replace(folder / "revoked" / "ca.crl.pem")
        (folder / "users").write_text(self.users())

    def server_certificate(self, board: str) -> pathlib.Path:
        return self.home / "servers" / f"{board.replace(':', '_').replace('%', '_')}.crt.der"


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--home", default=str(HOME))
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("init")
    sub.add_parser("client").add_argument("name")
    sub.add_parser("revoke").add_argument("name")
    sub.add_parser("device").add_argument("folder")
    sub.add_parser("server-file", help="where the certificate of a board goes").add_argument("board")
    args = p.parse_args()
    pki = Pki(args.home)
    try:
        if args.cmd == "init":
            new = pki.init()
            print(f"{'New' if new else 'There is already a'} CA in {pki.home}")
        elif args.cmd == "client":
            new = pki.client(args.name)
            print(f"{'New' if new else 'There is already a'} client {args.name}: {pki.client_files(args.name)[0]}")
        elif args.cmd == "revoke":
            if args.name not in pki.clients():     # a typing error must not look like success
                sys.exit(f"There is no client {args.name}, only: {', '.join(pki.clients())}")
            pki.revoke(args.name)
            print(f"{args.name} is revoked, as soon as the boards have the new list.")
        elif args.cmd == "device":
            pki.device(args.folder)
        else:
            path = pki.server_certificate(args.board)
            path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
            print(path)
    except FileExistsError as exc:
        sys.exit(f"{exc.filename} exists already")
    except FileNotFoundError as exc:
        sys.exit(f"{exc.filename} is missing. Did you run `make pki`?")
    return 0


if __name__ == "__main__":
    sys.exit(main())
