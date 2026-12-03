#!/usr/bin/env bash
# Issue #25 evidence sweep: the 15 suites also used by the Issue #21 / Issue #16
# runs, executed against an isolated Godot user data directory.
#
# Godot 4.7.2 has no --user-data-dir flag, so isolation is done by pointing
# APPDATA at a throwaway directory for the child process. Godot derives user://
# from it, which keeps `persistence_test --uf-persist-mode=full` (known to
# overwrite user://saves/default) away from the real save slots.
#
# Exit status is the contract of this script:
#   * every suite's own exit code is captured and kept (stdout, stderr and a
#     `<name>.exit` file);
#   * any non-zero suite makes the whole run exit 1, and the summary names it;
#   * only an all-zero run exits 0.
# The verdict is never derived from a marker string inside a log; the marker
# line is printed as context only.
#
# Usage:
#   PROJ=/path/to/checkout/godot OUT=/path/to/evidence/regression \
#     APPDATA=/tmp/uf-sweep bash run_regression.sh
set -u

BIN="${BIN:-D:/工具/Godot_v4.7.2-stable_win64_console.exe}"
PROJ="${PROJ:-E:/Unbroken-Frontier-25/godot}"
OUT="${OUT:-$(cd "$(dirname "$0")" && pwd)/regression}"
mkdir -p "$OUT"
cd "$PROJ" || exit 1

SUITE_NAMES=()
SUITE_CODES=()
FAILED=0
TOTAL=0

echo "APPDATA=${APPDATA:-<unset>}"
echo "OUT=$OUT"
echo "HEAD=$(git -C .. rev-parse HEAD)"
echo "engine=$("$BIN" --version 2>&1 | head -1)"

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
	# Keep the exit code in three places: the per-suite log (as before), its own
	# file, and the in-memory summary.
	printf '\nexit=%s\n' "$code" >> "$OUT/$name.stdout.log"
	printf '%s\n' "$code" > "$OUT/$name.exit"
	SUITE_NAMES+=("$name")
	SUITE_CODES+=("$code")
	if [ "$code" -eq 0 ]; then
		printf '[PASS] %s exit=%s\n' "$name" "$code"
	else
		FAILED=$((FAILED + 1))
		printf '[FAIL] %s exit=%s stdout=%s stderr=%s\n' \
			"$name" "$code" "$OUT/$name.stdout.log" "$OUT/$name.stderr.log"
	fi
	# `run` must not end on a command whose status could be mistaken for the
	# suite's own: the caller only ever reads the arrays above.
	return 0
}

run eco_full no res://scenes/dev/plant_ecology_test.tscn --uf-eco-mode=full --uf-mvp-hud
run eco_legacy no res://scenes/dev/plant_ecology_test.tscn --uf-eco-mode=legacy --uf-mvp-hud --uf-save-slot=eco_legacy --uf-autoload-save
run eco_broken no res://scenes/dev/plant_ecology_test.tscn --uf-eco-mode=broken --uf-mvp-hud --uf-save-slot=eco_broken --uf-autoload-save
run eco_shot no res://scenes/dev/plant_ecology_test.tscn --uf-eco-mode=shot --uf-mvp-hud --uf-eco-shot-prefix="$OUT/eco_"

run sd01_full yes res://scenes/dev/autonomous_work_test.tscn --uf-work-mode=full
run sd01_verify yes res://scenes/dev/autonomous_work_test.tscn --uf-save-slot=work_a --uf-autoload-save --uf-work-mode=verify
run sd01_broken yes res://scenes/dev/autonomous_work_test.tscn --uf-save-slot=work_bad --uf-autoload-save --uf-work-mode=broken
run sd01_dup yes res://scenes/dev/autonomous_work_duplicate_test.tscn --uf-work-mode=dup
run sd01_shot no res://scenes/dev/autonomous_work_test.tscn --uf-work-mode=shot --uf-mvp-hud --uf-work-shot-prefix="$OUT/sd01_"
run mvp01_auto yes res://scenes/dev/colony_exploration_test.tscn --uf-mvp-auto --uf-save-slot=mvp01_auto
run clock_full yes res://scenes/dev/simulation_clock_test.tscn --uf-clock-mode=full
run nav_full yes res://scenes/dev/navigation_test.tscn
run mvp02a_persist yes res://scenes/dev/persistence_test.tscn --uf-persist-mode=full --uf-mvp-speed=2400
run mvp02b_ore yes res://scenes/dev/ore_loop_test.tscn --uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400
run mvp02c_a yes res://scenes/dev/building_research_test.tscn --uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400

echo "--- summary (verdict = child exit code, not log text) ---"
for i in "${!SUITE_NAMES[@]}"; do
	name="${SUITE_NAMES[$i]}"
	code="${SUITE_CODES[$i]}"
	if [ "$code" -eq 0 ]; then
		verdict="PASS"
	else
		verdict="FAIL"
	fi
	marker="$(grep -E '\[[A-Z0-9_]+_RESULT\]' "$OUT/$name.stdout.log" 2>/dev/null | tail -1)"
	printf '%-4s %-18s exit=%-3s %s\n' "$verdict" "$name" "$code" "$marker"
done

if [ "$FAILED" -ne 0 ]; then
	printf 'REGRESSION FAIL: %s of %s suites exited non-zero\n' "$FAILED" "$TOTAL"
	exit 1
fi
printf 'REGRESSION PASS: all %s suites exited 0\n' "$TOTAL"
exit 0
