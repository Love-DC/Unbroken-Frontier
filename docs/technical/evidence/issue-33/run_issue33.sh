#!/usr/bin/env bash
# Issue #33 evidence sweep: real terrain atlas + building sprites.
#
# Each Godot stage is judged by BOTH its process exit code and exactly one
# non-zero, structured [UF_SUITE_RESULT]. The regression sub-runner applies
# the same contract to all 15 suites and preflights its ecology fixtures.
#
# Usage:
#   BIN=/path/to/godot PROJ=/path/to/checkout/godot OUT=/path/to/evidence/issue33 \
#     ISO=/tmp/uf-issue33 bash run_issue33.sh
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/../validate_suite_result.sh"

BIN="${BIN:-D:/工具/Godot_v4.7.2-stable_win64_console.exe}"
PROJ="${PROJ:-$(cd "$SCRIPT_DIR/../../../.." && pwd)/godot}"
OUT="${OUT:-$SCRIPT_DIR/issue33}"
ISO="${ISO:-/tmp/uf-issue33}"
SLOT="${SLOT:-issue33_gui}"

mkdir -p "$OUT" "$ISO" "$ISO/appdata"
export APPDATA="$ISO/appdata"
cd "$PROJ" || exit 1

HEAD="$(git -C .. rev-parse HEAD 2>/dev/null || echo unknown)"
echo "HEAD=$HEAD"
echo "PROJ=$PROJ"
echo "OUT=$OUT"
echo "ISO=$ISO"
echo "engine=$("$BIN" --version 2>&1 | head -1)"

FAILED=0
TOTAL=0
STAGE_NAMES=()
STAGE_CODES=()
STAGE_STATUS=()

# Import resources once before any test scene starts. An engine banner or an
# empty scene launch after a pending import can no longer masquerade as a test.
"$BIN" --headless --path . --import > "$OUT/import.stdout.log" 2> "$OUT/import.stderr.log"
IMPORT_CODE=$?
printf '%s\n' "$IMPORT_CODE" > "$OUT/import.exit"
if [ "$IMPORT_CODE" -ne 0 ]; then
	printf '[FAIL] Godot resource import exit=%s stdout=%s stderr=%s\n' "$IMPORT_CODE" "$OUT/import.stdout.log" "$OUT/import.stderr.log"
	exit 1
fi
echo "[PASS] Godot import completed (exit=$IMPORT_CODE)"

run() { # run <name> <headless:yes|no> <scene> [args...]
	local name="$1" hl="$2" scene="$3"
	shift 3
	local code=0 result_ok=0 status="FAIL"
	TOTAL=$((TOTAL + 1))
	if [ "$hl" = "yes" ]; then
		"$BIN" --headless --path . "$scene" -- "$@" "--uf-head=$HEAD" "--uf-suite-id=$name" > "$OUT/$name.stdout.log" 2> "$OUT/$name.stderr.log"
	else
		"$BIN" --path . "$scene" -- "$@" "--uf-head=$HEAD" "--uf-suite-id=$name" > "$OUT/$name.stdout.log" 2> "$OUT/$name.stderr.log"
	fi
	code=$?
	printf '%s\n' "$code" > "$OUT/$name.exit"
	if validate_suite_result "$name" "$code" "$OUT/$name.stdout.log" > "$OUT/$name.validate.stdout.log" 2> "$OUT/$name.validate.stderr.log"; then
		result_ok=1
	fi
	if [ "$code" -eq 0 ] && [ "$result_ok" -eq 1 ]; then
		status="PASS"
		printf '[PASS] %s exit=%s\n' "$name" "$code"
	else
		FAILED=$((FAILED + 1))
		printf '[FAIL] %s exit=%s result_valid=%s stdout=%s stderr=%s\n' "$name" "$code" "$result_ok" "$OUT/$name.stdout.log" "$OUT/$name.stderr.log"
	fi
	printf '\nexit=%s result_valid=%s\n' "$code" "$result_ok" >> "$OUT/$name.stdout.log"
	STAGE_NAMES+=("$name")
	STAGE_CODES+=("$code")
	STAGE_STATUS+=("$status")
	return 0
}

mkdir -p "$OUT/shots"
run art_unit yes "res://scenes/dev/art_assets_test.tscn" --uf-art-mode=unit --uf-head="$HEAD"
run art_scene yes "res://scenes/dev/art_scene_test.tscn" --uf-art-mode=scene --uf-save-slot="$SLOT"
run art_shot no "res://scenes/dev/art_shot_test.tscn" --uf-art-mode=shot --uf-save-slot="${SLOT}_shot" --uf-art-shot-prefix="$OUT/shots/"

mkdir -p "$OUT/regression"
BIN="$BIN" PROJ="$PROJ" OUT="$OUT/regression" APPDATA="$ISO/regression" IMPORT_DONE=1 \
	bash "$SCRIPT_DIR/../issue-25/run_regression.sh" > "$OUT/regression.log" 2>&1
code=$?
printf '%s\n' "$code" > "$OUT/regression.exit"
TOTAL=$((TOTAL + 1))
if [ "$code" -eq 0 ]; then
	STAGE_STATUS+=("PASS")
	printf '[PASS] regression exit=%s\n' "$code"
else
	FAILED=$((FAILED + 1))
	STAGE_STATUS+=("FAIL")
	printf '[FAIL] regression exit=%s log=%s\n' "$code" "$OUT/regression.log"
fi
STAGE_NAMES+=("regression")
STAGE_CODES+=("$code")

echo "--- summary (process exit + structured assertion report required) ---"
for i in "${!STAGE_NAMES[@]}"; do
	printf '%-7s %-12s exit=%s\n' "${STAGE_STATUS[$i]}" "${STAGE_NAMES[$i]}" "${STAGE_CODES[$i]}"
done

if [ "$FAILED" -ne 0 ] || [ "$TOTAL" -ne 4 ]; then
	printf 'ISSUE33 SWEEP FAIL: failed=%s stages=%s expected_stages=4 (head=%s)\n' "$FAILED" "$TOTAL" "$HEAD"
	exit 1
fi
printf 'ISSUE33 SWEEP PASS: all %s stages and nested regression contract passed (head=%s)\n' "$TOTAL" "$HEAD"
exit 0
