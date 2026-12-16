"""Offline integration fixtures for verify_update_tuf.py (no keys or APKs committed)."""

from datetime import UTC, datetime, timedelta
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from securesystemslib.signer import CryptoSigner
from tuf.api.exceptions import ExpiredMetadataError, LengthOrHashMismatchError, UnsignedMetadataError
from tuf.api.metadata import Metadata, MetaFile, Root, Snapshot, TargetFile, Targets, Timestamp

from verify_update_tuf import verify_candidate


class OfflineUpdateTest(unittest.TestCase):
    def setUp(self):
        staging = TemporaryDirectory()
        self.addCleanup(staging.cleanup)
        self.base = Path(staging.name)
        self.repository = self.base / "untrusted"
        self.repository.mkdir()
        self.root = self.base / "trusted-root.json"
        self.candidate = self.base / "candidate-fixture"
        self.payload = b"new version, test release"
        self.candidate.write_bytes(self.payload)
        self.pins = {role: CryptoSigner.generate_ed25519()
                     for role in ("root", "timestamp", "snapshot", "targets")}
        self.now = datetime.now(UTC)
        self.expiry = self.now + timedelta(days=1)
        root = Root(expires=self.expiry, consistent_snapshot=True)
        for role, signer in self.pins.items():
            root.add_key(signer.public_key, role)
        self.root.write_bytes(self.encode(root))

    def encode(self, payload, signer=None):
        metadata = Metadata(payload)
        metadata.sign(self.pins[payload.type] if signer is None else signer)
        return metadata.to_bytes()

    def publish(self, channel="stable", platform="android-arm64", *,
                custom=None, targets_signer=None, expired=False, hashes=None):
        suffix = "game.apk" if platform == "android-arm64" else "game.zip"
        target_path = f"{channel}/{platform}/{suffix}"
        target = TargetFile.from_data(target_path, self.payload, hashes or ["sha256"])
        fields = {"schema": 1, "channel": channel, "platform": platform, "release_sequence": 2}
        fields.update(custom or {})
        target.unrecognized_fields["custom"] = fields
        targets = self.encode(Targets(expires=self.expiry, targets={target_path: target}),
                              targets_signer)
        self.repository.joinpath("1.targets.json").write_bytes(targets)
        targets_meta = MetaFile.from_data(1, targets, ["sha256"])
        snapshot = self.encode(Snapshot(expires=self.expiry, meta={"targets.json": targets_meta}))
        self.repository.joinpath("1.snapshot.json").write_bytes(snapshot)
        snapshot_meta = MetaFile.from_data(1, snapshot, ["sha256"])
        expiry = self.now - timedelta(days=1) if expired else self.expiry
        timestamp = self.encode(Timestamp(expires=expiry, snapshot_meta=snapshot_meta))
        self.repository.joinpath("timestamp.json").write_bytes(timestamp)

    def verify(self, channel="stable", platform="android-arm64", installed=1):
        return verify_candidate(self.root, self.repository, self.candidate,
                                channel, platform, installed)

    def test_android(self):
        self.publish()
        self.assertEqual(self.verify(), 2)

    def test_no_socket_access(self):
        self.publish()
        with patch("socket.socket", side_effect=AssertionError("unexpected network access")):
            self.assertEqual(self.verify(), 2)

    def test_windows_preview(self):
        self.publish(channel="preview", platform="windows-x86_64")
        self.assertEqual(self.verify("preview", "windows-x86_64"), 2)

    def test_altered_signed_timestamp(self):
        self.publish()
        timestamp = self.repository / "timestamp.json"
        doc = json.loads(timestamp.read_bytes())
        doc["signed"]["expires"] = "2099-01-01T00:00:00Z"
        timestamp.write_text(json.dumps(doc), encoding="utf-8")
        with self.assertRaises(UnsignedMetadataError):
            self.verify()

    def test_wrong_signing_key(self):
        self.publish(targets_signer=CryptoSigner.generate_ed25519())
        with self.assertRaises(UnsignedMetadataError):
            self.verify()

    def test_signed_but_expired(self):
        self.publish(expired=True)
        with self.assertRaises(ExpiredMetadataError):
            self.verify()

    def test_non_increasing_release(self):
        self.publish()
        for installed in (2, 3):
            with self.subTest(installed=installed):
                with self.assertRaisesRegex(ValueError, "must be greater"):
                    self.verify(installed=installed)

    def test_signed_identity_mismatch(self):
        for fields in ({"channel": "preview"}, {"platform": "windows-x86_64"}):
            with self.subTest(fields=fields):
                self.publish(custom=fields)
                with self.assertRaisesRegex(ValueError, "does not match the request"):
                    self.verify()

    def test_wrong_requested_target(self):
        self.publish()
        with self.assertRaisesRegex(ValueError, "no signed target"):
            self.verify("preview", "windows-x86_64")

    def test_signed_target_requires_sha256(self):
        self.publish(hashes=["sha512"])
        with self.assertRaisesRegex(ValueError, "must include SHA-256"):
            self.verify()

    def test_artifact_hash_mismatch(self):
        self.publish()
        self.candidate.write_bytes(b"X" + self.payload[1:])
        with self.assertRaises(LengthOrHashMismatchError):
            self.verify()

    def test_artifact_length_mismatch(self):
        self.publish()
        self.candidate.write_bytes(self.payload[:-1])
        with self.assertRaisesRegex(ValueError, "byte count"):
            self.verify()


if __name__ == "__main__":
    unittest.main()
