"""Host preflight for #191 debug APKs. Never install or sign an APK."""
import argparse
from pathlib import Path
import subprocess
import sys

from tuf.ngclient import Updater
from tuf.api.exceptions import DownloadError, RepositoryError
from verify_update_tuf import LocalMetadata, _METADATA_URL, signed_sequence


TARGET = "preview/android-arm64/game.apk"
PACKAGE = "org.unbrokenfrontier.debug"


def verified_target(repo, cache, root, installed_sequence):
    if type(installed_sequence) is not int or not 0 <= installed_sequence < 2**53:
        raise ValueError("invalid installed sequence")
    cache.mkdir(parents=True, exist_ok=True)
    pin = cache / "bootstrap.json"
    if not pin.exists():
        if any(cache.iterdir()):
            raise ValueError("missing pinned root in existing cache")
        with pin.open("xb") as stream:
            stream.write(root.read_bytes())
    if pin.read_bytes() != root.read_bytes():
        raise ValueError("independent root changed")
    updater = Updater(str(cache), _METADATA_URL, fetcher=LocalMetadata(repo / "metadata"),
                      bootstrap=pin.read_bytes())
    updater.refresh()
    info = updater.get_targetinfo(TARGET)
    if info is None:
        raise ValueError("no Android preview target")
    sequence = signed_sequence(info, "preview", "android-arm64", installed_sequence)
    code = info.custom.get("versionCode")
    if info.custom.get("packageName") != PACKAGE or type(code) is not int or not 0 < code <= 2_100_000_000:
        raise ValueError("invalid debug packageName or versionCode")
    candidate = repo / "targets" / TARGET
    with candidate.open("rb") as data:
        info.verify_length_and_hashes(data)
    return sequence, candidate, info


def check(repo, cache, root, installed_sequence, current, build_tools, signer):
    sequence, candidate, info = verified_target(repo, cache, root, installed_sequence)
    # Keep the independent Android certificate pin outside the release feed.
    # #194 rechecks length and hash immediately before Google tool inspection.
    subprocess.run([
        sys.executable, Path(__file__).with_name("check-android-update-pair.py"),
        current, candidate, "--build-tools", build_tools, "--package", PACKAGE,
        "--signer-sha256", signer, "--candidate-sha256", info.hashes["sha256"],
        "--candidate-size", str(info.length),
        "--candidate-version-code", str(info.custom["versionCode"]),
    ], check=True)
    print(f"Verified Android preview sequence {sequence}, versionCode {info.custom['versionCode']}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("repo", "cache", "root", "current", "build-tools"):
        parser.add_argument("--" + key, required=True, type=Path)
    parser.add_argument("--installed-sequence", type=int, required=True)
    parser.add_argument("--signer", required=True, help="independent trusted APK signing cert SHA-256")
    try:
        check(**vars(parser.parse_args()))
    except (OSError, ValueError, subprocess.CalledProcessError, DownloadError, RepositoryError) as exc:
        sys.exit(f"Android preview rejected: {exc}")
