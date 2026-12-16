"""Host A/B transaction fixture. Only runs with disposable test directories."""

import errno
from hashlib import sha256
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
from tempfile import TemporaryDirectory
import time
import unittest


SCRIPT = Path(__file__).resolve()
FIXTURE_MARKER = "unbroken-frontier-ab-host-fixture-v1"
INTERRUPTED = 71


def run_fixture(root, *args, limit=20):
    return subprocess.run([sys.executable, str(SCRIPT), "--fixture", str(root), *args],
                          check=False, capture_output=True, text=True, timeout=limit)


def active(slot):
    version = (slot / "active").read_text(encoding="utf-8").strip()
    if version not in {"A", "B"}:
        raise ValueError("invalid fixture pointer")
    return version


def boot(root, version, nonce):
    if version not in {"A", "B"}:
        raise ValueError("invalid fixture slot")
    directory = root / "install/versions" / version
    package = json.loads((directory / "fixture.json").read_bytes())
    world = json.loads((root / "user-data/world.json").read_bytes())
    if package["version"] != version or world["save_id"] != "player-fixture-1":
        return 2
    if (root / "user-data/ecology/page-01.bin").read_bytes() != b"fixture ecology archive":
        return 2
    if package["boot"] == "exit":
        return 3
    if package["boot"] == "timeout":
        time.sleep(30)
        return 4
    if package["boot"] == "stale":
        nonce = "old-start-marker"
    # Emit health only after reading the unchanged external save fixture and page.
    print(json.dumps({"ready": True, "version": version, "nonce": nonce}))
    return 0


def activate(slot, fault):
    temporary_pointer = slot / ".active-new"
    with temporary_pointer.open("xb") as pointer:
        pointer.write(b"B\n")
        pointer.flush()
        os.fsync(pointer.fileno())
    # The old pointer is the only authority until this single replacement.
    if fault == "interrupt-before-pointer":
        os._exit(INTERRUPTED)
    if fault == "commit-refused":
        raise PermissionError(errno.EACCES, "injected pointer replacement refusal")
    os.replace(temporary_pointer, slot / "active")
    if fault == "interrupt-after-pointer":
        os._exit(INTERRUPTED)


def update(root, fault):
    slot = root / "install"
    if active(slot) != "A":
        raise ValueError("expected current fixture A")
    stage = slot / ".stage-B"
    stage.mkdir()
    source = (root / "packages/B/fixture.json").read_bytes()
    expected_hash = sha256(source).digest()  # Fixture pin, not a signature check.
    if fault == "space-exhausted":
        raise OSError(errno.ENOSPC, "injected staging space failure")
    staged_file = stage / "fixture.json"
    with staged_file.open("xb") as file:
        file.write(source[:-1] if fault == "short-copy" else source)
        file.flush()
        os.fsync(file.fileno())
    if sha256(staged_file.read_bytes()).digest() != expected_hash:
        raise ValueError("staged fixture bytes do not match")
    if fault == "interrupt-after-stage":
        os._exit(INTERRUPTED)

    # Immutable full version directories. No writes into the active release.
    os.rename(stage, slot / "versions/B")
    nonce = secrets.token_hex(16)
    limit = 1 if fault == "health-timeout" else 10
    child = run_fixture(root, "boot", "B", nonce, limit=limit)
    if child.returncode != 0:
        raise ValueError("candidate boot failed")
    expected = {"ready": True, "version": "B", "nonce": nonce}
    if json.loads(child.stdout) != expected:
        raise ValueError("candidate health marker does not match this run")
    activate(slot, fault)


def fixture_child(root, command, *args):
    if (root / ".fixture-only").read_text(encoding="utf-8") != FIXTURE_MARKER:
        raise ValueError("not a disposable A/B test directory")
    if command == "boot":
        return boot(root, *args)
    if command == "boot-active":
        return boot(root, active(root / "install"), *args)
    if command != "update":
        raise ValueError("unknown fixture action")
    try:
        update(root, *args)
    except (ValueError, OSError, subprocess.TimeoutExpired) as exc:
        print(f"{type(exc).__name__}: {exc}", file=sys.stderr)
        return 1
    return 0


