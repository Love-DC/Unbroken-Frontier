#!/usr/bin/env bash
# Issue #82 (MVP-06A wild herbivore ecology) acceptance runner.
#
# One Godot process per suite, each with its own APPDATA profile, its own
# stdout/stderr log and its own recorded exit code. Nothing is aggregated in
# memory, so a suite that crashes cannot hide another suite's output.
#
# The committed evidence was produced by per-batch variants of exactly these
# invocations (see commands.txt, commands-rest.txt, commands-tail.txt,
# commands-documented.txt). This consolidated script is for reproduction.
# Every process is wrapped in `timeout` only because a handful of suites are
# known to linger in engine shutdown on this machine; none of the committed runs
# actually hit the timeout (all recorded codes are 0, never 124).
#
#   usage: ./run_acceptance.sh [--with-baseline]
set -u

BIN="${UF_GODOT:-/d/工具/Godot_v4.7.2-stable_win64_console.exe}"
ROOT="${UF_ROOT:-E:/UF-issue82}"
PROJ="$ROOT/godot"
EV="$ROOT/docs/technical/evidence/issue-82"
RUNS="$EV/runs"
ISO="$ROOT/.evidence/iso"
BASE="${UF_BASELINE:-E:/UF-base}"
LIMIT="${UF_TIMEOUT:-420}"

mkdir -p "$RUNS" "$ISO"
git -C "$ROOT" rev-parse HEAD > "$EV/checkout-head.txt"
"$BIN" --version > "$EV/godot-version.txt" 2>&1
git -C "$ROOT" status --short > "$EV/worktree-status.txt" 2>&1

run() { # <name> <profile-tag> <project-path> <args...>
  local name="$1"; shift
  local tag="$1"; shift
  local path="$1"; shift
  local profile="$ISO/$tag"
  mkdir -p "$profile"
  local code=0
  APPDATA="$profile" timeout "$LIMIT" "$BIN" --path "$path" "$@" \
    > "$RUNS/$name.stdout.log" 2> "$RUNS/$name.stderr.log" || code=$?
  printf '%s\n' "$code" > "$RUNS/$name.exit"
  printf '%-32s exit=%s  ' "$name" "$code"
  grep -oE '^\[(UF_SUITE_RESULT|FAUNA|FAUNA_PERSIST|FAUNA_MIGRATION|FAUNA_WORLD_SHOT|ISSUE28_RESULT|ISSUE34A_RESULT|PLACEMENT_LEGALITY_RESULT|CARGO_RESULT|MVP03B_HAUL_RESULT|MVP03_HUD_RESULT|UX01_RESULT|IDENTITY_RESULT|IDENTITY_ROSTER|FOOD_RESULT|REST_RESULT|READ_RESULT|CAMERA\] SUMMARY|SWEEP_RESULT|TILE_BUDGET_RESULT).*' \
    "$RUNS/$name.stdout.log" | tail -1
  return 0
}

echo "== engine =="
run import issue82_import "$PROJ" --headless --import

echo "== fauna (this slice) =="
FAUNA="res://scenes/dev/fauna_ecology_test.tscn"
run fauna_full issue82_fauna "$PROJ" --headless "$FAUNA" -- \
  --uf-fauna-mode=full --uf-suite-id=fauna_full --uf-head=d6b5366

# Second process: load the slot the `full` run wrote and compare item by item.
run fauna_persist issue82_fauna "$PROJ" --headless "$FAUNA" -- \
  --uf-fauna-mode=persist_read --uf-save-slot=fauna_persist --uf-autoload-save \
  --uf-suite-id=fauna_persist --uf-head=d6b5366

run fauna_migration issue82_fauna "$PROJ" --headless "$FAUNA" -- \
  --uf-fauna-mode=migration --uf-suite-id=fauna_migration --uf-head=d6b5366

# Real window: screenshots of the official colony_world.tscn, not a mock scene.
run fauna_world_shot issue82_shot "$PROJ" res://scenes/dev/fauna_world_shot.tscn -- \
  --uf-fauna-shot-prefix="$RUNS/fw_"

echo "== affected regressions =="
reg() { # <name> <scene> [driver args...]
  local name="$1"; shift
  local scene="$1"; shift
  # Arguments meant for the driver must follow a standalone "--"; anything placed
  # before it is consumed by the engine and the driver silently never starts.
  local extra=()
  [ "$#" -gt 0 ] && extra=("--" "$@")
  run "$name" "reg_$name" "$PROJ" --headless "res://scenes/dev/$scene.tscn" "${extra[@]}"
}

reg plant_full plant_ecology_test --uf-eco-mode=full
reg tree_loop tree_loop_test
reg ground_items ground_items_test
reg persistence persistence_test
reg world_streaming world_streaming_test
reg simulation_clock simulation_clock_test
reg colony_exploration colony_exploration_test --uf-mvp-auto
reg player_hud player_hud_test
reg ux01 ux01_test
reg work_identity work_identity_test
reg storage storage_test
reg haul haul_test
reg cargo cargo_test
reg autonomous_work autonomous_work_test
reg navigation navigation_test
reg camera_control camera_control_test
reg rest_loop rest_loop_test
reg food_loop food_loop_test
reg readability readability_test
reg tile_budget tile_budget_test
reg art_assets art_assets_test
reg placement_legality placement_legality_test

echo "== documented invocations (bare argv is invalid for these three) =="
reg ore_loop_documented ore_loop_test --uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400
reg building_research_documented building_research_test --uf-02c-mode=full --uf-save-slot=mvp02c_a
reg work_identity_roster work_identity_roster_test --uf-identity-mode=roster
# Keep the bare-argv runs too: their single failure is the parameter problem this
# section documents, and reviewers should be able to see both sides.
reg ore_loop ore_loop_test
reg building_research building_research_test

if [ "${1:-}" = "--with-baseline" ]; then
  echo "== baseline control (unmodified $BASE) =="
  for pair in "base_ground_items:ground_items_test" "base_placement_legality:placement_legality_test"; do
    name="${pair%%:*}"
    scene="${pair##*:}"
    run "$name" "base_$name" "$BASE/godot" --headless "res://scenes/dev/$scene.tscn"
  done
  echo "-- [FAIL] diff against this branch (both must be empty) --"
  for name in ground_items placement_legality; do
    printf '[%s] ' "$name"
    diff <(grep -E '^\[FAIL\]' "$RUNS/$name.stdout.log") \
         <(grep -E '^\[FAIL\]' "$RUNS/base_$name.stdout.log") && echo "identical"
  done
fi

python "$EV/build_matrix.py"
echo
echo "DONE — matrix: $RUNS/suite_matrix.json"
