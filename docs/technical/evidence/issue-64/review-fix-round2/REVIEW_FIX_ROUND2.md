# UX-01 review round 2 — context-menu wheel / non-left click leak

Issue #64 / PR #65. Second independent review found one remaining input leak:
`PlayerHUD._input()` decided "leave this event to the GUI" from
`_context_button_at(position)` alone, without looking at `button_index`.
A wheel tick, right click or middle click that landed **on a real menu Button**
was therefore neither consumed nor dispatched, so it reached the world
controller and the camera zoomed / panned while the menu was open.

## Exact tested revisions

| Role | SHA |
| --- | --- |
| Feature baseline before this round | `fb8f128c8d41deb5781492c888ba4068280cc69a` |
| **Tested code HEAD** | `b0ee7beb2a56b3b01ea017e2d640545c7524271b` |
| `origin/main` at branch point | `aac4fc9c20de7555531aed4a97b6e0d6597bacb2` |

## Code changes (`round2-code.patch`)

`godot/scripts/ui/player_hud.gd`

1. `_context_panel.mouse_force_pass_scroll_events = false` on the `ContextMenu`
   root `PanelContainer`, so a scroll inside the menu cannot bubble out to the
   world camera even if the event were left unhandled.
2. In `_input()`, wheel up/down/left/right are consumed explicitly and return
   *before* the outside-click branch. A wheel tick arrives as `pressed = true`;
   previously it was the only "outside" event that arrived as a press, so it
   would both leak and (outside the panel) have dismissed the menu. Now a wheel
   never closes the menu and never reaches the camera.
3. The GUI hand-off is narrowed to exactly `MOUSE_BUTTON_LEFT` **and**
   `_context_button_at(position)`. Right, middle and extra buttons over a Button
   are consumed, so they can no longer reach `_unhandled_input()`.
4. Left-button press/release over a real Button is still left untouched, because
   Godot 4 delivers GUI input *after* `_input` and marking it handled there would
   suppress `Button.pressed`.

`godot/scripts/dev/ux01_driver.gd`

* New `_run_button_mouse_leak_checks()`: opens the research-bench menu, reads a
  real `Button` from `ContextMenu/Rows`, computes its centre, then fires wheel
  up, wheel down, right click and middle click at that exact point.
* Asserts (`button_*`):
  * `button_wheel_and_rmb_mmb_keep_menu_open`
  * `button_wheel_and_rmb_mmb_do_not_change_world` — 11-field snapshot: work
    claims, buildings, research, work profiles, per-colonist work, selection,
    architect state, camera `position|zoom`, save file hash, roster, guide.
  * `button_wheel_does_not_zoom_camera` — explicit camera position + zoom check.

## Commands (Godot 4.7.2, isolated APPDATA)

```bash
GODOT="D:/工具/Godot_v4.7.2-stable_win64_console.exe"
ROOT="E:/Unbroken-Frontier-ux01/godot"

# headless
APPDATA="E:/UF-ux01-iso/appdata"   "$GODOT" --headless --path "$ROOT" \
  res://scenes/dev/ux01_test.tscn -- --uf-ux01-mode=full

# real GUI, 1280x720
APPDATA="E:/UF-ux01-iso/appdata"   "$GODOT" --path "$ROOT" \
  res://scenes/dev/ux01_test.tscn -- --uf-ux01-mode=full \
  --uf-ux01-window=1280x720 --uf-ux01-shot-prefix="E:/UF-ux01-iso/shots_review/ux01_"

# real GUI, 900x600
APPDATA="E:/UF-ux01-iso/appdata_small" "$GODOT" --path "$ROOT" \
  res://scenes/dev/ux01_test.tscn -- --uf-ux01-mode=full \
  --uf-ux01-window=900x600 --uf-ux01-shot-prefix="E:/UF-ux01-iso/shots_review_small/ux01_"
```

## Results

| Run | Exit | Assertions |
| --- | --- | --- |
| `ux01_headless.log` | 0 | **78/78** (was 73/73; +5 new) |
| `ux01_gui_1280x720.log` | 0 | **99/99** (was 94/94; +5 new) |
| `ux01_gui_900x600.log` | 0 | **99/99** (was 94/94; +5 new) |
| `regression/acceptance_test.log` | 0 | MVP-03 33/33 |
| `regression/colony_exploration_test.log` | 0 | MVP-01 31 checks |
| `regression/player_hud_test.log` | 0 | 40/40 |
| `regression/build_test.log` | 0 | 66/66 |
| `regression/ore_loop_test.log` | 0 | 150/150 |
| `regression/building_research_test.log` | 0 | 201/201 |
| `regression/persistence_test.log` | 0 | 178/178 |
| `regression/camera_control_test.log` | 0 | 57/57 |

Real-pointer evidence at 1280x720 (`ux01_gui_1280x720.log`):

```
[PASS] button_wheel_and_rmb_mmb_keep_menu_open still open
[PASS] button_wheel_and_rmb_mmb_do_not_change_world ... camera "(168.0, 104.0)|5.0" both sides
[PASS] button_wheel_does_not_zoom_camera zoom 5.0 -> 5.0 pos (168.0, 104.0) -> (168.0, 104.0)
[PASS] gui_mine_button_pressed_signal Button.pressed fired
[PASS] gui_real_click_starts_mining Colonist0
[PASS] gui_research_button_pressed_signal Button.pressed fired
[PASS] gui_real_click_starts_research research
[PASS] gui_menu_blocks_x_r_f5 world unchanged
[PASS] gui_esc_closes_menu_without_action closed and unchanged
```

The left-click path is unchanged and still proven through the Button's own
`pressed` signal plus the resulting `mine:` claim and `research` work kind.

## Why the new assertions are not vacuous

`old-code-failure-proof.log` is the same suite run with the pre-fix `_input()`
(no wheel branch, no `button_index` gate, no
`mouse_force_pass_scroll_events = false`):

```
[FAIL] button_wheel_and_rmb_mmb_do_not_change_world
       camera "(168.0, 104.0)|5.0"  ->  "(148.475, 101.25)|2.60869574546814"
[FAIL] button_wheel_does_not_zoom_camera
       zoom 5.0 -> 2.60869574546814 pos (168.0, 104.0) -> (148.475, 101.25)
[UX01_RESULT] ok=false passed=76/78
```

So the wheel really did reach `ColonyExploration._unhandled_input()` (line 2673,
`MOUSE_BUTTON_WHEEL_UP/DOWN` → `zoom_camera`) and the camera anchored-zoom path
moved the camera as well. The fixed build keeps both values identical.

## Screenshots

`screenshots_1280x720/` and `screenshots_900x600/` — 9 images each, freshly
regenerated from the tested HEAD (select colonist, inspect building, inspect
item, mine menu, bench menu, fog no-leak, zh_CN menu, compact single-action menu,
edge-clamped menu).

## Limits

* Wheel/middle/right injection uses `Viewport.push_input()` on the real viewport,
  not a hardware mouse; the graphical runs are required because the headless
  viewport is 64x64 and cannot hit real Buttons.
* `ground_items_test --uf-items-mode=unit` still fails 3 v1/v2/v3 migration
  fixtures on unmodified `origin/main`; unrelated to this PR.
* A single `door_finished` timing flake was observed once in a shared-APPDATA
  sequential regression run earlier; every isolated rerun passed.
