"""Emit local MIRA preview metadata for an explicitly selected UF Windows ZIP.

No publishing, signing, extraction, or authorization is performed. Supply the
full source revision and expected package SHA-256 from trusted build evidence.
"""
from __future__ import annotations

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import stat
import sys
from zipfile import BadZipFile, ZipFile

APP = "unbroken-frontier"
MAX_BYTES = 8 * 1024**3


def release(path: Path, revision: str, sequence: int, expected: str) -> dict:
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
    with path.open("rb") as stream:
        digest, size = sha256(), 0
        while block := stream.read(1024 * 1024):
            size += len(block)
            if size > MAX_BYTES:
                raise ValueError("ZIP exceeds the MIRA size limit")
            digest.update(block)
        if size != attrs.st_size or digest.hexdigest() != expected.lower():
            raise ValueError("ZIP differs from the trusted build record")
        with ZipFile(stream) as archive:
            names = archive.namelist()
            for member in ("UnbrokenFrontier.exe", "UnbrokenFrontier.pck"):
                if names.count(member) != 1 or archive.getinfo(member).file_size <= 0:
                    raise ValueError(f"missing, empty or duplicate ZIP member: {member}")
    return {
        "schema": 1, "app_id": APP, "channel": "preview", "sequence": sequence,
        "version": revision,
        "artifacts": [{
            "target": f"artifacts/{APP}/preview/{sequence}/{name}",
            "platform": "windows", "arch": "x86_64", "kind": "zip",
            "size": size, "sha256": digest.hexdigest(),
        }],
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("zip", type=Path)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--sequence", type=int, required=True)
    parser.add_argument("--sha256", required=True)
    args = parser.parse_args()
    try:
        print(json.dumps(release(args.zip, args.revision, args.sequence, args.sha256), indent=2))
    except (OSError, BadZipFile, ValueError) as exc:
        print(f"Unable to generate preview metadata: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
