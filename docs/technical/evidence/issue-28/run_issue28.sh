#!/usr/bin/env bash
# Issue #28 / SDD-02 Phase 1 evidence sweep.
#
# Every stage runs a REAL Godot 4.7.2 process. The save round-trip and the
# v1/v2/v3 migration are deliberately split across processes: `prepare` and
# `migrate_write` write files to disk and exit, then `verify` / `migrate_read`
# / `migrate_reload` start fresh engines and read those files back.
#
# Godot has no --user-data-dir flag, so isolation is by APPDATA. The two
# cross-process chains must share one APPDATA each; the regression sweep uses
# its own directory so it cannot see the Issue #28 fixtures.
#
# Exit status is the only verdict: per-stage stdout/stderr and .exit files are
# kept, any non-zero stage fails the whole sweep.
set -u

BIN="${BIN:-D:/工具/Godot_v4.7.2-stable_win64_console.exe}"
PROJ="${PROJ:-E:/Unbroken-Frontier-28/godot}"
OUT="${OUT:-$(cd "$(dirname "$0")" && pwd)/issue28}"
ISO="${ISO:-E:/UF-iso/issue28}"
mkdir -p "$OUT" "$ISO"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$PROJ" || exit 1

HEAD_SHA="$(git -C .. rev-parse HEAD)"
echo "HEAD=$HEAD_SHA"
echo "engine=$("$BIN" --version 2>&1 | head -1)"
echo "OUT=$OUT"
echo "APPDATA(chain)=$ISO"

NAMES=()
CODES=()
FAILED=0
TOTAL=0

run() { # run <name> <appdata> <extra godot args...>
	local name="$1" appdata="$2"
	shift 2
	TOTAL=$((TOTAL + 1))
	APPDATA="$appdata" "$BIN" --path . "$@" > "$OUT/$name.stdout.log" 2> "$OUT/$name.stderr.log"
	local code=$?
	printf '%s\n' "$code" > "$OUT/$name.exit"
	NAMES+=("$name")
	CODES+=("$code")
	if [ "$code" -eq 0 ]; then
		printf '[PASS] %s exit=%s\n' "$name" "$code"
	else
		FAILED=$((FAILED + 1))
		printf '[FAIL] %s exit=%s stdout=%s stderr=%s\n' "$name" "$code" \
			"$OUT/$name.stdout.log" "$OUT/$name.stderr.log"
	fi
	return 0
}

SCENE="res://scenes/dev/ground_items_test.tscn"
run unit                    "$ISO/unit"      --headless "$SCENE" -- --uf-items-mode=unit --uf-head="$HEAD_SHA"
run prepare_save            "$ISO/roundtrip" --headless "$SCENE" -- --uf-save-slot=issue28_gui --uf-items-mode=prepare --uf-head="$HEAD_SHA"
run verify_restart          "$ISO/roundtrip" --headless "$SCENE" -- --uf-items-mode=verify --uf-head="$HEAD_SHA"
run migrate_write_v123      "$ISO/migrate"   --headless "$SCENE" -- --uf-items-mode=migrate_write --uf-head="$HEAD_SHA"
# Keep the raw v1/v2/v3 files before any reader rewrites them, so the evidence
# contains a real before/after pair rather than two copies of the v4 file.
mkdir -p "$OUT/migration_samples"
for v in 1 2 3; do
	cp "$ISO/migrate/Godot/app_userdata/Unbroken Frontier/saves/issue28_v$v/world.json" \
		"$OUT/migration_samples/before_v$v.json" 2>/dev/null || true
done
cp "$ISO/migrate/Godot/app_userdata/Unbroken Frontier/saves/issue28_v1_true/world.json" \
	"$OUT/migration_samples/before_v1_true.json" 2>/dev/null || true
run migrate_read_v123       "$ISO/migrate"   --headless "$SCENE" -- --uf-items-mode=migrate_read --uf-head="$HEAD_SHA"
run migrate_reload_v4       "$ISO/migrate"   --headless "$SCENE" -- --uf-items-mode=migrate_reload --uf-head="$HEAD_SHA"
for v in 1 2 3; do
	cp "$ISO/migrate/Godot/app_userdata/Unbroken Frontier/saves/issue28_v$v/world.json" \
		"$OUT/migration_samples/after_v$v.json" 2>/dev/null || true
done
cp "$ISO/migrate/Godot/app_userdata/Unbroken Frontier/saves/issue28_v1_true/world.json" \
	"$OUT/migration_samples/after_v1_true.json" 2>/dev/null || true
run screenshot              "$ISO/shot"      "$SCENE" --resolution 1280x720 --position 40,40 -- --uf-items-mode=shot --uf-shot-path="$OUT/ground_items.png" --uf-head="$HEAD_SHA"

# Existing 15-suite sweep, unchanged parameters, separate isolated user data.
TOTAL=$((TOTAL + 1))
PROJ="$PROJ" OUT="$OUT/regression" APPDATA="$ISO/regression" \
	bash "${SCRIPT_DIR}/../issue-25/run_regression.sh" \
	> "$OUT/regression_sweep.stdout.log" 2> "$OUT/regression_sweep.stderr.log"
code=$?
printf '%s\n' "$code" > "$OUT/regression_sweep.exit"
NAMES+=("regression_sweep")
CODES+=("$code")
if [ "$code" -eq 0 ]; then
	printf '[PASS] regression_sweep exit=%s\n' "$code"
else
	FAILED=$((FAILED + 1))
	printf '[FAIL] regression_sweep exit=%s stdout=%s stderr=%s\n' "$code" \
		"$OUT/regression_sweep.stdout.log" "$OUT/regression_sweep.stderr.log"
fi

echo "--- summary (verdict = child exit code, not log text) ---"
for i in "${!NAMES[@]}"; do
	if [ "${CODES[$i]}" -eq 0 ]; then verdict="PASS"; else verdict="FAIL"; fi
	printf '%-4s %-22s exit=%s\n' "$verdict" "${NAMES[$i]}" "${CODES[$i]}"
done
if [ "$FAILED" -ne 0 ]; then
	printf 'ISSUE28 SWEEP FAIL: %s of %s stages exited non-zero\n' "$FAILED" "$TOTAL"
	exit 1
fi
printf 'ISSUE28 SWEEP PASS: all %s stages exited 0\n' "$TOTAL"
exit 0
