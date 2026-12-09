#!/usr/bin/env bash
# MVP-05-B local acceptance (Issue #77): wood workshop, plank, production work.
set -u
source "${UF_HELPERS:-E:/UF-PR-Validation/ux02-helpers.sh}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
W="$(cd "$HERE/../../../.." && pwd -W)"
EV="$W/docs/technical/evidence/issue-77-local-acceptance/runs/head-$(git -C "$W" rev-parse --short=12 HEAD)"
ISO="${UF_ISOLATION_ROOT:-E:/UF-PR-Validation/uf77-iso}-$(date +%H%M%S)-$$"
UF_SHOT_PREFIX="issue77"
uf_init "$W" "$EV" "$ISO"
git -C "$W" rev-parse HEAD > "$EV/head.txt"
"$BIN" --version > "$EV/godot-version.txt" 2>&1
UF_HEAD="$(git -C "$W" rev-parse HEAD)"
UF_VERSION="$(cat "$EV/godot-version.txt")"

uf_report_raw() {
  local name="$1"
  local summary
  summary="$(uf_summary "$name")"
  printf '%-42s %s\n' "$name" "$summary"
  if [[ "$summary" != PASS* ]]; then
    printf 'FAILED_SUITE=%s\n' "$name" >> "$UF_EV/failures.txt"
  fi
}

uf_import

# --- MVP-05-B behaviour -----------------------------------------------------
uf_suite production_full res://scenes/dev/production_test.tscn --uf-production-mode=full

# Cross-process: one process writes a slot and quits, a second one reads it.
uf_raw production_prepare production_restart --headless --path "$W/godot" \
  res://scenes/dev/production_test.tscn -- --uf-production-mode=prepare --uf-suite-id=production_prepare
uf_raw production_verify production_restart --headless --path "$W/godot" \
  res://scenes/dev/production_test.tscn -- --uf-production-mode=verify --uf-autoload-save \
  --uf-save-slot=mvp05b_production --uf-suite-id=production_verify
uf_report_raw production_prepare
uf_report_raw production_verify

# Non-first carrier: real storage -> cargo on Colonist1, then a fresh process
# where the earlier stable id is evaluated first but must not take the job.
uf_raw carrier_prepare carrier_recovery --headless --path "$W/godot" \
  res://scenes/dev/production_test.tscn -- --uf-production-mode=carrier_prepare \
  --uf-save-slot=mvp05b_carrier_recovery --uf-suite-id=carrier_prepare
uf_raw carrier_verify carrier_recovery --headless --path "$W/godot" \
  res://scenes/dev/production_test.tscn -- --uf-production-mode=carrier_verify \
  --uf-autoload-save --uf-save-slot=mvp05b_carrier_recovery --uf-suite-id=carrier_verify
uf_report_raw carrier_prepare
uf_report_raw carrier_verify

# Derived HUD status across a single real log, and invalid/unreachable logistics.
uf_suite status_one_log       res://scenes/dev/production_test.tscn --uf-production-mode=status_one_log
uf_suite logistics_negative   res://scenes/dev/production_test.tscn --uf-production-mode=logistics_negative
uf_suite multi_storage        res://scenes/dev/production_test.tscn --uf-production-mode=multi_storage
uf_suite storage_scan         res://scenes/dev/production_test.tscn --uf-production-mode=storage_scan
uf_suite workshop_fair        res://scenes/dev/production_test.tscn --uf-production-mode=workshop_fair
# One loaded crate shared by two benches, nine benches against the cap of 8, and
# one bench owning six blocked crates next to a bench with a reachable one.
uf_suite workshop_single_crate res://scenes/dev/production_test.tscn --uf-production-mode=workshop_single_crate
uf_suite workshop_overflow     res://scenes/dev/production_test.tscn --uf-production-mode=workshop_overflow
uf_suite workshop_tail_window  res://scenes/dev/production_test.tscn --uf-production-mode=workshop_tail_window
uf_suite colonist_label       res://scenes/dev/production_test.tscn --uf-production-mode=colonist_label

# --- real game entry --------------------------------------------------------
# Boots the project's own main scene (main menu -> colony_world), not the dev
# scene the two GUI suites below use. The autoload is inert without the flag.
mkdir -p "$EV/entry_smoke/shots"
UF_TIMEOUT=900 uf_raw entry_smoke entry_smoke --path "$W/godot" --windowed \
  --resolution 1280x720 --position 0,0 -- --uf-entry-smoke \
  --uf-entry-shot-prefix="$EV/entry_smoke/shots/issue77_entry_" --uf-suite-id=entry_smoke
uf_report_raw entry_smoke
grep '^\[ENTRY_WINDOW\]' "$EV/entry_smoke.stdout.log" > "$EV/entry_smoke.window.txt" 2>/dev/null

# --- real GUI ---------------------------------------------------------------
mkdir -p "$EV/gui_1280x720/shots" "$EV/gui_900x600/shots"
uf_gui gui_1280x720 1280x720 res://scenes/dev/production_test.tscn --uf-production-mode=gui
uf_gui gui_900x600   900x600 res://scenes/dev/production_test.tscn --uf-production-mode=gui

# --- existing regressions ---------------------------------------------------
uf_suite headless_storage            res://scenes/dev/storage_test.tscn --uf-storage-mode=full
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
uf_suite headless_work_identity      res://scenes/dev/work_identity_test.tscn
uf_suite headless_readability        res://scenes/dev/readability_test.tscn
uf_suite headless_art_scene          res://scenes/dev/art_scene_test.tscn

uf_finalize
