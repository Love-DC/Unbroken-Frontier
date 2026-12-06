# UX-01 test evidence (Issue #64)

Tested code commit: `4e34d8da72da5b467fb8cbac778684a0daa78afe`
Base: `aac4fc9c20de7555531aed4a97b6e0d6597bacb2`

## What changed

| File | Change |
| --- | --- |
| `godot/scripts/dev/colony_exploration.gd` | Adds `_inspect_target` / `_context_target`, draw-order hit testing, pure action queries, menu execution through existing commands, and modal-aware right-click dispatch. |
| `godot/scripts/ui/player_hud.gd` | Adds `InspectPanel` and a real `Button`-based `ContextMenu`; Esc/outside-click input isolation; no world mutation. |
| `godot/scripts/ui/player_text.gd` | Adds inspection lines/context notes and updates player-facing hints/help for menu-based commands. |
| `godot/localization/unbroken_frontier.csv` | Adds en/zh_CN/zh_TW/fr strings for inspection and context actions. CSV validated with Python `csv.reader`: 250 rows, 0 malformed rows. |
| `godot/scripts/dev/ux01_driver.gd`, `godot/scenes/dev/ux01_test.tscn`, `.uid` | New formal-scene acceptance driver. Boots `colony_world.tscn`, sends real viewport pointer/key events, seeds deterministic targets, and asserts 50 checks. |
| `godot/scripts/dev/acceptance_driver.gd` | Updates the existing MVP-03 flow for menu-based pickup/mining, waits for context targets to render, and verifies the menu action is dispatched. |

Exact diff from base: `ux01-code.patch`.

## UX-01 headless run

Command: `Godot --headless --path <project> res://scenes/dev/ux01_test.tscn -- --uf-ux01-mode=full`

Result: `exit=0`, `[UX01_RESULT] ok=true passed=50/50 mode=full`.
Log: `ux01_headless.log`.

Covered assertions include:

- `formal_scene_loaded`, `player_hud_bound`, `world_streamed`, `architect_closed_after_seed`.
- `colonist_click_selects_command_actor`, `colonist_is_inspect_target`, `colonist_inspection_is_visible`.
- `building_inspected`, `building_inspection_names_type`, `blueprint_inspected`.
- `ground_item_inspected`, `ground_item_shows_type_and_count`, `tile_inspected`, `tile_inspection_is_player_facing`.
- `actor_kept_when_inspecting_building|blueprint|item|tile`.
- `context_query_is_read_only`, `context_query_lists_mine`.
- `ore_menu_opened`, `ore_menu_has_real_button`, `mine_executed_through_existing_command`.
- `item_menu_lists_pickup`, `pickup_executed_through_existing_command`.
- `bench_menu_lists_research`, `building_menu_lists_demolish`, `research_executed_through_existing_command`.
- `tree_menu_has_no_chop_action`, `tree_menu_explains_automatic_chopping`.
- `wall_menu_lists_demolish`, `demolish_executed_through_existing_command`.
- `second_colonist_selected`, `esc_closes_menu`, `esc_does_not_leak_commands`.
- `menu_reopened_for_outside_click`, `outside_click_closes_menu`, `outside_click_does_not_select_or_move`.
- `empty_ground_right_click_still_moves`, `manual_move_is_player_facing`.
- `fogged_tile_is_unexplored`, `fogged_inspection_reveals_no_live_details`, `fogged_tile_has_no_mine_action`, `fogged_tile_has_no_move_leak`.
- `zh_cn_menu_renders` (buttons: `["开始下一项研究", "拆除"]`), `zh_cn_inspection_renders`, `en_inspection_renders`, `run_completed`.

Important evidence lines:

```text
[PASS] context_query_is_read_only claims and ore unchanged
[PASS] actor_kept_when_inspecting_item Colonist0
[PASS] item_menu_lists_pickup [{ "id": "pickup", "label": "Pick up" }, { "id": "demolish", "label": "Demolish" }]
[PASS] tree_menu_has_no_chop_action []
[PASS] esc_does_not_leak_commands no world change
[PASS] fogged_inspection_reveals_no_live_details Inspect: Tile | ... | Not currently visible - no live details
[PASS] zh_cn_menu_renders ... buttons=["开始下一项研究", "拆除"]
[UX01_RESULT] ok=true passed=50/50 mode=full
```

## Graphical GUI run and screenshots

Command: `Godot --path <project> res://scenes/dev/ux01_test.tscn -- --uf-ux01-mode=full --uf-ux01-shot-prefix=...`

Result: `exit=0`, `[UX01_RESULT] ok=true passed=57/57 mode=full` (50 functional checks + 7 screenshot checks).
Log: `ux01_gui.log`.

Screenshots in `screenshots/`:

1. `ux01_01_select_colonist.png` — colonist selected and inspected in `colony_world.tscn`.
2. `ux01_02_inspect_building.png` — building inspection while command actor stays selected.
3. `ux01_03_inspect_item.png` — ground item type/count inspection.
4. `ux01_04_context_mine.png` — right-click menu with a real `Mine` button.
5. `ux01_05_context_bench.png` — research/demolish context actions on a bench.
6. `ux01_06_fog_no_leak.png` — unexplored tile inspection without live details.
7. `ux01_07_zh_cn_menu.png` — Simplified Chinese menu (`开始下一项研究`, `拆除`).

## Regression evidence

- `colony_exploration_test`: 31/31, exit 0.
- `player_hud_test`: 40/40, exit 0.
- `build_test`: 66/66, exit 0.
- `ore_loop_test` with correct save slot: 150/150, exit 0 (`ore_loop_correct.log`).
- `building_research_test` with correct save slot: 201/201, exit 0 (`building_research_correct.log`).
- `acceptance_test`: 33/33, exit 0 in `acceptance.log`, `acceptance_recheck_1.log`, and `acceptance_recheck_2.log`.
- `persistence_test`: 178/178, exit 0.
- `camera_control_test`: 57/57, exit 0.
- `ground_items_test --uf-items-mode=unit`: 48/51, exit 2. The same three v1/v2/v3 migration-fixture failures occur on unmodified `origin/main` (`baseline/ground_items_test.log`); this suite's authoritative form is the eight-stage `docs/technical/evidence/issue-28/run_issue28.sh` sweep, which is outside UX-01.

A sequential run sharing one APPDATA across all suites produced one `door_finished` timing failure in `acceptance_test` (32/33, `regression/acceptance_test.log`). Three isolated reruns were 33/33, so this is recorded as a harness/timing flake, not a UX-01 assertion failure.

## Isolation and limitations

- Every run used a custom `APPDATA` below `E:/UF-ux01-iso/`; the user's normal save directory was never read or written.
- The graphical run proves the menu is a visible stack of real Buttons and that selection/right-click/action dispatch works in the formal scene. The automated driver selects a menu action through HUD's public `choose_context_action()` (the same handler a Button `pressed` signal invokes), because synthetic mouse hit-testing of CanvasLayer Buttons is unreliable in headless mode; a physical human click path was not separately automated.
- The inspect panel reuses the project's translucent theme and sits above the existing colonist card; its text remains readable in the supplied screenshots, but no HUD layout rewrite was attempted.
- Pre-existing engine/plugin messages (`Capture not registered: 'beehave'`, ObjectDB/resource leak warnings at exit) appear in all runs, including the unmodified baseline. They do not affect the exit codes or UX-01 assertions.
- No Shift+right-click queue, multi-select, time controls, toolbar reorder, mobile touch input, or new art was added.
