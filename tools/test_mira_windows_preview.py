from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from zipfile import ZipFile

from mira_windows_preview import release


class WindowsPreviewTest(TestCase):
    def test_manifest_and_rejection(self):
        revision = "a" * 40
        name = f"UnbrokenFrontier-windows-x64-{revision[:12]}.zip"
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / name
            with ZipFile(path, "w") as archive:
                archive.writestr("UnbrokenFrontier.exe", b"fixture PE")
                archive.writestr("UnbrokenFrontier.pck", b"fixture PCK")
            expected = sha256(path.read_bytes()).hexdigest()
            result = release(path, revision, 17, expected.upper())
            self.assertEqual(result["version"], revision)
            self.assertEqual(result["artifacts"], [{
                "target": f"artifacts/unbroken-frontier/preview/17/{name}",
                "platform": "windows", "arch": "x86_64", "kind": "zip",
                "size": path.stat().st_size, "sha256": expected,
            }])
            for rev, seq, digest in [
                (revision, 17, "0"*64), (revision, 0, expected), ("b"*40, 17, expected)
            ]:
                with self.subTest(revision=rev, sequence=seq, digest=digest):
                    with self.assertRaises(ValueError):
                        release(path, rev, seq, digest)
            with ZipFile(path, "w") as archive:
                archive.writestr("UnbrokenFrontier.exe", b"fixture PE")
            with self.assertRaisesRegex(ValueError, "UnbrokenFrontier.pck"):
                release(path, revision, 17, sha256(path.read_bytes()).hexdigest())
