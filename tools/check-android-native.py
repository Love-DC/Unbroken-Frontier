#!/usr/bin/env python3
"""Opt-in VortarisECS Android ARM64 preflight; not an APK/runtime check."""
import argparse
import configparser
from pathlib import Path
import struct
import subprocess
import sys

MANIFEST = "addons/vortarisecs/vortarisecs.gdextension"


def verify_library(path, symbol, readelf):
    with path.open("rb") as library:
        header = library.read(64)
    if len(header) != 64 or header[:7] != b"\x7fELF\x02\x01\x01":
        raise ValueError("expected a little-endian ELF64 library")
    kind, machine, version = struct.unpack_from("<HHI", header, 16)
    if (kind, machine, version) != (3, 183, 1):
        raise ValueError("expected an AArch64 shared ELF (ET_DYN)")
    result = subprocess.run(
        [readelf, "--wide", "--dyn-syms", "--program-headers", str(path)],
        check=True, capture_output=True, text=True, encoding="utf-8", timeout=30,
    )
    for row in result.stdout.splitlines():
        fields = row.split()
        if fields and fields[0] == "INTERP":
            raise ValueError("expected a library, not a program with an interpreter")
    for row in result.stdout.splitlines():
        fields = row.split()
        if (len(fields) >= 8 and fields[0].endswith(":")
                and fields[3:6] == ["FUNC", "GLOBAL", "DEFAULT"]
                and fields[6].isdecimal() and fields[6] != "0"
                and fields[7] == symbol):
            return
    raise ValueError(f"missing exported dynamic function {symbol}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", type=Path, default=Path(__file__).resolve().parents[1] / "godot")
    parser.add_argument("--readelf", default="readelf", help="GNU readelf or NDK llvm-readelf")
    args = parser.parse_args()
    root = args.project.resolve()
    config = configparser.ConfigParser(interpolation=None)
    try:
        with (root / MANIFEST).open(encoding="utf-8") as manifest:
            config.read_file(manifest)
        symbol = config["configuration"]["entry_symbol"].strip().strip('"')
        if not symbol:
            raise ValueError("entry_symbol is empty")
        mappings = config["libraries"]
    except (OSError, ValueError, KeyError, configparser.Error) as exc:
        print(f"{MANIFEST}: {exc}", file=sys.stderr)
        return 1

    failed = False
    for mode in ("debug", "release"):
        tag = f"android.{mode}.arm64"
        try:
            value = mappings.get(tag, "").strip().strip('"')
            if not value:
                raise ValueError("mapping missing from [libraries]")
            if not value.startswith("res://"):
                raise ValueError("expected a res:// library path")
            path = (root / value[6:]).resolve()
            if not path.is_relative_to(root) or not path.name.startswith("lib") or path.suffix != ".so":
                raise ValueError("expected an in-project lib*.so")
            verify_library(path, symbol, args.readelf)
            print(f"{tag}: AArch64 shared ELF and {symbol} verified")
        except (OSError, ValueError, subprocess.SubprocessError) as exc:
            print(f"{tag}: {exc}", file=sys.stderr)
            failed = True
    return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())
