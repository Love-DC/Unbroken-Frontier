#!/usr/bin/env bash
# MVP-05A local acceptance (Issue #74): storage + physical hauling.
set -u
source "E:/UF-PR-Validation/ux02-helpers.sh"

W="E:/UF-PR-Validation/mvp05a-storage"
EV="$W/docs/technical/evidence/issue-74-local-acceptance/runs/head-$(git -C "$W" rev-parse --short=12 HEAD)"
ISO="E:/UF-PR-Validation/mvp05a-iso-$(date +%H%M%S)"
UF_SHOT_PREFIX="issue74"
uf_init "$W" "$EV" "$ISO"
git -C "$W" rev-parse HEAD > "$EV/head.txt"
"$BIN" --version > "$EV/godot-version.txt" 2>&1
UF_HEAD="$(git -C "$W" rev-parse HEAD)"
UF_VERSION="$(cat "$EV/godot-version.txt")"

uf_import

# --- MVP-05-A behaviour -----------------------------------------------------
uf_suite storage_full res://scenes/dev/storage_test.tscn --uf-storage-mode=full

# Cross-process: one process writes a slot and quits, a second one reads it.
uf_raw storage_prepare storage_restart --headless --path "$W/godot" \
  res://scenes/dev/storage_test.tscn -- --uf-storage-mode=prepare --uf-suite-id=storage_prepare
uf_raw storage_verify storage_restart --headless --path "$W/godot" \
  res://scenes/dev/storage_test.tscn -- --uf-storage-mode=verify --uf-autoload-save \
  --uf-save-slot=mvp05a_storage --uf-suite-id=storage_verify

# --- real GUI ---------------------------------------------------------------
mkdir -p "$EV/gui_1280x720/shots" "$EV/gui_900x600/shots"
uf_gui gui_1280x720 1280x720 res://scenes/dev/storage_test.tscn --uf-storage-mode=gui
uf_gui gui_900x600   900x600 res://scenes/dev/storage_test.tscn --uf-storage-mode=gui

# --- existing regressions ---------------------------------------------------
uf_suite headless_haul               res://scenes/dev/haul_test.tscn
uf_suite headless_cargo              res://scenes/dev/cargo_test.tscn
uf_suite headless_build              res://scenes/dev/build_test.tscn
uf_suite headless_building_research  res://scenes/dev/building_research_test.tscn --uf-02c-mode=full --uf-save-slot=mvp02c_a
uf_suite headless_persistence        res://scenes/dev/persistence_test.tscn
uf_suite headless_food_loop          res://scenes/dev/food_loop_test.tscn
uf_suite headless_rest_loop          res://scenes/dev/rest_loop_test.tscn
uf_suite headless_autonomous_work    res://scenes/dev/autonomous_work_test.tscn
uf_suite headless_player_hud         res://scenes/dev/player_hud_test.tscn
uf_suite headless_simulation_clock   res://scenes/dev/simulation_clock_test.tscn
uf_suite headless_ground_items       res://scenes/dev/ground_items_test.tscn
uf_suite headless_placement_legality res://scenes/dev/placement_legality_test.tscn

uf_finalize
