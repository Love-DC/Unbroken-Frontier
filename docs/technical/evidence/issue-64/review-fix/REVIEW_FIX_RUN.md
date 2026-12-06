# UX-01 GPT review fixes — run record

GPT review: https://github.com/Love-DC/Unbroken-Frontier/pull/65#issuecomment-7462707413
Status: **Draft PR kept open, not merged.**

## Revisions

- Previous PR code HEAD: `4e34d8da72da5b467fb8cbac778684a0daa78afe`
- Previous evidence commit: `e1ff22e0983e314026700316cea45cf1cc4b895c`
- **Exact code HEAD tested here: `55534cd6cd187db1142552173a77dba865141b3d`**
- Branch: `fix/ux-01-world-inspection-context-actions`

## What changed

| Review finding | Fix |
| --- | --- |
| High 1 — context menu input leak | `player_hud.gd::_input()` now consumes Esc, **all** other keys (X/R/B/F5/F9/H/C/G/P, 0-4 and Shift+0-4), RMB, wheel, middle button and other event types while the menu is open. Only left press/release whose point lies on a real menu `Button` is left unhandled, because Godot delivers GUI input **after** `_input` in 4.7; handling those would break `Button.pressed`. Outside clicks still close the menu, and mouse motion is left alone only for Button hover. |
| High 2 — stale inspection snapshot | `colony_exploration.gd::_inspect_target` now stores stable identity (object id / world tile). `inspect_target()` rebuilds the projection on every HUD refresh from `ColonyState`, `ChunkStreamer`, views and fog state. Missing/demolished targets return `{}`, so the panel clears. |
| High 3 — panel overlap | `InspectPanel` is re-anchored above the measured colonist card on every refresh; it is narrower (384px) so it does not cover the centred colonist in a 900px window. Pure read-outs use `MOUSE_FILTER_IGNORE`, so they never steal a world click. The inspect card is hidden while the Architect panel owns the left column. |
| Medium — oversized menu | `open_context_menu()` sizes the panel from `get_combined_minimum_size()` of its rows and clamps the position to the visible rect. One Mine button is `150x86`; a two-action bench menu is `269x144`. |
| Verification gap — no real Button click | Graphical drives now inject motion + press + release into the viewport and assert the button's own `pressed` signal, then assert the existing command actually ran. |

## Commands (Godot 4.7.2)

Executable: `D:/工具/Godot_v4.7.2-stable_win64_console.exe`
All runs used isolated `APPDATA` under `E:/UF-ux01-iso/`; no normal user save was touched.

```bash
# headless
APPDATA="E:/UF-ux01-iso/appdata" godot --headless --path "E:/Unbroken-Frontier-ux01/godot" \
  res://scenes/dev/ux01_test.tscn -- --uf-ux01-mode=full

# real GUI, 1280x720 and a smaller window
APPDATA="E:/UF-ux01-iso/appdata" godot --path "E:/Unbroken-Frontier-ux01/godot" \
  res://scenes/dev/ux01_test.tscn -- --uf-ux01-mode=full \
  --uf-ux01-window=1280x720 --uf-ux01-shot-prefix=".../screenshots_1280x720/ux01_"

APPDATA="E:/UF-ux01-iso/appdata_small" godot --path "E:/Unbroken-Frontier-ux01/godot" \
  res://scenes/dev/ux01_test.tscn -- --uf-ux01-mode=full \
  --uf-ux01-window=900x600 --uf-ux01-shot-prefix=".../screenshots_900x600/ux01_"
```

## Results

| Run | Exit | Result |
| --- | --- | --- |
| UX-01 headless | 0 | `[UX01_RESULT] ok=true passed=73/73 mode=full` |
| UX-01 GUI, viewport **1280x720** | 0 | `[UX01_RESULT] ok=true passed=94/94 mode=full` |
| UX-01 GUI, viewport **900x600** | 0 | `[UX01_RESULT] ok=true passed=94/94 mode=full` |
| MVP-03 full acceptance | 0 | `[MVP03_ACCEPT_RESULT] ok=true passed=33/33 mode=full` |
| colony_exploration / player_hud / build | 0 | 31 checks / 40/40 / 66/66 |
| ore_loop / building_research | 0 | 150/150 / 201/201 (with the suites' documented save-slot args) |
| persistence / camera_control | 0 | 178/178 / 57/57 |

### Representative assertions (1280x720 graphical run)

```text
[PASS] ground_item_count_updates_live ... On the ground here: 5 wood
[PASS] ore_remaining_updates_live ... Iron vein   7 left
[PASS] blueprint_materials_update_live ... 2/2 wood   0%
[PASS] blueprint_progress_updates_live ... 2/2 wood   25%
[PASS] finished_building_shows_finished ... Finished
[PASS] demolished_building_clears_inspection target={  } panel=
[PASS] inspect_panel_stacks_above_colonist_card card=[P:(16,533),S:(444,135)] inspect=[P:(16,386),S:(384,130)]
[PASS] single_action_menu_compact [P:(651.9999,372),S:(150,86)]
[PASS] multi_action_menu_grows_with_content single=[S:(150,86)] multi=[S:(269,144)]
[PASS] menu_clamped_at_viewport_edge view=[S:(1280,720)] menu=[P:(1007,572),S:(269,144)]
[PASS] menu_consumes_keyboard_and_mouse_input ... before == after, open=true
[PASS] gui_mine_button_pressed_signal Button.pressed fired
[PASS] gui_real_click_starts_mining Colonist0
[PASS] gui_research_button_pressed_signal Button.pressed fired
[PASS] gui_real_click_starts_research research
[PASS] gui_menu_blocks_x_r_f5 world unchanged
[PASS] gui_esc_closes_menu_without_action closed and unchanged
[PASS] reloaded_tile_inspection_is_player_facing ... Open ground
```

The keyboard/mouse negative test snapshots claims, building ids, research, work profiles, every colonist's work kind/target/move state, selected actor, architect state, camera position/zoom, save-file hash, roster visibility and guide state **before and after** X/R/B/F5/F9/H/C/G/P, plain and Shift+0-4, RMB inside the menu and wheel up/down. They are byte-identical; Esc closes the menu without changing them.

## Screenshots

- `screenshots_1280x720/` — 9 PNGs, captured at a real viewport of **1280x720**.
- `screenshots_900x600/` — 9 PNGs, captured at a real viewport of **900x600**.
- `01_select_colonist.png` shows the colonist card and inspection panel as separated vertical blocks; the centre colonist stays visible.
- `04_context_mine.png` shows the compact one-button Mine menu; `08_compact_menu.png` and `09_edge_menu.png` are the new geometry checks.

## Limits

- `ground_items_test --uf-items-mode=unit` still has the same v1/v2/v3 migration-fixture failures as unmodified `origin/main`; it is not a UX-01 regression and its authoritative issue-28 sweep is unchanged.
- Headless windows are 64x64, so Button hit-testing is not meaningful there; the real `Button.pressed` evidence comes from the two graphical runs at 1280x720 and 900x600.
- Actual human mouse hardware was not used; the graphical driver injects real viewport mouse events, which do trigger the Button signal and the world input path (unlike the earlier direct `choose_context_action()` call).
- The initial `--resolution 1280x720` request was clamped by the desktop to 1028x720; the driver's `--uf-ux01-window=1280x720` option sets the window explicitly and the log confirms a 1280x720 viewport.
