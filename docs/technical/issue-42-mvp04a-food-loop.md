# MVP-04A: Ground-Berry Food Loop

**Status:** Ready-for-implementation slice specification.  
**Product decision confirmed by the user:** the first natural food source is a wild berry shrub that produces real berry items.  
**Technical defaults:** prototype recommendations by GPT; values are configuration, not final balance.  
**Parent scope:** [Issue #42: Colonist food and rest survival loop](https://github.com/Love-DC/Unbroken-Frontier/issues/42).  
**System specification:** [SDD-07: Colonist survival needs](../production/specs/colonist-survival-needs.md).  
**Production workflow:** [WORKFLOW.md](../production/WORKFLOW.md).

---

## 1. Goal

Deliver the first real food survival loop:

**wild berry shrub → harvest → physical ground food item → colonist autonomously finds and eats it → ground quantity decreases and food need recovers → save/load preserves the result.**

This slice must use the existing plant ecology, ground-item authority, navigation and work scheduling foundations. It must not introduce a parallel inventory, generic behavior-tree framework or full logistics system.

## 2. Confirmed product decision and source boundaries

### User-confirmed

- The first natural food source is a wild berry shrub.
- Harvesting it produces a real, edible berry item.
- The item has the stable ID **food.berry**.

### Existing facts that must remain true

- The current generic wild vegetation species is not edible.
- Its current harvest output remains **plant.material**.
- **plant.material** must not become food, either through a rename or an implicit interpretation.
- Plants recover only through the existing root-regrowth and nearby mature-seed-source rules. No timer may create food or reset an exhausted plant.
- Corrupted ground remains unable to host plants.

### Recommended prototype defaults

- Add a distinct plant species ID, **BERRY_BUSH = 2**; preserve the existing **WILD = 1** ID and all existing meanings.
- Berry shrubs use the same plant data channel, root/regrowth flags, deterministic seed propagation, chunk-boundary provider and corruption clearing as existing vegetation.
- Allow berry shrubs on the same suitable grass and forest terrain categories as the first plant species.
- Keep total initial plant coverage density unchanged. Start with a configurable 20% berry-shrub share of suitable generated plant cells and 80% generic vegetation. This is a tuning default, not a promise that every local area contains berries.
- Keep berry harvest yield centralized and biomass-bounded. A practical initial conversion is one berry item per one unit of harvested biomass, with integer output and any fractional remainder left on the plant.
- The berry species may use a placeholder render style consistent with the current plant layer. Final art direction is tracked separately by Issue #31.

## 3. Item contract

Register **food.berry** as a valid stable item type.

Requirements:

1. It is a normal physical ground-item stack, with the existing stack identity, quantity, position and persistence rules.
2. It is explicitly recognized by the food system as edible.
3. The first slice needs only this one food type. Do not build a generic item-property scripting system or broad item taxonomy solely for this feature.
4. Existing item IDs and save records remain unchanged.
5. Harvesting generic **WILD** vegetation still produces **plant.material**; harvesting **BERRY_BUSH** produces **food.berry**.
6. Harvest source reduction and item output must retain the existing atomicity/quantity guarantees. Failed output creation must not silently consume plant biomass.

## 4. Food need and automatic eating

### State and prototype values

Each colonist receives a persisted food-need value in the range 0–100:

- New colonists start at 100.
- The value decreases only by **SimulationClock.simulation_delta**.
- Prototype drain: 12.5 points per simulated hour (12.5 / 3600 per simulated second).
- A colonist starts seeking food at or below 25.
- Eating one berry restores 25 points, clamped to 100.

These values are centralized configuration and must be easy to tune after a real playtest. They are not final balance decisions.

### Finding food

- Search only real **food.berry** ground stacks in the colonist's reachable, currently known world area. Do not reveal food in unexplored fog.
- Use the existing shared navigation/pathfinding service.
- Prefer the lowest-cost reachable valid target; use a stable tie-break so identical world state produces deterministic selection.
- Do not use an abstract global stock number, free food generation, or instantaneous long-distance supply.
- The first slice consumes directly from a ground stack. It does not require the colonist to pick berries into cargo first.

### Reservation and commit

Eating must be a transactional operation:

1. Reserve one available berry from one specific ground stack for one colonist.
2. Move to the target using the existing navigation/work execution path.
3. Revalidate the colonist, stack, reservation, reachability and item type at commit time.
4. Commit exactly one item removal and the food-need increase as one logical operation.
5. On any failure, neither the item quantity nor the colonist's food value changes; release the reservation and reevaluate.

Two colonists must never consume the same item. Reservations are runtime coordination state; do not persist a stale in-progress reservation. After load, colonists reevaluate their needs and targets.

### Work integration

- Expose eating as a survival-demand work provider/target using the existing SDD-01 scheduling and reservation contracts.
- Do not make the general work scheduler own hunger, item quantities or food transactions.
- Food need takes priority over ordinary autonomous work once its seek threshold is reached.
- Preserve the existing player direct-command contract; do not add a new universal command-arbitration framework in this slice.
- Cancelled, invalidated or unreachable eating tasks release their reservations.
- When no reachable known food exists, the colonist remains hungry and exposes a clear reason. No fallback item is generated.

## 5. Persistence, pause and compatibility

- Persist each colonist's food-need value in the existing authoritative colony/colonist save path.
- A save written before this feature has no food field; migrate such colonists to the documented new-colonist default of 100.
- Current-format invalid values or malformed records must be rejected according to the existing save validation policy; do not silently clamp corrupt persisted data.
- Save/load in a new process must preserve food values and all ground berry quantities/locations.
- Do not save an active eating reservation. Rebuild work/need decisions after load.
- No offline simulation: food does not decrease while the process is closed.
- While paused, food values, eating movement, work progress and item commits do not advance.
- Adding the new species and item ID must preserve the existing numeric plant species IDs and item IDs. Update all relevant validators, serializers and migrations that enumerate valid IDs.

## 6. Player feedback

In the existing bilingual UI:

- Show the selected colonist's food state in a readable form.
- Show eating as the current activity when applicable.
- Show a useful unmet-need reason, at minimum distinguishing no reachable known food from an invalidated/unreachable target.
- Do not display hidden ground stacks through fog.
- Use existing placeholder UI/art conventions; final art is not a dependency of this slice.

## 7. Explicitly out of scope

- Rest/energy, beds, bedrooms or comfort.
- Health, damage, disease, treatment or death.
- Hunger damage or starvation death; those belong to the later health slice.
- Storage buildings, global inventory, hauling/stockpile automation or cargo-based food supply.
- Cooking, recipes, food quality, nutrition variety or spoilage.
- Animals, hunting, animal products or farming.
- A general-purpose behavior tree or a new universal need scheduler.
- Final art production.

## 8. Acceptance tests

### Ecology and harvesting

1. Existing **WILD** plants continue to harvest as **plant.material**.
2. Berry shrubs generate and propagate deterministically for the same seed and coordinates.
3. Berry shrub harvest yields only **food.berry**; output is bounded by harvested biomass and follows existing integer/remainder rules.
4. Rooted berry shrubs regrow according to the existing ecology rules; cleared shrubs do not spontaneously return without a valid seed source.
5. Berry shrubs are removed from corrupted ground and cannot germinate there.
6. Chunk unload/reload and new-process save/load preserve shrub species and biomass.

### Food loop

7. Food value decreases by simulation time and is unchanged while paused.
8. At the configured threshold, a colonist seeks a reachable real ground berry stack and completes an eat action.
9. Exactly one berry is removed per eat action and the colonist's food value increases by the configured amount.
10. No reachable food leaves the colonist hungry and displays the correct reason; no item is created.
11. Two colonists competing for a one-item stack result in exactly one successful consumption.
12. Invalidated stack, failed path or cancelled task consumes no item and restores no food value; reservations are released.
13. Food values and ground stacks survive save/load in a new process; legacy colonists migrate to 100 food.
14. No food drain or eat commit occurs during pause or while the game process is closed.
15. Existing direct commands, ordinary work, navigation and item ownership remain valid.

### Required local validation

- Run focused plant ecology, plant harvest, ground-item and food-need tests.
- Run relevant navigation, scheduler, pause, save/load and legacy-save migration regressions.
- Run a real Godot GUI playtest covering harvest → visible ground berry → automatic eating → quantity reduction → food-state recovery.
- Provide exact tested HEAD, commands, exit codes, logs and GUI evidence. Static inspection alone is not a pass.

## 9. Implementation guidance

Reuse current code paths rather than replacing them:

- Extend **PlantTypes** with one stable new species ID; do not reinterpret **WILD**.
- Extend the item registry with **food.berry**; keep **plant.material** semantics unchanged.
- Make plant harvest output depend explicitly on plant species.
- Reuse the existing plant ecology growth, seed spread, corruption and persistence logic.
- Consume from the authoritative ground-item store through a small atomic reserve/commit path. Do not decrement a display cache or use the colonist cargo stack as an implicit food inventory.
- Implement food need as a small per-colonist state/service integrated through the existing SDD-01 work provider contract.
- Keep all tuning values in one configuration location.
- Avoid unrelated SDD-04 storage work and avoid broad refactors.

## 10. Completion evidence

The implementation PR must link this specification and Issue #42. It must include:

- a concise file/change summary;
- migration and compatibility notes;
- automated focused/regression test results;
- real GUI playtest evidence;
- exact commit SHA tested;
- any known limitation, especially local food availability or pathfinding boundaries.

Do not mark this slice verified until those results are available and independently reviewed.
