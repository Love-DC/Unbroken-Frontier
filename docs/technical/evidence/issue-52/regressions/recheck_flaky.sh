#!/usr/bin/env bash
# Focused re-run of the three DIFF suites from the 7a367e2 two-tree "all"
# regression. Each tree is run several times with the SAME commands. Goal:
# show the same HEAD/tree flips green<->red (timing-sensitive pre-existing
# flakes), so they cannot be a regression from the roster-scroll change, which
# only touches player_hud.gd (a HUD display layer these suites never load).
set -u
ROOT="$1"
GODOT="$2"
OUT="$3"
mkdir -p "$OUT"

emit() {
	local tag="$1" log="$2" code="$3" summary
	summary=$(grep -oE "(total=[0-9]+ failed=[0-9]+|passed=[0-9]+/[0-9]+|ok=(true|false))" "$log" | tail -3 | tr '\n' ' ')
	printf '%s\texit=%s\t%s\n' "$tag" "$code" "$summary" | tee -a "$OUT/summary.txt"
}

# autonomous_work_test: 3 independent APPDATA sandboxes
for i in 1 2 3; do
	app="$OUT/app_auto$i"; rm -rf "$app"
	timeout 420 env APPDATA="$app" "$GODOT" --headless --path "$ROOT/godot" \
		res://scenes/dev/autonomous_work_test.tscn > "$OUT/auto$i.log" 2>&1
	emit "autonomous_work_run$i" "$OUT/auto$i.log" "$?"
done

# food_loop: 2 groups, each = full (writes fixture) + legacy (reads it)
for i in 1 2; do
	app="$OUT/app_food$i"; rm -rf "$app"
	timeout 420 env APPDATA="$app" "$GODOT" --headless --path "$ROOT/godot" \
		res://scenes/dev/food_loop_test.tscn -- --uf-save-slot=food_main \
		> "$OUT/food_full$i.log" 2>&1
	emit "food_full$i" "$OUT/food_full$i.log" "$?"
	timeout 420 env APPDATA="$app" "$GODOT" --headless --path "$ROOT/godot" \
		res://scenes/dev/food_loop_test.tscn -- \
		--uf-food-mode=legacy --uf-save-slot=food_legacy --uf-autoload-save \
		> "$OUT/food_legacy$i.log" 2>&1
	emit "food_legacy$i" "$OUT/food_legacy$i.log" "$?"
done

# rest_loop full: 2 independent sandboxes (energy=99.998 frame-timing assert)
for i in 1 2; do
	app="$OUT/app_rest$i"; rm -rf "$app"
	timeout 420 env APPDATA="$app" "$GODOT" --headless --path "$ROOT/godot" \
		res://scenes/dev/rest_loop_test.tscn -- --uf-save-slot=rest_main \
		> "$OUT/rest_full$i.log" 2>&1
	emit "rest_full$i" "$OUT/rest_full$i.log" "$?"
done
