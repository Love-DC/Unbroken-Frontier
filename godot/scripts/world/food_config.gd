class_name FoodConfig
extends RefCounted

## MVP-04A: the single place for prototype food-loop numbers (SDD-07 §3).
##
## These are GPT-recommended tuning defaults, NOT confirmed balance decisions.
## A playtest may change them here; no gameplay script should carry its own copy.

const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const ActiveContent = preload("res://scripts/rules/active_content.gd")

const INITIAL_FOOD: float = 100.0
const MIN_FOOD: float = 0.0
const MAX_FOOD: float = 100.0

## 12.5 points per simulated hour == 12.5 / 3600 per simulated second.
const DRAIN_PER_SIMULATED_HOUR: float = 12.5
const DRAIN_PER_SIMULATED_SECOND: float = DRAIN_PER_SIMULATED_HOUR / 3600.0

## At or below this value a colonist starts looking for food.
const SEEK_THRESHOLD: float = 25.0
## One berry eaten restores this much food, clamped to MAX_FOOD.
const EAT_RESTORE: float = 25.0

const FOOD_ITEM_ID: String = ItemTypesScript.ID_FOOD_BERRY
const MEAL_ITEM_ID: String = ItemTypesScript.ID_FOOD_MEAL
const MEAL_RESTORE: float = 40.0


const BASE_PROFILES := {
	MEAL_ITEM_ID: {"restore": MEAL_RESTORE},
	FOOD_ITEM_ID: {"restore": EAT_RESTORE},
}


static func restore_for(item: String) -> float:
	var profile: Dictionary = BASE_PROFILES.get(item, ActiveContent.food_profiles.get(item, {}))
	return float(profile.get("restore", 0.0))


## Preserve meal then berry inside each pantry; new foods follow by stable item ID.
## Distance and route budget across pantries remain the caller's responsibility.
static func pantry_order() -> Array:
	var extra: Array = ActiveContent.food_profiles.keys()
	extra.sort()
	return [MEAL_ITEM_ID, FOOD_ITEM_ID] + extra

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
