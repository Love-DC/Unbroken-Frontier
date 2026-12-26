class_name FoodConfig
extends RefCounted

## MVP-04A: the single place for prototype food-loop numbers (SDD-07 §3).
##
## These are GPT-recommended tuning defaults, NOT confirmed balance decisions.
## Item-specific nutrition comes from the same registry as item display names.

const Clock = preload("res://scripts/world/simulation_clock.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const ActiveContent = preload("res://scripts/rules/active_content.gd")

const INITIAL_FOOD: float = 100.0
const MIN_FOOD: float = 0.0
const MAX_FOOD: float = 100.0

## Two 40-point cooked meals per colony day, not per 86,400 simulation seconds.
const DRAIN_PER_COLONY_DAY: float = 80.0
const DRAIN_PER_SIMULATED_SECOND: float = DRAIN_PER_COLONY_DAY / Clock.SECONDS_PER_COLONY_DAY
const DRAIN_PER_SIMULATED_HOUR: float = 3600.0 * DRAIN_PER_SIMULATED_SECOND

## At or below this value a colonist starts looking for food.
const SEEK_THRESHOLD: float = 30.0
const WARNING_THRESHOLD: float = 15.0
const FOOD_ITEM_ID: String = ItemTypesScript.ID_FOOD_BERRY
const MEAL_ITEM_ID: String = ItemTypesScript.ID_FOOD_MEAL

## Compatibility for existing call sites; neither accessor owns a value.
static var EAT_RESTORE: float:
	get:
		return restore_for(FOOD_ITEM_ID)
static var MEAL_RESTORE: float:
	get:
		return restore_for(MEAL_ITEM_ID)


static func restore_for(item: String) -> float:
	return ItemTypesScript.food_restore(item)


## Preserve meal then berry inside each pantry; new foods follow by stable item ID.
## Distance and route budget across pantries remain the caller's responsibility.
static func pantry_order() -> Array:
	return [MEAL_ITEM_ID, FOOD_ITEM_ID] + ActiveContent.extra_food_ids()

## The ground menu considers only actual painted stacks, not pantry routing.
## Keep the usual meal/berry rows first, then order any other edible ID stably.
static func ground_order(painted_types: Array) -> Array[String]:
	var extra: Array[String] = []
	var ordered: Array[String] = []
	for preferred: String in [MEAL_ITEM_ID, FOOD_ITEM_ID]:
		if preferred in painted_types and restore_for(preferred) > 0.0:
			ordered.append(preferred)
	for item: String in painted_types:
		if item not in [MEAL_ITEM_ID, FOOD_ITEM_ID] and restore_for(item) > 0.0:
			extra.append(item)
	extra.sort()
	ordered.append_array(extra)
	return ordered


## A read-only projection of completed warehouse ledgers. Reservations are
## part of physical stock until pickup. No cargo, floor piles or route probes.
static func stored_food(rows: Array) -> Dictionary:
	var stock := {}
	for row: Dictionary in rows:
		if not row.get("complete", false):
			continue
		if stock.is_empty():
			for id: String in pantry_order():
				if restore_for(id) > 0.0:
					stock[id] = {"stored": 0, "reserved": 0}
		var items: Dictionary = row.get("items", {})
		var claims: Dictionary = row.get("reserved", {})
		for id: String in items:
			if not stock.has(id):
				continue
			var count: int = items[id]
			stock[id].stored += count
			stock[id].reserved += clampi(claims.get(id, 0), 0, count)
	return stock


## Bounded work-provider pass. Eating uses the same navigation and reservation
## contracts as mining, with the same kind of bounded candidate/probe budgets.
const MAX_FOOD_CANDIDATES: int = 16
const FOOD_APPROACH_PROBES: int = 4
const FOOD_PATH_BUDGET: int = 1024


static func config() -> Dictionary:
	return {
		"initial": INITIAL_FOOD,
		"min": MIN_FOOD,
		"max": MAX_FOOD,
		"drain_per_simulated_hour": DRAIN_PER_SIMULATED_HOUR,
		"drain_per_simulated_second": DRAIN_PER_SIMULATED_SECOND,
		"seek_threshold": SEEK_THRESHOLD,
		"eat_restore": EAT_RESTORE,
		"item_type_id": FOOD_ITEM_ID,
		"max_candidates": MAX_FOOD_CANDIDATES,
		"approach_probes": FOOD_APPROACH_PROBES,
		"path_budget": FOOD_PATH_BUDGET,
	}

