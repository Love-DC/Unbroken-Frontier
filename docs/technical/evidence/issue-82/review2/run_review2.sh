#!/usr/bin/env bash
# PR #83 third review round acceptance. One Godot process per suite, each with its own
# APPDATA profile, stdout/stderr log and recorded exit code. The `--` separator
# is mandatory: without it the engine consumes driver arguments and the driver
# silently waits forever.
set -u
BIN="${UF_GODOT:-/d/工具/Godot_v4.7.2-stable_win64_console.exe}"
ROOT="${UF_ROOT:-E:/UF-issue82}"
PROJ="$ROOT/godot"
EV="$ROOT/docs/technical/evidence/issue-82/review2"
RUNS="$EV/runs"
ISO="$ROOT/.evidence/review2-iso"
HEAD="$(git -C "$ROOT" rev-parse HEAD)"
LIMIT="${UF_TIMEOUT:-420}"
mkdir -p "$RUNS" "$ISO"
printf '%s\n' "$HEAD" > "$EV/code-head.txt"
"$BIN" --version > "$EV/godot-version.txt" 2>&1

run() { # <name> <profile-tag> <scene-or-flag> [args...]
  local name="$1"; shift
  local tag="$1"; shift
  local profile="$ISO/$tag"; mkdir -p "$profile"
  local code=0
  APPDATA="$profile" timeout "$LIMIT" "$BIN" --headless --path "$PROJ" "$@" \
    > "$RUNS/$name.stdout.log" 2> "$RUNS/$name.stderr.log" || code=$?
  printf '%s\n' "$code" > "$RUNS/$name.exit"
  printf '%-32s exit=%s\n' "$name" "$code"
}

# New and directly affected suites. `fauna_full` writes the fixture consumed by
# `fauna_persist`, so those two share one profile.
run fauna_full fauna res://scenes/dev/fauna_ecology_test.tscn -- \
  --uf-fauna-mode=full --uf-suite-id=fauna_full --uf-head="$HEAD"
run fauna_persist fauna res://scenes/dev/fauna_ecology_test.tscn -- \
  --uf-fauna-mode=persist_read --uf-save-slot=fauna_persist --uf-autoload-save \
  --uf-suite-id=fauna_persist --uf-head="$HEAD"
run fauna_migration fauna res://scenes/dev/fauna_ecology_test.tscn -- \
  --uf-fauna-mode=migration --uf-suite-id=fauna_migration --uf-head="$HEAD"

# Official world scene GUI evidence (real window, not headless).
local_code=0
APPDATA="$ISO/shot" timeout "$LIMIT" "$BIN" --path "$PROJ" \
  res://scenes/dev/fauna_world_shot.tscn -- \
  --uf-fauna-shot-prefix="$RUNS/fw_" --uf-head="$HEAD" \
  > "$RUNS/fauna_world_shot.stdout.log" 2> "$RUNS/fauna_world_shot.stderr.log" || local_code=$?
printf '%s\n' "$local_code" > "$RUNS/fauna_world_shot.exit"
printf '%-32s exit=%s\n' fauna_world_shot "$local_code"

# Regressions that touch the changed code paths.
run plant_full plant res://scenes/dev/plant_ecology_test.tscn --uf-eco-mode=full
run tree_loop tree res://scenes/dev/tree_loop_test.tscn
run persistence save res://scenes/dev/persistence_test.tscn
run world_streaming stream res://scenes/dev/world_streaming_test.tscn
run simulation_clock clock res://scenes/dev/simulation_clock_test.tscn
run colony_exploration explore res://scenes/dev/colony_exploration_test.tscn -- --uf-mvp-auto
run ore_loop_documented ore res://scenes/dev/ore_loop_test.tscn -- \
  --uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400
run building_research_documented build res://scenes/dev/building_research_test.tscn -- \
  --uf-02c-mode=full --uf-save-slot=mvp02c_a
run work_identity_roster roster res://scenes/dev/work_identity_roster_test.tscn -- \
  --uf-identity-mode=roster

# Baseline-red controls (unchanged from c0dacf5, see issue-82 evidence).
run ground_items items res://scenes/dev/ground_items_test.tscn
run placement_legality place res://scenes/dev/placement_legality_test.tscn
