# Issue #10: PowerGrid evaluator status

## Implemented scope

`PowerGrid.evaluate_records` remains a pure, derived topology evaluator. It reads building records, uses `BuildingTypes` for default power supply, demand and conduit metadata, and accepts explicit per-record overrides for isolated simulation cases. Reserved generator, conduit, scanner and drill types remain non-placeable; this change does not add batteries, fuel, priority dispatch, roof rules or gameplay integration.

The permanent headless regression script is `godot/scripts/world/test_power_grid.gd`. It covers:

- Empty input and default metadata for reserved building types.
- Reserved building placeability remains disabled.
- Malformed, unknown, duplicate-id and negative-power records are rejected.
- A generator and three consumers connected through a central conduit in all four cardinal directions.
- Disconnected components and an isolated unpowered consumer.
- Exact supply/demand equality and insufficient supply.
- Overlapping footprints are rejected with a readable error.
- Repeated evaluation returns an identical serialized result.

The tests use explicit one-cell footprints and power overrides for reserved types; they do not make those buildings placeable or claim that the final balance values have been designed.

## Verification

Tested code HEAD: `e36442c39da78fbb63f1912b312235419b3d3017`.

Command:

```powershell
& 'D:\工具\Godot_v4.7.2-stable_win64_console.exe' --headless --path godot --script res://scripts/world/test_power_grid.gd
```

Result on the PR branch: 30 checks passed, 0 failed, process exit code 0. Godot printed the existing shutdown diagnostic `Capture not registered: 'beehave'`; it did not change the exit status. No GUI or interactive Godot run was performed for this evaluator-only change.

The Godot 4.7.2 headless editor scan on the PR branch also exited 0 without script parse errors. It did report that the unrelated `plant_history_archive_source.gd` was missing its `.uid` file and recreated it from cache; that generated file was not included in the PR.

## Remaining boundary

This does not connect power state to production, mining, buildings or the player-facing UI. Those behaviors require their owning gameplay stage and confirmed balancing/design inputs. The evaluator is ready to be consumed by those systems once the relevant building behavior is specified.
