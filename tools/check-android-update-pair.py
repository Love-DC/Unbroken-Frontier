#!/usr/bin/env python3
"""Offline Android A/B fixture check; not an updater or an installation test."""

import argparse
import hashlib
import hmac
from pathlib import Path
import re
import subprocess
import sys


SHA256 = re.compile(r"[0-9a-fA-F]{64}\Z")
PACKAGE = re.compile(r"package: name='([A-Za-z0-9_.]+)' versionCode='([0-9]{1,10})'(?: |$)")
CERTIFICATE = re.compile(r"Signer #[0-9]+ certificate SHA-256 digest: ([0-9a-fA-F]{64})")
MAX_VERSION_CODE = 2_100_000_000


def sha256_pin(value):
    if not SHA256.fullmatch(value):
        raise argparse.ArgumentTypeError("expected 64 hexadecimal SHA-256 digits")
    return value.lower()


def version_code(value):
    if not value.isascii() or not value.isdecimal() or len(value) > 10:
        raise ValueError("invalid Android versionCode")
    number = int(value)
    if not 0 < number <= MAX_VERSION_CODE:
        raise ValueError("unsupported Android versionCode")
    return number


def tool_output(executable, *args):
    try:
        return subprocess.run(
            [str(executable), *args], check=True, capture_output=True, text=True,
            timeout=60,
        ).stdout
    except (OSError, subprocess.SubprocessError) as exc:
        raise ValueError(f"{executable.name} did not verify or inspect the APK") from exc


def check_certificate(path, apksigner, expected):
    output = tool_output(apksigner, "verify", "--verbose", "--print-certs", str(path))
    lines = output.splitlines()
    if not any(line in lines for line in (
        "Verified using v2 scheme (APK Signature Scheme v2): true",
        "Verified using v3 scheme (APK Signature Scheme v3): true",
    )):
        raise ValueError(f"{path.name}: valid v2 or v3 APK signature required")
    certs = [match[1].lower() for line in lines
             if (match := CERTIFICATE.fullmatch(line))]
    if "Number of signers: 1" not in lines or len(certs) != 1:
        raise ValueError(f"{path.name}: fixture requires a single signer (no rotation)")
    if not hmac.compare_digest(certs[0], expected):
        raise ValueError(f"{path.name}: signing certificate does not match the trusted pin")


def checked_version(path, aapt, expected_package):
    lines = tool_output(aapt, "dump", "badging", str(path)).splitlines()
    matches = [match for line in lines if (match := PACKAGE.match(line))]
    if len(matches) != 1 or matches[0][1] != expected_package:
        raise ValueError(f"{path.name}: application ID does not match the expected package")
    if "native-code: 'arm64-v8a'" not in lines:
        raise ValueError(f"{path.name}: fixture requires an ARM64-only APK")
    manifest = tool_output(aapt, "dump", "xmltree", str(path), "AndroidManifest.xml")
    if "android:versionCodeMajor" in manifest:
        raise ValueError(f"{path.name}: versionCodeMajor is not supported by this fixture")
    return version_code(matches[0][2])


def check_candidate_bytes(path, expected_size, expected_hash):
    if expected_size <= 0 or path.stat().st_size != expected_size:
        raise ValueError("candidate byte count does not match")
    digest = hashlib.sha256()
    with path.open("rb") as artifact:
        for chunk in iter(lambda: artifact.read(1024 * 1024), b""):
            digest.update(chunk)
    if not hmac.compare_digest(digest.hexdigest(), expected_hash):
        raise ValueError("candidate SHA-256 does not match")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("current_apk", type=Path)
    parser.add_argument("candidate_apk", type=Path)
    parser.add_argument("--build-tools", required=True, type=Path,
                        help="directory containing official Google aapt and apksigner")
    parser.add_argument("--package", required=True)
    parser.add_argument("--signer-sha256", required=True, type=sha256_pin,
                        help="independently trusted test signing certificate fingerprint")
    parser.add_argument("--candidate-sha256", required=True, type=sha256_pin)
    parser.add_argument("--candidate-size", required=True, type=int)
    parser.add_argument("--candidate-version-code", required=True, type=version_code)
    args = parser.parse_args()

    try:
        current = args.current_apk.resolve(strict=True)
        candidate = args.candidate_apk.resolve(strict=True)
        build_tools = args.build_tools.resolve(strict=True)
        if not current.is_file() or not candidate.is_file():
            raise ValueError("expected two APK files")
        check_candidate_bytes(candidate, args.candidate_size, args.candidate_sha256)
        for apk in (current, candidate):
            check_certificate(apk, build_tools / "apksigner", args.signer_sha256)
        current_version = checked_version(current, build_tools / "aapt", args.package)
        candidate_version = checked_version(candidate, build_tools / "aapt", args.package)
        if candidate_version != args.candidate_version_code:
            raise ValueError("candidate versionCode does not match the trusted expectation")
        if candidate_version <= current_version:
            raise ValueError("candidate versionCode must be greater than the current versionCode")
    except (OSError, ValueError) as exc:
        print(f"Android A/B fixture rejected: {exc}", file=sys.stderr)
        return 1

    print(f"Android A/B fixture accepted: {args.package} {current_version} -> {candidate_version}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
