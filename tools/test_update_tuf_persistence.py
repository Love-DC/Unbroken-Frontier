"""Offline subprocess fixtures for python-tuf's persistent trusted metadata."""

from datetime import UTC, datetime, timedelta
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

from securesystemslib.signer import CryptoSigner
from tuf.api.exceptions import DownloadError, RepositoryError
from tuf.api.metadata import Metadata, MetaFile, Root, Snapshot, TargetFile, Targets, Timestamp
from tuf.ngclient import Updater

from verify_update_tuf import LocalMetadata, _METADATA_URL


TARGET = "stable/android-arm64/game.apk"


def probe(cache, repository, bootstrap, candidate):
    # A new process must use the previously trusted root, not bootstrap again.
    initial_root = None if bootstrap == "-" else Path(bootstrap).read_bytes()
    try:
        updater = Updater(cache, _METADATA_URL, fetcher=LocalMetadata(Path(repository)),
                          bootstrap=initial_root)
        updater.refresh()
        target = updater.get_targetinfo(TARGET)
        if target is None:
            raise ValueError("signed target missing")
        with Path(candidate).open("rb") as artifact:
            target.verify_length_and_hashes(artifact)
    except (OSError, ValueError, RepositoryError, DownloadError) as exc:
        print(f"{type(exc).__name__}: {exc}", file=sys.stderr)
        return 1
    return 0


class RestartTrustTest(unittest.TestCase):
    def setUp(self):
        staging = TemporaryDirectory()
        self.addCleanup(staging.cleanup)
        self.base = Path(staging.name)
        self.cache = self.base / "client-trust"
        self.cache.mkdir()
        self.root = self.base / "out-of-band-root.json"
        self.installed = self.base / "installed-app"
        self.installed.write_bytes(b"already installed build A")
        self.installed_hash = sha256(self.installed.read_bytes()).hexdigest()
        self.now = datetime.now(UTC)
        self.expiry = self.now + timedelta(days=1)
        self.signers = {role: CryptoSigner.generate_ed25519()
                        for role in ("root", "timestamp", "snapshot", "targets")}
        root = Root(expires=self.expiry, consistent_snapshot=True)
        for role, signer in self.signers.items():
            root.add_key(signer.public_key, role)
        self.root.write_bytes(self.encode(root))

    def encode(self, payload):
        metadata = Metadata(payload)
        metadata.sign(self.signers[payload.type])
        return metadata.to_bytes()

    def repository(self, version, *, expired=False, damaged_artifact=False):
        repository = self.base / f"snapshot-{version}"
        repository.mkdir()
        body = f"fixture APK v{version}".encode()
        target = TargetFile.from_data(TARGET, body, ["sha256"])
        candidate = repository / "candidate.apk"
        candidate.write_bytes(b"X" + body[1:] if damaged_artifact else body)

        targets = self.encode(Targets(version=version, expires=self.expiry,
                                      targets={TARGET: target}))
        repository.joinpath(f"{version}.targets.json").write_bytes(targets)
        tm = MetaFile.from_data(version, targets, ["sha256"])
        snapshot = self.encode(Snapshot(version=version, expires=self.expiry,
                                        meta={"targets.json": tm}))
        repository.joinpath(f"{version}.snapshot.json").write_bytes(snapshot)
        sm = MetaFile.from_data(version, snapshot, ["sha256"])
        expiry = self.now - timedelta(days=1) if expired else self.expiry
        timestamp = self.encode(Timestamp(version=version, expires=expiry, snapshot_meta=sm))
        repository.joinpath("timestamp.json").write_bytes(timestamp)
        return repository, candidate

    def run_probe(self, pair, initial=False):
        repository, candidate = pair
        bootstrap = self.root if initial else "-"
        return subprocess.run([sys.executable, str(Path(__file__).resolve()), "--probe",
                               str(self.cache), str(repository), str(bootstrap), str(candidate)],
                              check=False, capture_output=True, text=True, timeout=20)

    def cache_bytes(self):
        return {p.relative_to(self.cache): p.read_bytes()
                for p in self.cache.rglob("*") if p.is_file()}

    def cached_versions(self):
        return {role: json.loads((self.cache / f"{role}.json").read_bytes())["signed"]["version"]
                for role in ("timestamp", "snapshot", "targets")}

    def assert_installed_unchanged(self):
        self.assertEqual(sha256(self.installed.read_bytes()).hexdigest(), self.installed_hash)

    def prime(self):
        current = self.repository(2)
        result = self.run_probe(current, initial=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.cached_versions(), dict.fromkeys(("timestamp", "snapshot", "targets"), 2))
        return current

    def test_old_valid_metadata_rejected_after_restart(self):
        current = self.prime()
        trusted_before = self.cache_bytes()
        result = self.run_probe(self.repository(1))
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("BadVersionNumberError", result.stderr)
        self.assertEqual(self.cache_bytes(), trusted_before)
        self.assertEqual(self.run_probe(current).returncode, 0)
        self.assert_installed_unchanged()

    def test_newer_expired_timestamp_preserves_previous_trust(self):
        current = self.prime()
        trusted_before = self.cache_bytes()
        result = self.run_probe(self.repository(3, expired=True))
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("ExpiredMetadataError", result.stderr)
        self.assertEqual(self.cache_bytes(), trusted_before)
        self.assertEqual(self.run_probe(current).returncode, 0)
        self.assert_installed_unchanged()

    def test_damaged_artifact_does_not_undo_newly_verified_trust(self):
        current = self.prime()
        result = self.run_probe(self.repository(3, damaged_artifact=True))
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("LengthOrHashMismatchError", result.stderr)
        # Separate trust from installation: the metadata was authentic, but no
        # damaged bytes may replace the installed artifact.
        self.assertEqual(self.cached_versions(), dict.fromkeys(("timestamp", "snapshot", "targets"), 3))
        trusted_after = self.cache_bytes()
        restarted = self.run_probe(current)
        self.assertEqual(restarted.returncode, 1, restarted.stderr)
        self.assertIn("BadVersionNumberError", restarted.stderr)
        self.assertEqual(self.cache_bytes(), trusted_after)
        self.assert_installed_unchanged()


if __name__ == "__main__":
    if sys.argv[1:2] == ["--probe"]:
        sys.exit(probe(*sys.argv[2:]))
    unittest.main()
