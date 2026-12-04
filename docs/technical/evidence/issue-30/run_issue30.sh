#!/usr/bin/env bash
# Issue #30 / SDD-02 Phase 2 evidence sweep: colonist cargo.
#
# Every stage is a REAL Godot 4.7.2 process. The save round-trip is deliberately
# split across processes: `persist_write` picks up and saves, then exits;
# `persist_read` starts a brand new engine with --uf-autoload-save and reads the
# slot back through the real startup path.
#
# Godot has no --user-data-dir flag, so isolation is by APPDATA. Each stage gets
# its own throwaway directory, except the cross-process pair, which must share
# one. The real player profile is never touched.
#
# Exit status is the only verdict: per-stage stdout/stderr and .exit files are
# kept, and any non-zero stage fails the whole sweep.
#
# Usage:
#   PROJ=/path/to/worktree/godot OUT=/path/to/evidence bash run_issue30.sh
set -u

BIN="${BIN:-D:/工具/Godot_v4.7.2-stable_win64_console.exe}"
PROJ="${PROJ:-E:/UF-issue30/godot}"
OUT="${OUT:-$(cd "$(dirname "$0")" && pwd)}"
ISO="${ISO:-E:/UF-iso/issue30}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$OUT" "$ISO"
cd "$PROJ" || exit 1

# HEAD_SHA may be overridden: the evidence commit that carries these logs sits on
# top of the code commit under test, and the reports should name the code commit.
HEAD_SHA="${HEAD_SHA:-$(git -C .. rev-parse HEAD 2>/dev/null || echo unknown)}"
echo "HEAD=$HEAD_SHA"
echo "engine=$("$BIN" --version 2>&1 | head -1)"
echo "OUT=$OUT"
echo "ISO=$ISO"

NAMES=()
CODES=()
FAILED=0
TOTAL=0

run() { # run <name> <appdata> <headless:yes|no> <scene> [user args...]
	local name="$1" appdata="$2" hl="$3" scene="$4"
	shift 4
	TOTAL=$((TOTAL + 1))
	mkdir -p "$appdata"
	if [ "$hl" = "yes" ]; then
		APPDATA="$appdata" "$BIN" --headless --path . "$scene" -- "$@" \
			> "$OUT/$name.stdout.log" 2> "$OUT/$name.stderr.log"
	else
		APPDATA="$appdata" "$BIN" --path . --resolution 1280x720 --position 40,40 "$scene" -- "$@" \
			> "$OUT/$name.stdout.log" 2> "$OUT/$name.stderr.log"
	fi
	local code=$?
	printf '%s\n' "$code" > "$OUT/$name.exit"
	NAMES+=("$name")
	CODES+=("$code")
	# Keep the driver's machine-readable report next to the logs.
	local report="$appdata/Godot/app_userdata/Unbroken Frontier/issue30_report.json"
	if [ -f "$report" ]; then
		cp "$report" "$OUT/${name}_report.json"
	fi
	if [ "$code" -eq 0 ]; then
		printf '[PASS] %-18s exit=%s checks=%s\n' "$name" "$code" \
			"$(grep -cE '\[[A-Z0-9_]+_CHECK\]' "$OUT/$name.stdout.log" 2>/dev/null || echo 0)"
	else
		FAILED=$((FAILED + 1))
		printf '[FAIL] %-18s exit=%s stdout=%s stderr=%s\n' "$name" "$code" \
			"$OUT/$name.stdout.log" "$OUT/$name.stderr.log"
	fi
	return 0
}

SCENE="res://scenes/dev/cargo_test.tscn"
SHOT_SCENE="res://scenes/dev/cargo_shot_test.tscn"
SLOT="issue30_cargo"

# 1) pure data: ledger, capacity, schema 2 round-trip, schema 1 -> 2 migration.
run unit        "$ISO/unit"    yes "$SCENE" --uf-cargo-mode=unit --uf-head="$HEAD_SHA"
# 2) the real controller: atomic transfers, competition, negative coordinates,
#    cross-chunk, unload/reload, in-process save -> load, right-click / G.
run scene       "$ISO/scene"   yes "$SCENE" --uf-cargo-mode=scene --uf-save-slot="$SLOT" --uf-head="$HEAD_SHA"
# 3+4) cross-process restart. Both stages share one APPDATA on purpose.
run persist_write "$ISO/persist" yes "$SCENE" --uf-cargo-mode=persist_write --uf-save-slot="$SLOT" --uf-head="$HEAD_SHA"
run persist_read  "$ISO/persist" yes "$SCENE" --uf-cargo-mode=persist_read --uf-save-slot="$SLOT" --uf-autoload-save --uf-head="$HEAD_SHA"
# 5) real window: main menu -> colony, real mouse and keyboard, screenshots.
run shot        "$ISO/shot"    no  "$SHOT_SCENE" --uf-cargo-mode=shot --uf-save-slot="${SLOT}_shot" \
	--uf-cargo-shot-prefix="$OUT/shot_" --uf-head="$HEAD_SHA"

# 6) the art suites from PR #35: this change touches the colony scene and the HUD,
#    so it must prove it did not disturb the terrain atlas or the building sprites.
run art_unit    "$ISO/art_unit"  yes "res://scenes/dev/art_assets_test.tscn" --uf-art-mode=unit --uf-head="$HEAD_SHA"
run art_scene   "$ISO/art_scene" yes "res://scenes/dev/art_scene_test.tscn" --uf-art-mode=scene --uf-head="$HEAD_SHA" --uf-save-slot="issue30_art"

# 7) the frozen 15-suite regression sweep, unchanged parameters, own APPDATA.
TOTAL=$((TOTAL + 1))
PROJ="$PROJ" OUT="$OUT/regression" APPDATA="$ISO/regression" BIN="$BIN" \
	bash "${SCRIPT_DIR}/../issue-25/run_regression.sh" \
	> "$OUT/regression_sweep.stdout.log" 2> "$OUT/regression_sweep.stderr.log"
code=$?
printf '%s\n' "$code" > "$OUT/regression_sweep.exit"
NAMES+=("regression_sweep")
CODES+=("$code")
if [ "$code" -eq 0 ]; then
	printf '[PASS] %-18s exit=%s\n' "regression_sweep" "$code"
else
	FAILED=$((FAILED + 1))
	printf '[FAIL] %-18s exit=%s stdout=%s stderr=%s\n' "regression_sweep" "$code" \
		"$OUT/regression_sweep.stdout.log" "$OUT/regression_sweep.stderr.log"
fi

echo "--- summary (verdict = child exit code, not log text) ---"
for i in "${!NAMES[@]}"; do
	if [ "${CODES[$i]}" -eq 0 ]; then verdict="PASS"; else verdict="FAIL"; fi
	printf '%-4s %-18s exit=%s\n' "$verdict" "${NAMES[$i]}" "${CODES[$i]}"
done
if [ "$FAILED" -ne 0 ]; then
	printf 'ISSUE30 SWEEP FAIL: %s of %s stages exited non-zero\n' "$FAILED" "$TOTAL"
	exit 1
fi
printf 'ISSUE30 SWEEP PASS: all %s stages exited 0\n' "$TOTAL"
exit 0
