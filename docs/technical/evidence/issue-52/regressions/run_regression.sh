#!/usr/bin/env bash
# Issue #52 regression harness.
#
# Runs the same command set against any tree so the feature branch and a clean
# baseline can be compared command-for-command. Every suite gets its own APPDATA
# sandbox, except the multi-process groups (food/rest), which must share one
# because the later modes read the fixture the first mode wrote.
#
# colony_exploration_test is deliberately absent: it stalls at
# "[vortarisecs] world created" under --headless on this machine, which the
# Issue #49 record already documents as pre-existing and unrelated.
#
# usage: run_regression.sh <repo-root> <godot-exe> <output-dir> [all|plain|groups]

set -u

ROOT="$1"
GODOT="$2"
OUT="$3"
SCOPE="${4:-all}"
mkdir -p "$OUT"

run() {
	local tag="$1" app="$2" scene="$3"
	shift 3
	timeout 420 env APPDATA="$app" "$GODOT" --headless --path "$ROOT/godot" \
		"res://scenes/dev/$scene.tscn" -- "$@" > "$OUT/$tag.log" 2>&1
	local code=$?
	local summary
	summary=$(grep -oE "(total=[0-9]+ failed=[0-9]+|passed=[0-9]+/[0-9]+|checks=[0-9]+|ok=(true|false))" \
		"$OUT/$tag.log" | tail -3 | tr '\n' ' ')
	if [ -z "$summary" ]; then
		summary="no-result-line"
	fi
	printf '%s\texit=%s\t%s\n' "$tag" "$code" "$summary" | tee -a "$OUT/summary.txt"
}

# scene[:mode]. autonomous_work_duplicate_test only has a "dup" mode: run in
# full mode it would exercise checks written for ids the scene does not have,
# which is why the older evidence records invoke it with --uf-work-mode=dup.
PLAIN="acceptance_test autonomous_work_test
autonomous_work_duplicate_test:dup art_scene_test build_test
building_research_test camera_control_test cargo_test ground_items_test haul_test
issue32_guidance_test navigation_test persistence_test placement_legality_test
plant_ecology_test player_hud_test readability_test simulation_clock_test
tile_budget_test tree_loop_test world_streaming_test ore_loop_test"

if [ "$SCOPE" != "groups" ]; then
	for entry in $PLAIN; do
		scene="${entry%%:*}"
		mode=""
		case "$entry" in
			*:*) mode="--uf-work-mode=${entry##*:}" ;;
		esac
		app="$OUT/app_$scene"
		rm -rf "$app"
		# shellcheck disable=SC2086
		run "$scene" "$app" "$scene" $mode
	done
fi

# Multi-process groups: one sandbox per group. The "full" run writes the
# migration fixtures and the save slots; the later modes start a new process
# autoloading the slot the full run prepared, exactly like a real game start.
if [ "$SCOPE" != "plain" ]; then
	for pair in "food:food_loop_test" "rest:rest_loop_test"; do
		flag="${pair%%:*}"
		scene="${pair##*:}"
		app="$OUT/app_${flag}_group"
		rm -rf "$app"
		run "${flag}_loop_full" "$app" "$scene" "--uf-save-slot=${flag}_main"
		for mode in legacy broken process; do
			run "${flag}_loop_$mode" "$app" "$scene" \
				"--uf-${flag}-mode=$mode" "--uf-save-slot=${flag}_$mode" "--uf-autoload-save"
		done
	done
fi
