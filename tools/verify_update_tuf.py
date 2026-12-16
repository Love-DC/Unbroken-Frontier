#!/usr/bin/env python3
"""Offline update-contract smoke check using python-tuf; no downloads or installs."""

import argparse
import os
from pathlib import Path
import re
import sys
from tempfile import TemporaryDirectory
from urllib.parse import urlsplit

from tuf.api.exceptions import DownloadError, DownloadHTTPError, RepositoryError
from tuf.ngclient import Updater
from tuf.ngclient.fetcher import FetcherInterface


# The URL is only an identifier for the local fetcher. It never uses a socket.
_METADATA_URL = "https://uf-update-fixture.invalid/metadata/"
_METADATA_PATH = re.compile(r"/metadata/((?:[1-9][0-9]*\.)?(?:root|timestamp|snapshot|targets)\.json)")
_CHANNEL = re.compile(r"[a-z][a-z0-9-]{0,23}")
_ARTIFACT_NAMES = {"android-arm64": "game.apk", "windows-x86_64": "game.zip"}
_MAX_SEQUENCE = 2**53 - 1


class LocalMetadata(FetcherInterface):
    def __init__(self, directory: Path):
        self.directory = directory.resolve(strict=True)

    def _fetch(self, url: str):
        parsed = urlsplit(url)
        match = _METADATA_PATH.fullmatch(parsed.path)
        if (parsed.scheme != "https" or parsed.netloc != "uf-update-fixture.invalid"
                or not match or parsed.query or parsed.fragment):
            raise DownloadHTTPError("fixture only reads local top-level metadata", 400)
        path = (self.directory / match[1]).resolve()
        if path.parent != self.directory:
            raise DownloadHTTPError("metadata path escaped the fixture directory", 400)
        try:
            with path.open("rb") as data:
                while chunk := data.read(64 * 1024):
                    yield chunk
        except FileNotFoundError as exc:
            # python-tuf treats a missing next numbered root as the end of rotation.
            raise DownloadHTTPError("local metadata file not found", 404) from exc


def verify_candidate(trusted_root: Path, repository: Path, artifact: Path,
                     channel: str, platform: str, installed_sequence: int) -> int:
    if not _CHANNEL.fullmatch(channel) or platform not in _ARTIFACT_NAMES:
        raise ValueError("unsupported channel or platform")
    if type(installed_sequence) is not int or not 0 <= installed_sequence <= _MAX_SEQUENCE:
        raise ValueError("invalid trusted installed release sequence")
    path = f"{channel}/{platform}/{_ARTIFACT_NAMES[platform]}"

    # Temporary cache for the host smoke only. A product client must persist trusted
    # TUF metadata separately from the untrusted source, across checks and restarts.
    with TemporaryDirectory(prefix="uf-tuf-smoke-") as cache:
        updater = Updater(cache, _METADATA_URL, fetcher=LocalMetadata(repository),
                          bootstrap=trusted_root.read_bytes())
        updater.refresh()
        target = updater.get_targetinfo(path)
        if target is None:
            raise ValueError("no signed target for the requested channel and platform")

        sequence = signed_sequence(target, channel, platform, installed_sequence)
        with artifact.open("rb") as data:
            if os.fstat(data.fileno()).st_size != target.length:
                raise ValueError("artifact byte count does not match the signed target")
            target.verify_length_and_hashes(data)
        return sequence


def signed_sequence(target, channel, platform, installed_sequence):
    custom = target.custom
    if not isinstance(custom, dict) or type(custom.get("schema")) is not int or custom["schema"] != 1:
        raise ValueError("missing or unsupported signed release schema")
    if custom.get("channel") != channel or custom.get("platform") != platform:
        raise ValueError("signed channel or platform does not match the request")
    sequence = custom.get("release_sequence")
    if type(sequence) is not int or not installed_sequence < sequence <= _MAX_SEQUENCE:
        raise ValueError("signed release sequence must be greater than the installed sequence")
    if not isinstance(target.hashes.get("sha256"), str) or target.length <= 0:
        raise ValueError("signed artifact must include SHA-256 and nonzero length")
    return sequence


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trusted-root", required=True, type=Path,
                        help="public TUF root supplied independently from the metadata source")
    parser.add_argument("--metadata", required=True, type=Path, help="local TUF metadata directory")
    parser.add_argument("--artifact", required=True, type=Path)
    parser.add_argument("--channel", required=True)
    parser.add_argument("--platform", required=True, choices=sorted(_ARTIFACT_NAMES))
    parser.add_argument("--installed-sequence", required=True, type=int)
    args = parser.parse_args()
    try:
        release = verify_candidate(args.trusted_root, args.metadata, args.artifact,
                                   args.channel, args.platform, args.installed_sequence)
    except (OSError, ValueError, RepositoryError, DownloadError) as exc:
        print(f"Offline update fixture rejected: {exc}", file=sys.stderr)
        return 1
    print(f"Offline update fixture accepted: {args.channel}/{args.platform} "
          f"{args.installed_sequence} -> {release}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
