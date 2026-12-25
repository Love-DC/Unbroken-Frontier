extends RefCounted

const Builtin := preload("res://scripts/rules/builtin_items.gd")

## The game runs one live colony. Swap whole arrays so definition caches can
## track identity. A synchronous save probe temporarily enters another scope
## and restores these exact references even if the decoder rejects the file.
static var plants: Array = []
static var fauna: Array = []
static var recipes: Array = []
static var buildings: Array = []
static var work_time_factor: float = 1.0
## One record per item. Derived indexes retain world-scoped routing semantics.
static var _world_items: Dictionary = {}
static var _items: Dictionary = Builtin.definitions()
static var _crop_ids: Array = []
static var _extra_food_ids: Array = []


static func item_definition(id: String) -> Dictionary:
	return _items.get(id, {})


static func item_ids() -> Array:
	return _items.keys()


static func crop_item_ids() -> Array:
	return _crop_ids.duplicate()


static func extra_food_ids() -> Array:
	return _extra_food_ids.duplicate()


## Unlike ItemTypes.is_valid_id, this excludes built-ins and crops.
static func is_registered_item(id: String) -> bool:
	var origin: String = _world_items.get(id, {}).get("origin", "")
	return origin == "standalone" or origin == "animal_drop"


static func _swap_world_items(definitions: Dictionary) -> void:
	_world_items = definitions
	_items = Builtin.definitions().merged(_world_items)
	_crop_ids = []
	_extra_food_ids = []
	for id: String in _world_items:
		var entry: Dictionary = _world_items[id]
		if entry.origin == "crop":
			_crop_ids.append(id)
		if not entry.profile.is_empty():
			_extra_food_ids.append(id)
	_extra_food_ids.sort()


static func swap(content: Dictionary) -> Dictionary:
	var previous := {"plants": plants, "fauna": fauna, "recipes": recipes, "buildings": buildings,
		"work_time_factor": work_time_factor, "item_definitions": _world_items}
	fauna = content.get("fauna", [])
	plants = content.get("plants", [])
	_swap_world_items(content.get("item_definitions", {}))
	recipes = content.get("recipes", [])
	buildings = content.get("buildings", [])
	work_time_factor = content.get("work_time_factor", 1.0)
	return previous
