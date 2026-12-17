from contextlib import redirect_stdout
from io import BytesIO, StringIO
import json
import os
import stat
import struct
from subprocess import PIPE, run
import sys

from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase, skipUnless
from unittest.mock import patch
from zipfile import ZipFile, ZipInfo

from mira_windows_preview import main, release, stage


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
# Audited public Love-DC/MIRA commit (local object only; no network in tests).
MIRA_CONTRACT_COMMIT = "c64a49045c665530590c926f8b5bc699b62ac2ae"


def _export_mira_contract(source: Path, destination: Path) -> None:
    if any(name == "platform_core" or name.startswith("platform_core.") for name in sys.modules):
        raise ValueError("platform_core was already imported; use a clean test process")
    if not source.is_absolute() or not source.is_dir():
        raise ValueError("UF_MIRA_SOURCE must be the absolute MIRA checkout root")
    command = ("git", "--no-replace-objects", "-C", str(source))

    def git(*args):
        result = run((*command, *args), stdout=PIPE, stderr=PIPE)
        if result.returncode != 0:
            raise ValueError("UF_MIRA_SOURCE must contain the audited MIRA Git commit")
        return result.stdout

    checkout = Path(os.fsdecode(git("rev-parse", "--show-toplevel").strip()))
    if checkout.resolve() != source.resolve():
        raise ValueError("UF_MIRA_SOURCE must point to the MIRA checkout root, not a subdirectory")
    export = git("archive", "--format=zip", MIRA_CONTRACT_COMMIT, "platform_core")
    with ZipFile(BytesIO(export)) as archive:
        archive.extractall(destination)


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

    def write_fixture(self):
        with ZipFile(self.archive, mode="w") as archive:
            for filename, data in self.fields.items():
                archive.writestr(filename, data)
        return sha256(self.archive.read_bytes()).hexdigest()

    def prepare(self, digest=None):
        actual = self.write_fixture()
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


    def test_inventory_cli_lists_every_actual_sidecar_but_is_not_approval(self):
        self.fields["native/module.dll"] = b"mock native sidecar bytes"
        self.fields["native/"] = b""
        expected = self.write_fixture()
        original = self.archive.read_bytes()
        with patch("sys.argv", ["mira_windows_preview", str(self.archive), "--inventory",
                               "--revision", SOURCE, "--sequence", "42", "--sha256", expected]), \
                redirect_stdout(StringIO()) as output:
            self.assertEqual(main(), 0)
        result = json.loads(output.getvalue())
        self.assertEqual({k: result[k] for k in (
            "kind", "approved", "app_id", "channel", "platform", "arch", "source_revision",
            "sequence", "sha256", "entrypoint",
        )}, dict(kind="uf-windows-inventory-only", approved=False, app_id="unbroken-frontier",
                channel="preview", platform="windows", arch="x86_64", source_revision=SOURCE,
                sequence=42, sha256=expected, entrypoint="UnbrokenFrontier.exe"))
        self.assertEqual(result["entrypoint_sha256"], sha256(self.fields["UnbrokenFrontier.exe"]).hexdigest())
        self.assertEqual(result["sidecars"], {
            name: sha256(data).hexdigest() for name, data in self.fields.items()
            if name != "UnbrokenFrontier.exe" and not name.endswith("/")
        })
        self.assertNotIn("publisher_sha256", result)
        self.assertNotIn("scope", result)
        self.assertFalse(self.output.exists())
        self.assertEqual(self.archive.read_bytes(), original)

    def test_inventory_does_not_hash_sidecar_links_or_ambiguous_paths(self):
        link = ZipInfo("extra.dll")
        link.create_system = 3
        link.external_attr = (stat.S_IFLNK | 0o777) << 16
        self.fields[link] = b"not a file"
        with self.assertRaisesRegex(ValueError, "ordinary unencrypted"):
            release(self.archive, SOURCE, 42, self.write_fixture(), inventory=True)
        del self.fields[link]
        self.fields["extra.dll"] = b"one"
        self.fields["Extra.dll"] = b"two"
        with self.assertRaisesRegex(ValueError, "case-ambiguous"):
            release(self.archive, SOURCE, 42, self.write_fixture(), inventory=True)
        self.assertFalse(self.output.exists())

    def test_inventory_does_not_accept_hash_or_source_claim_from_the_archive(self):
        with self.assertRaisesRegex(ValueError, "trusted build record"):
            self.write_fixture()
            release(self.archive, SOURCE, 42, "0" * 64, inventory=True)
        self.fields["PLAYTEST.txt"] = self.fields["PLAYTEST.txt"].replace(SOURCE.encode(), b"b" * 40)
        with self.assertRaisesRegex(ValueError, "source commit"):
            release(self.archive, SOURCE, 42, self.write_fixture(), inventory=True)


    @skipUnless(os.environ.get("UF_MIRA_SOURCE"), "requires the audited public MIRA checkout")
    def test_private_inventory_to_independent_mira_test_approval(self):
        # Use MIRA's already installed requirements-release.txt dependencies.
        # UF_MIRA_SOURCE="<absolute MIRA checkout root>" python \
        #   -m unittest discover -s tools -p test_mira_windows_preview.py -v
        # The checkout may be elsewhere in its own history: only the reviewed
        # commit's stored bytes are imported, never its working tree.
        source = Path(os.environ["UF_MIRA_SOURCE"])
        package = self.root / "audited-mira-source"
        with self.assertRaisesRegex(ValueError, "absolute MIRA checkout root"):
            _export_mira_contract(Path("not-a-checkout"), package)
        with patch.dict(sys.modules, {"platform_core": object()}):
            with self.assertRaisesRegex(ValueError, "already imported"):
                _export_mira_contract(source, package)
        _export_mira_contract(source, package)
        # Restore both import state and path at cleanup. The staged package
        # exists only inside this test's TemporaryDirectory.
        self.enterContext(patch.dict(sys.modules))
        self.enterContext(patch.object(sys, "path", [str(package), *sys.path]))
        from platform_core.local_windows_approval import read_local_windows_approval
        from platform_core.version_store import CachedRelease, VersionStore, _verify
        from platform_core.windows_game_install import _cached_entry_digest

        sidecar = "native/module.dll"
        self.fields[sidecar] = b"mock native sidecar bytes"
        self.fields["native/"] = b""
        self.prepare()
        manifest = json.loads((self.output / MANIFEST).read_text())
        staged = self.output / manifest["artifacts"][0]["target"]
        inventory = release(staged, SOURCE, 42, sha256(self.archive.read_bytes()).hexdigest(),
                            inventory=True)
        approval_file = (self.root / "fixture-approval.json").resolve()

        def read_record(document):
            raw = json.dumps(document).encode()
            approval_file.write_bytes(raw)
            # Fixture only: model the caller's separately supplied document
            # pin; never use catalogue or inventory bytes to approve a package.
            return read_local_windows_approval(approval_file, expected_sha256=sha256(raw).hexdigest())

        self.assertIs(inventory["approved"], False)
        with self.assertRaises(ValueError):
            read_record(inventory)

        # The synthetic author already knows the package bytes and contents.
        # Deliberately do not fill this document by projecting the inventory.
        record = {
            "schema": 1, "scope": "mira-local-windows-test",
            "app_id": "unbroken-frontier", "channel": "preview",
            "platform": "windows", "arch": "x86_64",
            "publisher_sha256": "2" * 64,  # inert, never passed to Authenticode
            "entrypoint": "UnbrokenFrontier.exe",
            "versions": [{
                "sequence": 42, "sha256": sha256(self.archive.read_bytes()).hexdigest(),
                "sidecars": {name: sha256(self.fields[name]).hexdigest() for name in
                             ("UnbrokenFrontier.pck", "PLAYTEST.txt", sidecar)},
            }],
        }
        store = VersionStore(self.root / "fixture-version-store", "unbroken-frontier", "preview")
        approval = read_record(record)
        with self.assertRaisesRegex(ValueError, "does not belong"):
            approval.version_options(
                VersionStore(self.root / "other-store", "unbroken-frontier", "stable"), sequence=42)
        options = approval.version_options(store, sequence=42)
        self.assertEqual((inventory["app_id"], inventory["channel"]),
                         (approval.app_id, approval.channel))
        for left, right in (("sequence", "approved_sequence"), ("sha256", "approved_sha256"),
                            ("entrypoint", "entrypoint"), ("sidecars", "sidecars"),
                            ("platform", "platform"), ("arch", "arch")):
            self.assertEqual(inventory[left], options[right], left)

        cache_record = CachedRelease(SOURCE, 42, "zip", options["approved_sha256"],
                                     staged.stat().st_size)
        _verify(staged, cache_record)
        self.assertEqual(_cached_entry_digest(staged, options["entrypoint"], options["sidecars"]),
                         inventory["entrypoint_sha256"])

        for missing in options["sidecars"]:
            with self.subTest(missing=missing):
                omitted = dict(options["sidecars"])
                omitted.pop(missing)
                with self.assertRaisesRegex(ValueError, "cached files differ"):
                    _cached_entry_digest(staged, options["entrypoint"], omitted)
                with self.assertRaisesRegex(ValueError, "cached Windows sidecar"):
                    _cached_entry_digest(staged, options["entrypoint"], dict(
                        options["sidecars"], **{missing: "0" * 64}))

        # Re-seal the same sized fixture, changing only one byte beyond the
        # inspected PE identity header. No EXE is signed or ever extracted/run.
        entry = options["entrypoint"]
        self.fields[entry] = self.fields[entry][:2] + b"\x01" + self.fields[entry][3:]
        new_digest = self.write_fixture()
        self.assertEqual(self.archive.stat().st_size, cache_record.size)
        with self.assertRaisesRegex(ValueError, "trusted build record"):
            release(self.archive, SOURCE, 42, options["approved_sha256"], inventory=True)
        changed = release(self.archive, SOURCE, 42, new_digest, inventory=True)
        self.assertEqual(changed["sidecars"], inventory["sidecars"])
        self.assertNotEqual(changed["entrypoint_sha256"], inventory["entrypoint_sha256"])
        with self.assertRaises(ValueError):
            _verify(self.archive, cache_record)
        self.assertFalse(store.pointer.exists())
