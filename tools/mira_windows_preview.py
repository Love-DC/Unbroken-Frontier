"""Emit local MIRA preview metadata for an explicitly selected UF Windows ZIP.

No publishing, signing, extraction, or authorization is performed. Supply the
full source revision and expected package SHA-256 from trusted build evidence.
"""
from __future__ import annotations

import argparse
from hashlib import file_digest, sha256
import json
from pathlib import Path
import re
import shutil
import stat
import struct
import sys
from zipfile import BadZipFile, ZipFile

APP = "unbroken-frontier"
ENTRY = "UnbrokenFrontier.exe"
MAX_BYTES = 8 * 1024**3


def build_info(path: Path, revision: str, sequence: int, expected: str):
    if not re.fullmatch(r"[a-f0-9]{40}", revision):
        raise ValueError("require an exact lowercase Git commit SHA")
    if type(sequence) is not int or not 1 <= sequence < 2**53:
        raise ValueError("sequence must be a positive MIRA release sequence")
    if not re.fullmatch(r"[a-fA-F0-9]{64}", expected):
        raise ValueError("require a SHA-256 from the build record")
    name = f"UnbrokenFrontier-windows-x64-{revision[:12]}.zip"
    attrs = path.lstat()
    if path.name != name or not stat.S_ISREG(attrs.st_mode) or not 0 < attrs.st_size <= MAX_BYTES:
        raise ValueError("expected the corresponding Windows build ZIP")
    return name, attrs.st_size


def release(path: Path, revision: str, sequence: int, expected: str, *, inventory: bool = False) -> dict:
    name, expected_size = build_info(path, revision, sequence, expected)
    with path.open("rb") as stream:
        digest, size = sha256(), 0
        while block := stream.read(1024 * 1024):
            size += len(block)
            if size > MAX_BYTES:
                raise ValueError("ZIP exceeds the MIRA size limit")
            digest.update(block)
        if size != expected_size or digest.hexdigest() != expected.lower():
            raise ValueError("ZIP differs from the trusted build record")
        with ZipFile(stream) as archive:
            names = archive.namelist()
            for member in ("UnbrokenFrontier.exe", "UnbrokenFrontier.pck"):
                if names.count(member) != 1 or archive.getinfo(member).file_size <= 0:
                    raise ValueError(f"missing, empty or duplicate ZIP member: {member}")
            if inventory:
                _verify_identity(archive, revision)
                members = _member_inventory(archive)
                return {
                    "kind": "uf-windows-inventory-only", "approved": False,
                    "app_id": APP, "channel": "preview", "platform": "windows", "arch": "x86_64",
                    "source_revision": revision, "sequence": sequence, "sha256": digest.hexdigest(),
                    "entrypoint": ENTRY, "entrypoint_sha256": members.pop(ENTRY),
                    "sidecars": members,
                }
    return {
        "schema": 1, "app_id": APP, "channel": "preview", "sequence": sequence,
        "version": revision,
        "artifacts": [{
            "target": f"artifacts/{APP}/preview/{sequence}/{name}",
            "platform": "windows", "arch": "x86_64", "kind": "zip",
            "size": size, "sha256": digest.hexdigest(),
        }],
    }


def verify_identity(archive, source):
    """Inspect the native UF delivery layout, without extracting or executing anything."""
    with ZipFile(archive) as package:
        _verify_identity(package, source)


def _verify_identity(package, source):
    pck_name = "UnbrokenFrontier.pck"
    note_name = "PLAYTEST.txt"
    for name in (ENTRY, pck_name, note_name):
        occurrences = [entry for entry in package.infolist()
                       if entry.filename.casefold() == name.casefold()]
        if len(occurrences) != 1:
            raise ValueError(f"Missing or ambiguous UF package member: {name}")
        entry = occurrences[0]
        if (entry.orig_filename != name or entry.file_size <= 0 or entry.is_dir()
                or (entry.create_system == 3
                    and stat.S_IFMT(entry.external_attr >> 16) not in (0, stat.S_IFREG))):
            raise ValueError(f"Invalid UF package member: {name}")
    if package.getinfo(note_name).file_size > 4096:
        raise ValueError("Unexpectedly large UF playtest note")
    with package.open(note_name) as note:
        fields = note.read(4097).decode("utf-8-sig").splitlines()
    if (not fields or fields[0] != "Unbroken Frontier - Windows x64 internal playtest"
            or [line for line in fields if line.startswith("Source: ")] != [f"Source: {source}"]):
        raise ValueError("UF playtest note does not match the expected source commit")
    with package.open(ENTRY) as exe:
        header = exe.read(64)
        if len(header) != 64 or header[:2] != b"MZ":
            raise ValueError("Missing Windows executable header")
        pe_offset = struct.unpack_from("<I", header, 60)[0]
        if not 64 <= pe_offset <= 1024 * 1024:
            raise ValueError("Invalid Windows PE header offset")
        exe.seek(pe_offset)
        if exe.read(6) != b"PE\x00\x00\x64\x86":
            raise ValueError("UF Windows executable must be x86_64")


