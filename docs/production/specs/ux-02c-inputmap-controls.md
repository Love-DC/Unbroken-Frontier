# UX-02C: InputMap-backed player controls

## Status

Implementation proposal for Issue #62 / UX-02. The code branch is `feat/ux-02c-inputmap-controls`.
This slice wires the existing PC keyboard controls into the project's existing InputMap so the existing Settings → Controls screen edits the bindings that gameplay actually reads.

This document records implementation scope and defaults; it does not change game rules, save data, simulation timing, or the product's input direction.

## Player actions and default bindings

| InputMap action | Default key | Gameplay use |
|---|---:|---|
| `open_architect` | B | Open/close the Architect menu |
| `demolish_building` | X | Demolish the building under the cursor |
| `start_research` | R | Start the next available research at the hovered finished bench |
| `focus_selected_colonist` | F | One-shot camera focus on the selected colonist |
| `toggle_selected_hauling` | H | Toggle hauling for the selected colonist |
| `toggle_selected_construction` | C | Toggle construction for the selected colonist |
| `save_world` | F5 | Save the current world slot |
| `load_world` | F9 | Reload the current world slot |
| `drop_carried_stack` | G | Drop the selected colonist's carried stack |
| `toggle_colonist_roster` | P | Open/close the colonist roster |
| `toggle_controls_help` | F1 | Open/close controls help |
| `digit_0` … `digit_9` | 0 … 9 | `0–4`: work priorities; `1–9`: Architect item selection while its menu is open. Number-pad equivalents are also registered |

Camera pan uses the existing `move_forward`, `move_backward`, `move_left`, and `move_right` InputMap actions (their existing WASD/joystick defaults). Arrow keys remain additional camera-navigation keys. Middle-mouse drag and wheel zoom remain mouse controls.

The game help, first-entry guide, Architect menu/placing HUD status, building hints, research-bench hints, and roster panel title read current keyboard bindings from InputMap rather than printing stale default letters. If an action has no keyboard binding, the help says “Unbound” instead of showing a stale default. New player-facing strings are translated in the existing en, zh_CN, zh_TW, and fr CSV.

## Input ownership and preserved behavior

- Modal context menus, rename fields, Architect menu navigation, and roster-internal navigation retain their existing modal ownership rules.
- Architect Esc/Tab/arrows/Enter and roster Tab/arrows/Enter/A/N/E/D/X/J remain fixed UI navigation/editing keys in this slice. This PR does not claim that every menu-navigation key is remappable.
- Plain 0–4 continue to set mining priority; Shift+0–4 continue to set research priority. Digits 1–9 continue to select Architect entries while the Architect menu owns the keyboard.
- Mouse selection, right-click context commands, movement orders, camera drag/zoom, save format, and gameplay simulation rules are unchanged.
- Existing settings persistence remains responsible for saving InputMap changes. No new settings store or rebinding framework is introduced.

## Regression coverage added

- The HUD driver checks that player InputMap actions are registered, default B resolves, and changing the Architect binding from B to K changes both the real controller action and the help/guide text; the original binding is restored after the check.
- The HUD driver checks that a remapped digit selects the corresponding Architect entry, that the Architect menu and placing HUD hints show the remapped close key, and that a remapped roster key opens/closes the roster and updates the roster panel title.
- The help check reports an action as “Unbound” when no keyboard binding remains, rather than displaying a stale default.
- The camera driver temporarily remaps `move_right` from D to K and checks that K pans the camera; the original action map is restored afterwards.
- The public CI HUD job must run the player HUD driver and the independent camera-control GUI driver against the same `source_ref` as the Windows build.

## Verification evidence

The current implementation and UI hints were verified with Godot 4.7.2 on PR head `3d1b1dee5784b81adb3d01ffec392ffdf8289c1d`:

- Public CI run `49035199402`: Windows x64 export and EXE startup smoke passed; HUD, readability, 1x/2x/3x behavior, camera controls and GUI interactions all passed.
- HUD suite: 74/74 headless; 118/118 at 1280×720; 118/118 at 900×600.
- Camera GUI suite: 58/58, including remapped movement and screenshots.
- The full gameplay/ecology/production/persistence suite passed earlier on runtime commit `afca661f365f5f9e57fd9300901ff9f955d9dc3e`. The difference between that runtime and this feature head consists of player HUD/Architect text and translation updates plus test/documentation changes; the world simulation and ecology implementation was unchanged.