class AtomicUpdateFixtureTest(unittest.TestCase):
    def setUp(self):
        staging = TemporaryDirectory(prefix="uf-ab-host-")
        self.addCleanup(staging.cleanup)
        self.root = Path(staging.name)
        (self.root / ".fixture-only").write_text(FIXTURE_MARKER, encoding="utf-8")
        (self.root / "install/versions/A").mkdir(parents=True)
        (self.root / "install/active").write_bytes(b"A\n")
        self.a = self.root / "install/versions/A/fixture.json"
        self.a.write_text('{"version": "A", "boot": "ok"}', encoding="utf-8")
        self.a_hash = sha256(self.a.read_bytes()).hexdigest()
        (self.root / "packages/B").mkdir(parents=True)
        self.b = self.root / "packages/B/fixture.json"
        self.set_candidate("ok")
        (self.root / "user-data/ecology").mkdir(parents=True)
        (self.root / "user-data/world.json").write_text('{"save_id": "player-fixture-1"}', encoding="utf-8")
        (self.root / "user-data/ecology/page-01.bin").write_bytes(b"fixture ecology archive")
        self.save_hashes = self.hash_saves()

    def set_candidate(self, behaviour):
        self.b.write_text(json.dumps({"version": "B", "boot": behaviour}), encoding="utf-8")

    def hash_saves(self):
        saves = self.root / "user-data"
        return {p.relative_to(saves): sha256(p.read_bytes()).hexdigest()
                for p in saves.rglob("*") if p.is_file()}

    def assert_active_on_restart(self, expected):
        result = run_fixture(self.root, "boot-active", "new-launch")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), {"ready": True, "version": expected, "nonce": "new-launch"})
        self.assertEqual(self.hash_saves(), self.save_hashes)
        self.assertEqual(sha256(self.a.read_bytes()).hexdigest(), self.a_hash)

    def assert_preserves_a(self, status, marker, fault="none"):
        result = run_fixture(self.root, "update", fault)
        self.assertEqual(result.returncode, status, result.stderr)
        if marker is not None:
            self.assertIn(marker, result.stderr)
        self.assert_active_on_restart("A")

    def test_healthy_candidate_commits(self):
        self.assert_active_on_restart("A")
        result = run_fixture(self.root, "update", "none")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_active_on_restart("B")

    def test_bad_exit_rolls_back_to_a(self):
        self.set_candidate("exit")
        self.assert_preserves_a(1, "candidate boot failed")

    def test_stale_marker_does_not_authorize_activation(self):
        self.set_candidate("stale")
        self.assert_preserves_a(1, "health marker does not match")

    def test_health_timeout_rolls_back_to_a(self):
        self.set_candidate("timeout")
        self.assert_preserves_a(1, "TimeoutExpired", "health-timeout")

    def test_corrupt_copy_never_promotes(self):
        self.assert_preserves_a(1, "staged fixture bytes do not match", "short-copy")
        self.assertFalse((self.root / "install/versions/B").exists())

    def test_staging_space_failure_never_promotes(self):
        self.assert_preserves_a(1, "staging space failure", "space-exhausted")
        self.assertFalse((self.root / "install/versions/B").exists())

    def test_interrupted_staging_keeps_a(self):
        self.assert_preserves_a(INTERRUPTED, None, "interrupt-after-stage")
        self.assertFalse((self.root / "install/versions/B").exists())

    def test_interrupted_just_before_commit_keeps_a(self):
        self.assert_preserves_a(INTERRUPTED, None, "interrupt-before-pointer")
        self.assertTrue((self.root / "install/versions/B").is_dir())

    def test_pointer_replace_refused_keeps_a(self):
        self.assert_preserves_a(1, "pointer replacement refusal", "commit-refused")

    def test_interrupted_after_commit_starts_complete_b(self):
        result = run_fixture(self.root, "update", "interrupt-after-pointer")
        self.assertEqual(result.returncode, INTERRUPTED, result.stderr)
        self.assert_active_on_restart("B")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--fixture"]:
        sys.exit(fixture_child(Path(sys.argv[2]), *sys.argv[3:]))
    unittest.main()