def _member_inventory(package):
    """Hash ordinary delivery files in-place, not an install policy."""
    result, names = {}, set()
    expanded = 0
    entries = package.infolist()
    if not 1 <= len(entries) <= 8192:
        raise ValueError("unexpected Windows ZIP entry count")
    for entry in entries:
        directory = entry.is_dir()
        name = entry.filename.removesuffix("/") if directory else entry.filename
        if (entry.orig_filename != entry.filename or "\\" in name or ":" in name
                or any(part in ("", ".", "..") for part in name.split("/"))
                or name.casefold() in names):
            raise ValueError("unsafe or case-ambiguous Windows ZIP entry")
        names.add(name.casefold())
        unix_type = stat.S_IFMT(entry.external_attr >> 16)
        if (unix_type not in (0, stat.S_IFDIR if directory else stat.S_IFREG)
                or entry.external_attr & 0x408  # DOS volume labels or reparse points
                or (not directory and entry.external_attr & 0x10)
                or entry.flag_bits & 0x1):
            raise ValueError("Windows ZIP inventory requires ordinary unencrypted files and directories")
        if directory:
            continue
        expanded += entry.file_size
        if expanded > MAX_BYTES:
            raise ValueError("expanded Windows ZIP exceeds inventory size limit")
        with package.open(entry) as stream:
            result[name] = file_digest(stream, "sha256").hexdigest()
    return result


def write_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, sort_keys=True, indent=2) + "\n", encoding="utf-8")


def stage(path: Path, destination: Path, revision: str, sequence: int, expected: str):
    """Copy into a new private staging tree, then validate the actual staged bytes."""
    name, expected_size = build_info(path, revision, sequence, expected)
    destination.mkdir(mode=0o700)  # Windows still relies on the parent directory ACL.
    try:
        copied = destination / name
        with path.open("rb") as upstream, copied.open("xb") as output:
            remaining = expected_size
            while remaining:
                chunk = upstream.read(min(remaining, 1024 * 1024))
                if not chunk:
                    raise ValueError("UF ZIP shrank while copying")
                output.write(chunk)
                remaining -= len(chunk)
            if upstream.read(1):
                raise ValueError("UF ZIP grew while copying")
        manifest = release(copied, revision, sequence, expected)
        verify_identity(copied, revision)
        target = destination / manifest["artifacts"][0]["target"]
        target.parent.mkdir(parents=True)
        copied.rename(target)
        manifest_path = f"releases/{APP}/preview.json"
        write_json(destination / manifest_path, manifest)
        write_json(destination / "catalog.json", {"schema": 1, "apps": [{
            "app_id": APP, "channel": "preview", "manifest": manifest_path,
        }]})
    except BaseException:
        shutil.rmtree(destination)
        raise


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("zip", type=Path)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--sequence", type=int, required=True)
    parser.add_argument("--sha256", required=True)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--stage", type=Path, help="Stage in a new directory in private storage")
    mode.add_argument("--inventory", action="store_true",
                      help="Read private candidate file hashes only; never an approval")
    args = parser.parse_args()
    try:
        if args.stage is None:
            print(json.dumps(release(args.zip, args.revision, args.sequence, args.sha256,
                                     inventory=args.inventory), indent=2))
        else:
            stage(args.zip, args.stage, args.revision, args.sequence, args.sha256)
            print("Private unsigned preflight staged; no install, launch, signing or publication.")
    except (OSError, RuntimeError, BadZipFile, ValueError) as exc:
        print(f"Unable to generate preview metadata: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
