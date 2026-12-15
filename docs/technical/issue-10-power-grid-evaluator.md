# MVP-02C-B: PowerGrid and prototype building integration

> 归档状态：本说明原属 PR #96。运行时电网、原型建筑、研究门控与评估器/整合测试已由 #110/#112 集成到 main；PR #96 仅移植本说明并关闭。测试位于 `godot/scripts/world/test_power_grid.gd`、`godot/scripts/world/test_power_grid_integration.gd` 与 `godot/scenes/dev/power_grid_test.tscn`。

## Scope

This implements the isolated evaluator from Issue #10 as the runtime-derived grid for MVP-02C-B. `PowerGrid.evaluate_colony` reads completed `ColonyState` buildings. It rebuilds cardinal-only connected components from occupied footprint cells and applies an all-or-nothing component capacity rule. Topology is not serialized; a load recreates it from stable building records.

`BuildingTypes` now registers the generator, conduit, scanner and driller. Scanner and driller placement follows the two-node research chain already present in `ResearchTree`. The Architect completes these clearly labeled free prototypes immediately, as the current spec requires. The generator has no fuel cost in this prototype. Prototype output/load defaults are 12 generator capacity, 6 scanner load and 8 drill load; these are engineering defaults for validation, not final game balance.

Building inspection reports generator output, network load, device disconnection or insufficient capacity. The first art pass uses native vector glyphs; production sprites and scanner/drill work behavior remain later work.

## Regression coverage

`godot/scripts/world/test_power_grid.gd` covers the pure evaluator: empty input, metadata fallback, invalid records, four-direction components, isolated networks, exact/insufficient capacity, overlap rejection and deterministic results. It also verifies that an unfinished generator blueprint supplies no power.

`godot/scripts/world/test_power_grid_integration.gd` exercises actual prototype type registration, research unlock gates, instant Architect placement, live connected and overloaded networks, network isolation, demolition/disconnection, blueprint exclusion and ColonyState deserialize followed by topology reconstruction. It also asserts that player inspection returns power status.

`godot/scenes/dev/power_grid_test.tscn` / `godot/scripts/dev/power_grid_driver.gd` was preserved from PR #92 as an independent evaluator-only scene regression: strict record validation, `evaluate_colony` blueprint exclusion, diagonal non-connection, component budgets and record-order independence, adapted to current main APIs without restoring PR #92's old evaluator core.

## Remaining 02C work

This is stage B only. It does not discover deposits or operate a scanner/driller; deterministic geology/discovery is stage C and finite mining/output is stage D. It also does not add fuel, batteries, line loss, priority dispatch, roofing, final economic balance or production artwork. Free building and no-fuel generation are labeled prototype rules.
