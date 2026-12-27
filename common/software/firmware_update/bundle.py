"""The update package: a tar file with manifest.json, manifest.sig and the files.

The signature covers the manifest, and the manifest has the size and the SHA-256 of every
file. So one signature protects everything, and a slot can be checked again later, because
both stay in it.
"""

import hashlib
import io
import json
import os
import re
import tarfile

from .signature import PublicKey

MANIFEST, SIGNATURE = "manifest.json", "manifest.sig"
MAX_PACKAGE = 64 << 20
MAX_MANIFEST = 64 << 10
FILE_NAME = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}")


class BundleError(Exception):
    """The package must not be installed. `stage` says which check failed."""

    def __init__(self, stage: str, reason: str):
        super().__init__(reason)
        self.stage = stage


def version_number(version: str) -> tuple:
    """1.2.3 -> (1, 2, 3). What follows the numbers (1.2.3-test) does not count."""
    match = re.match(r"(\d{1,6})\.(\d{1,6})\.(\d{1,6})(?![\d.])", version)
    if not match:
        raise BundleError("manifest", f"no version number: {version!r}")
    return tuple(map(int, match.groups()))


def check_manifest(raw: bytes, signature: bytes, key: PublicKey, product) -> dict:
    """The manifest, if we signed it and it is for this product. Nothing in it is used
    before the signature is right."""
    if not key.verify(raw, signature):
        raise BundleError("signature", "the package is not signed with the key of this board")
    try:
        manifest = json.loads(raw)
        files = manifest["files"]
        version_number(manifest["version"])
        for name, meta in files.items():
            if not FILE_NAME.fullmatch(name) or name in (MANIFEST, SIGNATURE):
                raise BundleError("manifest", f"file name not allowed: {name!r}")
            int(meta["size"]), bytes.fromhex(meta["sha256"])
    except (ValueError, KeyError, TypeError, AttributeError) as exc:
        raise BundleError("manifest", f"damaged manifest: {exc!r}") from None
    if manifest.get("product") != product.name:
        raise BundleError("product", f"this package is for {manifest.get('product')!r}, "
                                     f"not for {product.name!r}")
    missing = [name for name in product.files if name not in files]
    if missing:
        raise BundleError("manifest", f"the package has no {', '.join(missing)}")
    return manifest


def check_file(name: str, meta: dict, data: bytes) -> None:
    if len(data) != meta["size"]:
        raise BundleError("checksum", f"{name}: {len(data)} bytes instead of {meta['size']}")
    if hashlib.sha256(data).hexdigest() != meta["sha256"].lower():
        raise BundleError("checksum", f"{name}: wrong checksum")


def read_package(package: bytes, key: PublicKey, product) -> tuple:
    """Check a package without writing anything. Returns (manifest, {name: content}), where
    the content includes the manifest and its signature."""
    if len(package) > MAX_PACKAGE:
        raise BundleError("archive", "the package is too large")
    content, size = {}, 0
    try:
        with tarfile.open(fileobj=io.BytesIO(package), mode="r:") as tar:
            for member in tar:
                # Nothing is checked yet: a file with holes is small here and huge in memory.
                size += member.size
                if member.issparse() or member.type == tarfile.GNUTYPE_SPARSE or size > MAX_PACKAGE:
                    raise BundleError("archive", f"{member.name}: not a plain file, or too large")
                # Only plain files in the top folder are looked at, and nothing is unpacked.
                if member.isreg() and FILE_NAME.fullmatch(member.name):
                    if member.name in content:
                        raise BundleError("archive", f"{member.name} is in the package twice")
                    content[member.name] = tar.extractfile(member).read()
    except (tarfile.TarError, EOFError, OSError, ValueError) as exc:
        raise BundleError("archive", f"not a package: {exc}") from None
    for name in (MANIFEST, SIGNATURE):
        if len(content.get(name, b"")) not in range(1, MAX_MANIFEST):
            raise BundleError("signature", f"the package has no {name}")
    manifest = check_manifest(content[MANIFEST], content[SIGNATURE], key, product)
    for name, meta in manifest["files"].items():
        check_file(name, meta, content.get(name, b""))
    # What the manifest does not list is not signed: leave it out.
    return manifest, {n: content[n] for n in (*manifest["files"], MANIFEST, SIGNATURE)}


def check_folder(folder: str, key: PublicKey, product) -> dict:
    """The same checks for an installed version. Finds files that a power cut or a worn SD
    card has damaged."""
    def read(name):
        try:
            with open(os.path.join(folder, name), "rb") as f:
                return f.read()
        except OSError as exc:
            raise BundleError("slot", f"{name}: {exc.strerror}") from None
    manifest = check_manifest(read(MANIFEST), read(SIGNATURE), key, product)
    for name, meta in manifest["files"].items():
        check_file(name, meta, read(name))
    return manifest
