#!/usr/bin/env bash
# Issue #25 evidence sweep: the 15 suites also used by the Issue #21 / Issue #16
# runs, executed against an isolated Godot user data directory.
#
# Godot 4.7.2 has no --user-data-dir flag, so isolation is done by pointing
# APPDATA at a throwaway directory for the child process. Godot derives user://
# from it, which keeps `persistence_test --uf-persist-mode=full` (known to
# overwrite user://saves/default) away from the real save slots.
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

echo "APPDATA=$APPDATA"
echo "HEAD=$(git -C .. rev-parse HEAD)"
echo "engine=$("$BIN" --version 2>&1 | head -1)"

run() { # run <name> <headless:yes|no> <scene> [args...]
	local name="$1" hl="$2" scene="$3"
	shift 3
	if [ "$hl" = "yes" ]; then
		"$BIN" --headless --path . "$scene" -- "$@" > "$OUT/$name.stdout.log" 2> "$OUT/$name.stderr.log"
	else
		"$BIN" --path . "$scene" -- "$@" > "$OUT/$name.stdout.log" 2> "$OUT/$name.stderr.log"
	fi
	local code=$?
	printf '\nexit=%s\n' "$code" >> "$OUT/$name.stdout.log"
	printf '[%s] exit=%s\n' "$name" "$code"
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

echo "--- summary ---"
for f in "$OUT"/*.stdout.log; do
	printf '%-24s %s\n' "$(basename "$f" .stdout.log)" "$(grep -E '\[[A-Z0-9_]+_RESULT\]' "$f" | tail -1)"
done
