#!/usr/bin/env bash
# Issue #33 evidence sweep: real terrain atlas + building sprites.
#
# Stages (each one is a separate Godot process, each one keeps stdout, stderr and
# its own exit code):
#   1. unit        -- asset integrity: atlas geometry, fog row, variants, PNG sizes,
#                     alpha, manifest agreement, deterministic variant function.
#   2. scene       -- the real colony_world.tscn: terrain rows, fog semantics,
#                     unload/reload stability, negative coordinates, bench sprite.
#   3. shot        -- real window: main menu -> Enter Colony -> screenshots.
#   4. regression  -- the 15 suites from Issue #21/#25 (819 assertions).
#
# The verdict is the child exit code, never a marker string inside a log.
#
# Usage:
#   BIN=/path/to/godot PROJ=/path/to/checkout/godot OUT=/path/to/evidence/issue33 \
#     ISO=/tmp/uf-issue33 bash run_issue33.sh
set -u

BIN="${BIN:-D:/工具/Godot_v4.7.2-stable_win64_console.exe}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJ="${PROJ:-$(cd "$SCRIPT_DIR/../../../.." && pwd)/godot}"
OUT="${OUT:-$SCRIPT_DIR/issue33}"
ISO="${ISO:-/tmp/uf-issue33}"
SLOT="${SLOT:-issue33_gui}"

mkdir -p "$OUT" "$ISO" "$ISO/appdata"
# Isolate user:// for *every* stage, not just the regression sweep: Godot writes
# its own log into user://logs and rotates five of them, which would otherwise
# touch the real player profile.
export APPDATA="$ISO/appdata"
cd "$PROJ" || exit 1

HEAD="$(git -C .. rev-parse HEAD)"
echo "HEAD=$HEAD"
echo "PROJ=$PROJ"
echo "OUT=$OUT"
echo "ISO=$ISO"
echo "engine=$("$BIN" --version 2>&1 | head -1)"

FAILED=0
TOTAL=0

run() { # run <name> <headless:yes|no> <scene> [args...]
	local name="$1" hl="$2" scene="$3"
	shift 3
	local code=0
	TOTAL=$((TOTAL + 1))
	if [ "$hl" = "yes" ]; then
		"$BIN" --headless --path . "$scene" -- "$@" > "$OUT/$name.stdout.log" 2> "$OUT/$name.stderr.log"
	else
		"$BIN" --path . "$scene" -- "$@" > "$OUT/$name.stdout.log" 2> "$OUT/$name.stderr.log"
	fi
	code=$?
	printf '\nexit=%s\n' "$code" >> "$OUT/$name.stdout.log"
	printf '%s\n' "$code" > "$OUT/$name.exit"
	if [ "$code" -eq 0 ]; then
		printf '[PASS] %s exit=%s\n' "$name" "$code"
	else
		FAILED=$((FAILED + 1))
		printf '[FAIL] %s exit=%s stdout=%s stderr=%s\n' "$name" "$code" "$OUT/$name.stdout.log" "$OUT/$name.stderr.log"
	fi
	return 0
}

mkdir -p "$OUT/shots"
run art_unit yes "res://scenes/dev/art_assets_test.tscn" --uf-art-mode=unit --uf-head="$HEAD"
run art_scene yes "res://scenes/dev/art_scene_test.tscn" --uf-art-mode=scene --uf-head="$HEAD" --uf-save-slot="$SLOT"
run art_shot no "res://scenes/dev/art_shot_test.tscn" --uf-art-mode=shot --uf-head="$HEAD" --uf-save-slot="${SLOT}_shot" --uf-art-shot-prefix="$OUT/shots/"

mkdir -p "$OUT/regression"
BIN="$BIN" PROJ="$PROJ" OUT="$OUT/regression" APPDATA="$ISO/regression" \
	bash "$SCRIPT_DIR/../issue-25/run_regression.sh" > "$OUT/regression.log" 2>&1
code=$?
printf '%s\n' "$code" > "$OUT/regression.exit"
TOTAL=$((TOTAL + 1))
if [ "$code" -eq 0 ]; then
	printf '[PASS] regression exit=%s\n' "$code"
else
	FAILED=$((FAILED + 1))
	printf '[FAIL] regression exit=%s log=%s\n' "$code" "$OUT/regression.log"
fi

echo "--- summary (verdict = child exit code, not log text) ---"
for f in "$OUT"/*.exit; do
	name="$(basename "$f" .exit)"
	code="$(cat "$f")"
	if [ "$code" -eq 0 ]; then
		verdict="PASS"
	else
		verdict="FAIL"
	fi
	printf '%-4s %-12s exit=%s\n' "$verdict" "$name" "$code"
done

if [ "$FAILED" -ne 0 ]; then
	printf 'ISSUE33 SWEEP FAIL: %s of %s stages exited non-zero (head=%s)\n' "$FAILED" "$TOTAL" "$HEAD"
	exit 1
fi
printf 'ISSUE33 SWEEP PASS: all %s stages exited 0 (head=%s)\n' "$TOTAL" "$HEAD"
exit 0
