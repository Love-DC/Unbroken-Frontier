import json
import stat
import struct

from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from zipfile import ZipFile, ZipInfo

from mira_windows_preview import release, stage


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


MANIFEST = "releases/unbroken-frontier/preview.json"
SOURCE = "a" * 40


class PreviewTest(TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.archive = self.root / f"UnbrokenFrontier-windows-x64-{SOURCE[:12]}.zip"
        self.output = self.root / "private preflight"
        self.fields = {
            "UnbrokenFrontier.exe": b"MZ" + b"\x00" * 58 + struct.pack("<I", 64) + b"PE\0\0\x64\x86",
            "UnbrokenFrontier.pck": b"test fixture only",
            "PLAYTEST.txt": b"\xef\xbb\xbf" + (
                "Unbroken Frontier - Windows x64 internal playtest\r\n"
                f"Source: {SOURCE}\r\n"
            ).encode(),
        }

    def prepare(self, digest=None):
        with ZipFile(self.archive, mode="w") as archive:
            for filename, data in self.fields.items():
                archive.writestr(filename, data)
        actual = sha256(self.archive.read_bytes()).hexdigest()
        stage(self.archive, self.output, SOURCE, 42, digest or actual)

    def test_stage_native_layout_without_repacking(self):
        self.prepare()
        release = json.loads((self.output / MANIFEST).read_text())
        artifact = release["artifacts"][0]
        self.assertEqual(release["sequence"], 42)
        self.assertEqual((artifact["platform"], artifact["arch"], artifact["kind"]),
                         ("windows", "x86_64", "zip"))
        self.assertEqual((self.output / artifact["target"]).read_bytes(), self.archive.read_bytes())

    def test_reject_digest_mismatch(self):
        with self.assertRaisesRegex(ValueError, "trusted build record"):
            self.prepare("0" * 64)
        self.assertFalse(self.output.exists())

    def test_reject_mismatched_source_note(self):
        self.fields["PLAYTEST.txt"] = self.fields["PLAYTEST.txt"].replace(SOURCE.encode(), b"b" * 40)
        with self.assertRaisesRegex(ValueError, "source commit"):
            self.prepare()
        self.assertFalse(self.output.exists())

    def test_reject_missing_pck(self):
        del self.fields["UnbrokenFrontier.pck"]
        with self.assertRaisesRegex(ValueError, "UnbrokenFrontier.pck"):
            self.prepare()
        self.assertFalse(self.output.exists())

    def test_reject_wrong_architecture(self):
        self.fields["UnbrokenFrontier.exe"] = self.fields["UnbrokenFrontier.exe"][:-2] + b"\xaa\x64"
        with self.assertRaisesRegex(ValueError, "x86_64"):
            self.prepare()
        self.assertFalse(self.output.exists())

    def test_reject_ambiguous_target_on_windows(self):
        self.fields["unbrokenfrontier.exe"] = self.fields["UnbrokenFrontier.exe"]
        with self.assertRaisesRegex(ValueError, "ambiguous"):
            self.prepare()
        self.assertFalse(self.output.exists())

    def test_reject_nonregular_identity_member(self):
        target = ZipInfo("UnbrokenFrontier.exe")
        target.create_system = 3
        target.external_attr = (stat.S_IFLNK | 0o777) << 16
        data = self.fields.pop(target.filename)
        self.fields[target] = data
        with self.assertRaisesRegex(ValueError, "Invalid UF package member"):
            self.prepare()
        self.assertFalse(self.output.exists())

    def test_dont_overwrite_existing_directory(self):
        self.output.mkdir()
        sentinel = self.output / "keep.txt"
        sentinel.write_text("keep")
        with self.assertRaises(FileExistsError):
            self.prepare()
        self.assertEqual(sentinel.read_text(), "keep")
