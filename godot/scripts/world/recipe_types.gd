class_name RecipeTypes
extends RefCounted

## MVP-05-B: the production recipe table (SDD-04 §5.2).
##
## This is the data half of "wood.log -> wood.plank": the
## workshop type names a recipe id, and the controller asks this table what that
## recipe consumes, produces and costs. Keeping the numbers here means the
## building table stays about placement and the controller stays about work.
##
## Every quantity below is a PROTOTYPE value for the first playable loop, not a
## balance decision: one log in, one plank out, four simulated seconds. There is
## no recipe selector, no queue and no power requirement, and nothing here is
## consumed by a building or a technology yet.
##
## The default recipes stay constant. The active world can add new workshops
## with a single recipe each, sharing the same production and hauling logic.

const ActiveContent := preload("res://scripts/rules/active_content.gd")

## The stable recipe id. Saved as-is inside a workshop's production record, so a
## renamed display label can never move a save.
const RECIPE_PLANK: String = "plank"

const RECIPE_BERRY_MEAL: String = "berry_meal"
const RECIPE_MEAT_MEAL: String = "meat_meal"
const RECIPE_IRON_INGOT: String = "iron_ingot"
const RECIPE_COPPER_INGOT: String = "copper_ingot"

const _BASE: Dictionary = {
	"berry_meal": {
		"building": "wood_cookstove",
		"input": {"food.berry": 10},
		"output": {"food.meal": 1},
		"seconds": 6.0,
		"stage": "colony-cooking",
	},
	"meat_meal": {
		"building": "wood_cookstove",
		"station": "wood_cookstove",
		"name": "Meat meal",
		"marked_stockpile_input": true,
		"input": {"food.raw_meat": 1},
		"output": {"food.meal": 1},
		"seconds": 6.0,
		"stage": "colony-cooking",
	},
	"iron_ingot": {
		"building": "iron_smelter",
		"marked_stockpile_input": true,
		"input": {"ore.iron": 2},
		"output": {"metal.iron": 1},
		"seconds": 10.0,
		"stage": "industrial-materials",
	},
	"copper_ingot": {
		"building": "iron_smelter",
		"station": "iron_smelter",
		"name": "Smelt copper",
		"marked_stockpile_input": true,
		"input": {"ore.copper": 2},
		"output": {"metal.copper": 1},
		"seconds": 10.0,
		"stage": "industrial-materials",
	},
	"sawn_planks": {
		"building": "copper_sawbench",
		"input": {"wood.log": 1},
		"output": {"wood.plank": 2},
		"seconds": 4.0,
		"stage": "industrial-materials",
	},
	"plank": {
		# Building type that owns this recipe. The reverse lookup below is the
		# only place that mapping lives.
		"building": "wood_workshop",
		"input": {"wood.log": 1},
		"output": {"wood.plank": 1},
		# Simulated seconds of standing-at-the-bench work per output unit.
		"seconds": 4.0,
		"stage": "MVP-05-B",
	},
}


static var _source: Array = []
static var _DEFINITIONS: Dictionary = _BASE:
	get:
		if not is_same(_source, ActiveContent.recipes):
			_source = ActiveContent.recipes
			_DEFINITIONS = _BASE.duplicate()
			for recipe in _source:
				_DEFINITIONS[recipe.id] = recipe.merged({
					"building": recipe.get("station", recipe.id), "stage": "mod",
				})
		return _DEFINITIONS


static func is_known(recipe_id: String) -> bool:
	return _DEFINITIONS.has(recipe_id)


## Stable sorted ids, so a caller never depends on dictionary order.
static func all_ids() -> Array:
	var ids: Array = _DEFINITIONS.keys()
	ids.sort()
	return ids


## The recipe a building type runs, or "" when it is not a production type.
## Matches on the declared building type, so adding a second workshop variant
## later is a data change rather than a controller change.
static func recipe_for_building(type_id: String) -> String:
	# BuildingTypes already indexes the one production record per building.
	return BuildingTypes.production_recipe(type_id)


## Optional choices leave the station's implicit/default recipe unchanged.
static func is_alternate_for(recipe_id: String, type_id: String) -> bool:
	return not type_id.is_empty() and _DEFINITIONS.get(recipe_id, {}).get("station", "") == type_id


static func alternatives_for(type_id: String) -> Array:
	var alternatives: Array = []
	for id: String in all_ids():
		if is_alternate_for(id, type_id):
			alternatives.append(id)
	return alternatives


static func accepts_marked_stockpile_input(id: String) -> bool:
	return bool(_DEFINITIONS.get(id, {}).get("marked_stockpile_input", false))


static func alternative_name(id: String) -> String:
	return str(_DEFINITIONS.get(id, {}).get("name", ""))


## Building type that owns the recipe, or "" for an unknown id.
static func building_of(recipe_id: String) -> String:
	if not _DEFINITIONS.has(recipe_id):
		return ""
	return str((_DEFINITIONS[recipe_id] as Dictionary).get("building", ""))


## Inputs as item type id -> positive count. Empty for an unknown recipe, which
## a caller must treat as "this recipe cannot run" rather than "free".
static func input_of(recipe_id: String) -> Dictionary:
	return _counts_of(recipe_id, "input")


## Outputs as item type id -> positive count.
static func output_of(recipe_id: String) -> Dictionary:
	return _counts_of(recipe_id, "output")


static func _counts_of(recipe_id: String, field: String) -> Dictionary:
	if not _DEFINITIONS.has(recipe_id):
		return {}
	var raw: Variant = (_DEFINITIONS[recipe_id] as Dictionary).get(field, {})
	if not (raw is Dictionary):
		return {}
	var out: Dictionary = {}
	for key in (raw as Dictionary).keys():
		var item_id: String = str(key)
		var count: int = int((raw as Dictionary)[key])
		if item_id != "" and count > 0:
			out[item_id] = count
	return out


## The single carried input of a recipe. "" when the recipe is unknown or has no
## input; the current slice deliberately supports one carried stack per colonist,
## so a multi-input recipe would need a new work model, not a new column here.
static func input_item(recipe_id: String) -> String:
	var keys: Array = input_of(recipe_id).keys()
	if keys.size() != 1:
		return ""
	return str(keys[0])


static func input_count(recipe_id: String) -> int:
	var item: String = input_item(recipe_id)
	if item == "":
		return 0
	return int((input_of(recipe_id) as Dictionary).get(item, 0))


static func output_item(recipe_id: String) -> String:
	var keys: Array = output_of(recipe_id).keys()
	if keys.size() != 1:
		return ""
	return str(keys[0])


static func output_count(recipe_id: String) -> int:
	var item: String = output_item(recipe_id)
	if item == "":
		return 0
	return int((output_of(recipe_id) as Dictionary).get(item, 0))


## Simulated seconds per output unit. 0.0 for an unknown recipe.
static func seconds_of(recipe_id: String) -> float:
	if not _DEFINITIONS.has(recipe_id):
		return 0.0
	var base := float((_DEFINITIONS[recipe_id] as Dictionary).get("seconds", 0.0))
	return maxf(0.0, base * ActiveContent.work_time_factor)


static func stage_of(recipe_id: String) -> String:
	if not _DEFINITIONS.has(recipe_id):
		return ""
	return str((_DEFINITIONS[recipe_id] as Dictionary).get("stage", ""))
