# UX-01 review round 3 — middle-button drag over a menu Button

Issue #64 / PR #65. Round 3 asked for one more negative test around
`_run_button_mouse_leak_checks()`: hold the pointer on a real menu `Button`,
press the middle button with `MOUSE_BUTTON_MASK_MIDDLE`, inject a motion with a
non-zero `relative`, release, and prove the menu stays open and `Camera2D`
neither moves nor changes zoom.

## Exact revisions

| Role | SHA |
| --- | --- |
| Previous tested code HEAD | `b0ee7beb2a56b3b01ea017e2d640545c7524271b` |
| **Tested code HEAD (this round)** | `857e344f47904e1c4ca98492ed3ffedf6381f8e1` |
| Branch point / `origin/main` | `aac4fc9c20de7555531aed4a97b6e0d6597bacb2` |

Only `godot/scripts/dev/ux01_driver.gd` changed this round; production code is
byte-identical to `b0ee7be` (the round-2 `player_hud.gd` fix already covered it).

## What the new test does

`_run_button_mouse_leak_checks()` now:

1. **Sensitivity control (`middle_drag_probe_is_sensitive`)** — the identical
   drag injection over open ground must pan `Camera2D`. Without this, "no pan
   over the Button" could just mean the probe is dead.
2. Opens the research-bench menu, takes the first real `Button` from
   `ContextMenu/Rows` and aims at its exact centre.
3. Prints `[UX01_BTN] hit_test=gui|synthetic-rect view=...`, so a 64x64 headless
   run can never be mistaken for GUI acceptance; the real
   `gui_get_hovered_control()` assertion (`button_centre_is_real_gui_hit`) only
   exists in the graphical runs.
4. **Middle drag first**, from a clean menu state:
   press (`button_mask = MOUSE_BUTTON_MASK_MIDDLE`) → motion with
   `relative = (60, 40)` while the mask is still held → release. This is exactly
   the sequence `ColonyExploration._unhandled_input()` turns into
   `_camera_dragging = true` plus `pan_camera(-(relative / zoom))`.
5. Then wheel up, wheel down and a right click at the same point.
6. Asserts `button_middle_drag_does_not_pan_camera`,
   `button_middle_drag_keeps_menu_open`,
   `button_middle_press_does_not_start_camera_drag` (the world's
   `_camera_dragging` flag must stay false), then the 11-field
   `button_wheel_and_rmb_mmb_do_not_change_world` snapshot and
   `button_wheel_does_not_zoom_camera`.

The drag deliberately runs before the wheel/right-click injections: a leaked
wheel re-anchors the camera and a leaked right click re-opens the menu over a
different tile, either of which would move the Button out from under the fixed
coordinates the drag is aimed at.

## Commands (Godot 4.7.2, isolated APPDATA)

```bash
GODOT="D:/工具/Godot_v4.7.2-stable_win64_console.exe"
ROOT="E:/Unbroken-Frontier-ux01/godot"

APPDATA="E:/UF-ux01-iso/appdata" "$GODOT" --headless --path "$ROOT" \
  res://scenes/dev/ux01_test.tscn -- --uf-ux01-mode=full

APPDATA="E:/UF-ux01-iso/appdata" "$GODOT" --path "$ROOT" \
  res://scenes/dev/ux01_test.tscn -- --uf-ux01-mode=full \
  --uf-ux01-window=1280x720 --uf-ux01-shot-prefix="E:/UF-ux01-iso/shots_review/ux01_"

APPDATA="E:/UF-ux01-iso/appdata_small" "$GODOT" --path "$ROOT" \
  res://scenes/dev/ux01_test.tscn -- --uf-ux01-mode=full \
  --uf-ux01-window=900x600 --uf-ux01-shot-prefix="E:/UF-ux01-iso/shots_review_small/ux01_"
```

## Results on the fixed build

| Run | Exit | Assertions |
| --- | --- | --- |
| `ux01_headless.log` | 0 | **83/83** (was 78) |
| `ux01_gui_1280x720.log` | 0 | **105/105** (was 99) |
| `ux01_gui_900x600.log` | 0 | **105/105** (was 99) |
| `regression/acceptance_test.log` | 0 | MVP-03 33/33 |
| `regression/colony_exploration_test.log` | 0 | MVP-01 31 checks |
| `regression/player_hud_test.log` | 0 | 40/40 |
| `regression/build_test.log` | 0 | 66/66 |
| `regression/ore_loop_test.log` | 0 | 150/150 |
| `regression/building_research_test.log` | 0 | 201/201 |
| `regression/persistence_test.log` | 0 | 178/178 |
| `regression/camera_control_test.log` | 0 | 57/57 |

