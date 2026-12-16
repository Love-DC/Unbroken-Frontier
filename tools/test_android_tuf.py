"""Signed synthetic bytes only. Acceptance requires real Google tool results."""
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
import subprocess

from tuf.api.exceptions import BadVersionNumberError, LengthOrHashMismatchError
from check_android_tuf import check, verified_target, TARGET
from uf_preview import Preview


class AndroidTargetTest(TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name)
        self.cache = self.base / "cache"
        self.publisher = Preview(self.base / "feed")
        self.apk = self.base / "sample"
        self.apk.write_bytes(b"not a valid APK")
        self.a = self.publisher.publish(1, self.apk, {}, (self.apk, 101))
        self.b = self.publisher.publish(2, self.apk, {}, (self.apk, 102))

    def verify(self, repo, current=1):
        return verified_target(repo, self.cache, self.publisher.root, current)

    def test_android_and_windows_share_one_timestamp(self):
        sequence, path, info = self.verify(self.b)
        self.assertEqual((sequence, path, info.custom["versionCode"]),
                         (2, self.b / "targets" / TARGET, 102))
        self.assertEqual(info.custom["packageName"], "org.unbrokenfrontier.debug")

    def test_replay(self):
        self.verify(self.b)
        with self.assertRaises(BadVersionNumberError):
            self.verify(self.a, 0)

    def test_non_advancing_release(self):
        with self.assertRaisesRegex(ValueError, "sequence"):
            self.verify(self.b, 2)

    def test_missing_android(self):
        with self.assertRaisesRegex(ValueError, "no Android"):
            self.verify(self.publisher.publish(3, self.apk, {}))

    def test_modified_candidate(self):
        (self.b / "targets" / TARGET).write_bytes(b"altered")
        with self.assertRaises(LengthOrHashMismatchError):
            self.verify(self.b)

    def test_wrong_root(self):
        self.verify(self.b)
        other = Preview(self.base / "other")
        with self.assertRaisesRegex(ValueError, "independent root"):
            verified_target(self.b, self.cache, other.root, 1)

    def test_google_tools_are_mandatory(self):
        with self.assertRaises(subprocess.CalledProcessError):
            check(self.b, self.cache, self.publisher.root, 1, self.apk, self.base, "b" * 64)
