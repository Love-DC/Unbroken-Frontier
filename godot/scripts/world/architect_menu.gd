class_name ArchitectMenu
extends RefCounted

## MVP-03-A Architect menu data.
##
## Presentation only: the categories and type ids come from BuildingTypes, and
## this file adds the human labels, the display order and the cost string. The
## HUD therefore never hard-codes a building, and adding a type to BuildingTypes
## with a category makes it appear in the menu automatically.
##
## Nothing here mutates the colony. The menu answers "what can the player pick",
## ArchitectMode answers "what is being placed".

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")
const Active := preload("res://scripts/rules/active_content.gd")
static var _source: Array = []
static var _building_source: Array = []
static var _locale := ""
static var _rows := {}
static var _categories := []
static var revision := 0


static func _sync() -> void:
	var locale := TranslationServer.get_locale()
	if _locale == locale and is_same(_source, Active.recipes) and is_same(_building_source, Active.buildings):
		return
	_locale = locale
	_source = Active.recipes
	_building_source = Active.buildings
	_rows.clear()
	_categories = []
	for id in BuildingTypesScript.CATEGORIES:
		if not BuildingTypesScript.types_in_category(id).is_empty():
			_categories.append(id)
	_categories.append("zones")
	_categories.make_read_only()
	revision += 1

const CATEGORY_LABELS: Dictionary = {
	"structure": "Structure",
	"function": "Function",
	"zones": "Zones",
}

const TYPE_LABELS: Dictionary = {
	"wood_bed": "Wood Bed",
	"wood_chair": "Wood Chair",
	"wood_table": "Wood Table",
	"wood_cookstove": "Cooking Stove",
	"wood_food_bin": "Food Bin",
	"wood_wall": "Wood Wall",
	"woven_fence": "Woven Fence",
	"reinforced_wall": "Reinforced Wall",
	"wood_floor": "Wood Floor",
	"wood_roof": "Wood Roof",
	"thatch_roof": "Thatch Roof",
	"wood_door": "Wood Door",
	"reinforced_door": "Iron-banded Door",
	"research_bench": "Research Bench",
	"wood_storage": "Wood Storage",
	"wood_storehouse": "Wood Storehouse",
	"wood_workshop": "Wood Workshop",
	"copper_sawbench": "Copper Sawbench",
	"basic_generator": "Basic Generator",
	"power_conduit": "Power Conduit",
	"copper_isolator": "Copper Circuit Isolator",
	"copper_work_lamp": "Copper Work Lamp",
	"underground_scanner": "Underground Scanner",
	"deep_driller": "Deep Driller",
}

## Fallback for a type that has no label yet: the raw id, so a data-only addition
## is still selectable instead of showing a blank row.
static func label_for(type_id: String) -> String:
	if TYPE_LABELS.has(type_id):
		return TranslationServer.translate(str(TYPE_LABELS[type_id]))
	var name := BuildingTypesScript.workshop_name(type_id)
	if name != "":
		return name
	return type_id


static func category_label(category_id: String) -> String:
	if CATEGORY_LABELS.has(category_id):
		return TranslationServer.translate(str(CATEGORY_LABELS[category_id]))
	return category_id


## Stable display order: the declared category order from BuildingTypes, then the
## sorted type ids inside each category.
static func categories() -> Array:
	_sync()
	return _categories


## Menu rows for one category. Every row carries everything the HUD and the
## preview need, so neither has to re-derive it from the registry.
static func entries(category_id: String) -> Array:
	_sync()
	if not category_id in _categories:
		return []
	if _rows.has(category_id):
		return _rows[category_id]
	var rows: Array = []
	for type_id in BuildingTypesScript.types_in_category(category_id):
		var id: String = str(type_id)
		rows.append({
			"type_id": id,
			"label": label_for(id),
			"cost": cost_text(id),
			"seconds": BuildingTypesScript.build_seconds(id),
			"blocks_movement": BuildingTypesScript.blocks_movement(id),
		})
		rows.back().make_read_only()
	rows.make_read_only()
	_rows[category_id] = rows
	return rows


## "2 wood.log  4s" -- one line per material, joined, then the build time. Kept
## exact so a test can assert the number the player reads is the number the
## blueprint will demand.
static func cost_text(type_id: String) -> String:
	if BuildingTypesScript.is_prototype_free(type_id):
		return PlayerTextScript._t(BuildingTypesScript.prototype_free_label(type_id))
	var parts := _material_cost_parts(type_id, 1)
	var seconds: float = BuildingTypesScript.build_seconds(type_id)
	if seconds > 0.0:
		parts.append("%ds" % int(round(seconds)))
	return "  ".join(parts)


## Sum only material units (time is per worker, not a batch completion promise).
static func batch_material_cost_text(type_id: String, count: int) -> String:
	return "  ".join(_material_cost_parts(type_id, count)) if count > 0 else ""


static func _material_cost_parts(type_id: String, count: int) -> Array:
	var bill: Dictionary = BuildingTypesScript.build_materials(type_id)
	var item_ids: Array = bill.keys()
	item_ids.sort()
	var parts: Array = []
	for item_id in item_ids:
		parts.append("%d %s" % [int(bill[item_id]) * count, PlayerTextScript.item_name(str(item_id))])
	return parts


## Total item count of the bill, used by tests and the HUD header.
static func total_items(type_id: String) -> int:
	var bill: Dictionary = BuildingTypesScript.build_materials(type_id)
	var total: int = 0
	for key in bill.keys():
		total += int(bill[key])
	return total
