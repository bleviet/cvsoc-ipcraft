#!/usr/bin/env python3
"""Make a signed update package, on the PC. Needs the openssl command.

    pack.py key build/keys/update.pem                 a new key pair
    pack.py public build/keys/update.pem board.json   the public half, for the board
    pack.py package --key build/keys/update.pem --product led-demo --version 2.0.0 \\
        --file build/de10_nano.rbf --file build/led_server --output v2.tar
"""

import argparse
import hashlib
import io
import json
import os
import pathlib
import re
import subprocess
import sys
import tarfile
import time

if __package__:
    from .bundle import MANIFEST, SIGNATURE, version_number
else:
    sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
    from firmware_update.bundle import MANIFEST, SIGNATURE, version_number


def openssl(*args, data: bytes = None) -> bytes:
    return subprocess.run(["openssl", *map(str, args)], input=data, check=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout


def make_key(path) -> None:
    """Never replaces a key: boards that have its public half would refuse all updates."""
    path = pathlib.Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    pem = openssl("genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:3072")
    with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as f:
        f.write(pem)


def public_key(path) -> str:
    """The public half as signature.PublicKey reads it."""
    text = openssl("rsa", "-in", path, "-noout", "-text", "-modulus").decode()
    return json.dumps({"n": re.search(r"Modulus=(\w+)", text)[1].lower(),
                       "e": int(re.search(r"publicExponent: (\d+)", text)[1])}) + "\n"


def make_package(key, product: str, version: str, files: dict, description: str = "",
                 after_signing=None) -> bytes:
    """`files`: name -> content. `after_signing(files)` may damage them, for tests."""
    version_number(version)
    manifest = (json.dumps({
        "schema_version": 2, "product": product, "version": version,
        "description": description, "created_at": int(time.time()),
        "files": {name: {"size": len(data), "sha256": hashlib.sha256(data).hexdigest()}
                  for name, data in files.items()},
    }, indent=2) + "\n").encode()
    signature = openssl("dgst", "-sha256", "-sign", key, data=manifest)
    files = dict(files)
    if after_signing:
        after_signing(files)
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode="w", format=tarfile.USTAR_FORMAT) as tar:
        for name, data in {MANIFEST: manifest, SIGNATURE: signature, **files}.items():
            info = tarfile.TarInfo(name)
            info.size, info.mode, info.mtime = len(data), 0o644, int(time.time())
            tar.addfile(info, io.BytesIO(data))
    return out.getvalue()


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("key").add_argument("private")
    s = sub.add_parser("public")
    s.add_argument("private")
    s.add_argument("output")
    s = sub.add_parser("package")
    s.add_argument("--key", required=True)
    s.add_argument("--product", required=True)
    s.add_argument("--version", required=True)
    s.add_argument("--description", default="")
    s.add_argument("--file", action="append", required=True, metavar="PATH")
    s.add_argument("--output", required=True)
    args = p.parse_args()
    try:
        if args.cmd == "key":
            make_key(args.private)
            print(f"New key: {args.private}. Keep it secret, and keep a copy: boards that "
                  "know it accept only updates that it signed.")
        elif args.cmd == "public":
            pathlib.Path(args.output).write_text(public_key(args.private))
        else:
            files = {pathlib.Path(f).name: pathlib.Path(f).read_bytes() for f in args.file}
            package = make_package(args.key, args.product, args.version, files, args.description)
            out = pathlib.Path(args.output)
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_bytes(package)
            print(f"{out}: {args.product} {args.version}, {len(package) / 1e6:.1f} MB "
                  f"({', '.join(files)})")
    except subprocess.CalledProcessError as exc:
        sys.exit(f"openssl: {exc.stderr.decode().strip()}")
    except (OSError, ValueError) as exc:
        sys.exit(str(exc))
    return 0


if __name__ == "__main__":
    sys.exit(main())