Graphical evidence (identical at both resolutions):

```
[UX01_BTN] hit_test=gui view=(1280.0, 720.0) button=[P: (667.9999, 387.9999), S: (237.0, 54.0)]
           centre=(786.4999, 414.9999) menu=[P: (651.9999, 371.9999), S: (269.0, 144.0)]
[PASS] button_centre_is_real_gui_hit Action_research
[PASS] middle_drag_probe_is_sensitive pos (8.0, 8.0) -> (-4.0, 0.0)
[PASS] button_middle_drag_does_not_pan_camera pos (168.0, 104.0) -> (168.0, 104.0) zoom 5.0 -> 5.0
[PASS] button_middle_drag_keeps_menu_open still open
[PASS] button_middle_press_does_not_start_camera_drag dragging=false
[PASS] button_wheel_and_rmb_mmb_do_not_change_world ... camera "(168.0, 104.0)|5.0" both sides
[PASS] button_wheel_does_not_zoom_camera zoom 5.0 -> 5.0 pos (168.0, 104.0) -> (168.0, 104.0)
[PASS] gui_mine_button_pressed_signal Button.pressed fired
[PASS] gui_real_click_starts_mining Colonist0
[PASS] gui_research_button_pressed_signal Button.pressed fired
[PASS] gui_real_click_starts_research research
```

The left-button path is unchanged and is still proven through the Button's own
`pressed` signal plus the resulting `mine:` claim and `research` work kind.

## Old-input comparison (isolated run, then reverted)

`player_hud.gd` was temporarily restored to the pre-fix `_input()` (no wheel
branch, no `button_index` gate, no `mouse_force_pass_scroll_events = false`),
the suite was run, and the file was restored from a byte copy (verified: no diff
against the committed version).

`old-code-proof/old_input_1280x720.log` — exit 2, **94/96**:

```
[FAIL] button_wheel_and_rmb_mmb_do_not_change_world
[FAIL] button_wheel_does_not_zoom_camera
       zoom 5.0 -> 2.60869574546814 pos (168.0, 104.0) -> (141.1417, 93.91667)
[PASS] middle_drag_probe_is_sensitive pos (8.0, 8.0) -> (-4.0, 0.0)
[PASS] button_middle_drag_does_not_pan_camera
[PASS] button_middle_drag_keeps_menu_open
[PASS] button_middle_press_does_not_start_camera_drag dragging=false
```

`old-code-proof/old_input_headless.log` — exit 2, **81/83**, same two failures
(`zoom 5.0 -> 2.60869574546814`, `pos (168.0, 104.0) -> (148.475, 101.25)`).

### Why the drag assertions pass on the old build too — stated plainly

The requirement assumed a middle drag over a Button could reach the camera in
the old code. Measured, it cannot, and the reason is Godot's own input routing:

* A `Button` has `mouse_filter = MOUSE_FILTER_STOP`, so the **Control consumes**
  the press/release before `_unhandled_input()` runs. `_camera_dragging` therefore
  stays `false` — the new `button_middle_press_does_not_start_camera_drag`
  assertion shows `dragging=false` on the old build as well.
* **Scroll events are the exception**: controls pass them through by default
  (`mouse_force_pass_scroll_events = true`), which is exactly why the wheel did
  reach `zoom_camera()` and why `button_wheel_does_not_zoom_camera` fails on the
  old build at both resolutions.

So in the old code the only real leak over a Button was the scroll tick; right
and middle clicks were already swallowed incidentally by the Control's filter.
The `button_index` gate added in round 2 is still the correct fix — it makes the
isolation explicit in `_input()` instead of relying on a Control property that a
future Button (`mouse_filter = PASS`, an overlay, a different control type) may
not have — but it cannot be demonstrated by a drag, because no drag leak exists
to demonstrate.

The requirement "the test must be able to detect a camera drag" is satisfied by
the **sensitivity control** instead: the same injection over open ground moves
the camera from `(8.0, 8.0)` to `(-4.0, 0.0)` in every run, so a pan would be
caught if one happened. That control is part of the committed suite, not a
throwaway probe.

## Limits

* Wheel / middle / right injection uses `Viewport.push_input()` on the real
  viewport, not a hardware mouse.
* Headless prints `hit_test=synthetic-rect view=(64.0, 64.0)`; real Button hit
  testing is only claimed for the graphical runs.
* `ground_items_test --uf-items-mode=unit` still has the same 3 migration-fixture
  failures as unmodified `origin/main`.
* The middle-drag leak cannot be reproduced (see above); the guard is kept for
  the state invariant (`_camera_dragging` stays false) and for future Controls
  that let button events through.
