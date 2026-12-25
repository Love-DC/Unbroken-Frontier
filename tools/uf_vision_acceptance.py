#!/usr/bin/env python3
"""Run the pinned A/B/C acceptance matrix with disposable Linux profiles."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent

CASES = (
    ("blueprint-exploration-gate", "uf-blueprint-exploration-gate.", ["--script", "res://tests/test_blueprint_exploration_gate.gd"], r"Blueprint exploration checks: 3/3"),
    ("blueprint-site-recheck", "uf-blueprint-site-recheck.", ["--script", "res://tests/test_blueprint_site_recheck.gd"], r"Blueprint site recheck: 6/6"),
    ("blueprint-placement-memory", "uf-blueprint-placement-memory.", ["--script", "res://tests/test_blueprint_placement_memory.gd"], r"Blueprint placement memory: 8/8"),
    ("named-cook", "uf-named-cook-visible-source.", ["--script", "res://scripts/dev/test_named_cook_visible_source_window.gd", "--", "--isolated-headless"], r"UF_NAMED_COOK_VISIBLE_SOURCE passed=17 total=17"),
    ("visible-ground-control", "uf-named-cook-visible-source.", ["--script", "res://scripts/dev/test_named_cook_visible_source_window.gd", "--", "--isolated-headless", "--visible-ground-only"], r"UF_NAMED_COOK_VISIBLE_SOURCE passed=5 total=5"),
    ("workshop-management", "uf-vision-regression.", ["res://scenes/dev/production_test.tscn", "--", "--uf-production-mode=workshop_menu_fog", "--uf-suite-id=workshop-management"], r"\[UF_SUITE_RESULT\] suite=workshop-management total=33 passed=33 failed=0 ok=true"),
    ("production-full", "uf-vision-regression.", ["res://scenes/dev/production_test.tscn", "--", "--uf-production-mode=full", "--uf-suite-id=production-full"], r"\[UF_SUITE_RESULT\] suite=production-full total=220 passed=220 failed=0 ok=true"),
    ("workshop-ui-and-disk", "uf-fog-workshop-ui.", ["--script", "res://scripts/dev/test_fog_workshop_ui_gap.gd", "--", "--isolated-headless"], r"UF_FOG_WORKSHOP_UI passed=13 total=13"),
    ("known-farm-and-blueprint-management", "uf-known-management.", ["--script", "res://scripts/dev/test_known_farm_and_blueprint_management.gd", "--", "--isolated-headless"], r"UF_KNOWN_MANAGEMENT passed=16 total=16"),
    ("known-storage-management", "uf-known-storage.", ["--script", "res://scripts/dev/test_known_storage_management.gd", "--", "--isolated-headless"], r"UF_KNOWN_STORAGE passed=8 total=8"),
    ("player-fog-movement", "uf-ground-touch.", ["--script", "res://scripts/dev/test_touch_ground_move.gd", "--", "--desktop"], r"UF_GROUND_ACCEPT 28/28 viewport=\(900, 600\)"),
)

def run(name, prefix, engine, flags, marker):
    # The input tests require a canonical /tmp home with their own prefix.
    with tempfile.TemporaryDirectory(prefix=prefix, dir="/tmp") as home:
        env = dict(os.environ, HOME=home, XDG_DATA_HOME=home,
                   XDG_CONFIG_HOME=f"{home}/config", XDG_CACHE_HOME=f"{home}/cache")
        try:
            done = subprocess.run(engine + flags, env=env, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT, text=True, errors="replace", timeout=420)
        except subprocess.TimeoutExpired:
            print(f"{name}: timed out (not passed)", flush=True)
            return False
    lines = done.stdout.splitlines()
    hard = [line for line in lines if line.startswith(("ERROR:", "SCRIPT ERROR:"))
            and not re.match(r"^ERROR: (Capture not registered: 'beehave'\.|[0-9]+ resources still in use at exit )", line)]
    if name == "import":
        # Initial editor import can report unavailable generated translations
        # before their CSVs are imported. Always check runtime runs strictly.
        hard = [line for line in hard if not re.fullmatch(
            r"ERROR: (?:Cannot open file|Failed loading resource):? '?(?:res://addons/maaacks_game_template/base/translations/menus_translations|res://localization/unbroken_frontier)\.[a-zA-Z_]+\.translation'?\.?", line)]
    marks = [line for line in lines if marker and re.fullmatch(marker, line)]
    passed = done.returncode == 0 and not hard and (marker is None or len(marks) == 1)
    for error in hard[:8]:
        print(f"{name}: diagnostic={hashlib.sha256(error.encode()).hexdigest()[:16]}", flush=True)
    counts = next((line for line in reversed(lines) if re.fullmatch(
        r"(?:UF_[A-Z_]+ passed=\d+ total=\d+|\[UF_SUITE_RESULT\] suite=[a-z-]+ total=\d+ passed=\d+ failed=\d+ ok=(?:true|false))", line)), "no_summary")
    if counts == "no_summary" and len(marks) == 1:
        counts = marks[0]
    print(f"{name}: exit={done.returncode} fatal={len(hard)} result={counts} ok={str(passed).lower()}", flush=True)
    return passed

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    parser.add_argument("--expected-sha", required=True)
    parser.add_argument("--skip-import", action="store_true", help="Use only after a successful import in this checkout.")
    args = parser.parse_args()
    head = subprocess.check_output(["git", "-C", str(ROOT), "rev-parse", "HEAD"], text=True).strip()
    if not re.fullmatch(r"[0-9a-f]{40}", args.expected_sha) or head != args.expected_sha:
        parser.error("checkout does not match the exact expected SHA")
    if subprocess.check_output(["git", "-C", str(ROOT), "status", "--porcelain", "--untracked-files=no"], text=True):
        parser.error("tracked files differ from the pinned commit")
    version = subprocess.check_output([args.godot, "--headless", "--version"], text=True).strip()
    if not version.startswith("4.7.2.stable."):
        parser.error("Godot 4.7.2 stable required")
    print(f"source={head} godot={version}", flush=True)
    engine = [args.godot, "--headless", "--path", str(ROOT / "godot")]
    if not args.skip_import and not run("import", "uf-vision-import.", engine, ["--editor", "--import", "--quit"], None):
        return 1
    engine += ["--fixed-fps", "30", "--resolution", "900x600"]
    results = [run(name, prefix, engine, flags, marker) for name, prefix, flags, marker in CASES]
    return 0 if all(results) else 1

if __name__ == "__main__":
    raise SystemExit(main())
