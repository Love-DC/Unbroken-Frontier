class_name BuildingTypes
extends RefCounted

## MVP-02C building catalogue.
##
## This file contains stable building metadata only. Runtime simulation belongs
## to focused systems such as PowerGrid; rendering remains in BuildingView.

const TYPE_RESEARCH_BENCH: String = "research_bench"
const TYPE_BASIC_GENERATOR: String = "basic_generator"
const TYPE_POWER_CONDUIT: String = "power_conduit"
const TYPE_UNDERGROUND_SCANNER: String = "underground_scanner"
const TYPE_DEEP_DRILLER: String = "deep_driller"

## Scanner and drill become placeable only when their respective stages land.
const RESERVED_TYPES: Array[String] = [
	TYPE_UNDERGROUND_SCANNER,
	TYPE_DEEP_DRILLER,
]

## Prototype-only power defaults. These are configuration values, not final
## balance promises. The generator has no fuel requirement in this prototype.
const GENERATOR_CAPACITY: int = 12
const SCANNER_POWER_DEMAND: int = 5
const DEEP_DRILLER_POWER_DEMAND: int = 7

## Keep every declared type here, including future reserved devices, so power
## topology and unlock metadata can be validated before their behaviours land.
const _DEFINITIONS: Dictionary = {
	"research_bench": {
		"footprint": [2, 1],
		"interact_offset": [0, 1],
		"unlock": "",
		"stage": "02C-A",
		"power_supply": 0,
		"power_demand": 0,
		"conduit": false,
	},
	"basic_generator": {
		"footprint": [2, 2],
		"interact_offset": [0, 2],
		"unlock": "",
		"stage": "02C-B",
		"power_supply": GENERATOR_CAPACITY,
		"power_demand": 0,
		"conduit": false,
	},
	"power_conduit": {
		"footprint": [1, 1],
		"interact_offset": [0, 1],
		"unlock": "",
		"stage": "02C-B",
		"power_supply": 0,
		"power_demand": 0,
		"conduit": true,
	},
	"underground_scanner": {
		"footprint": [2, 2],
		"interact_offset": [0, 2],
		"unlock": "ground_penetrating_scanner",
		"stage": "02C-C",
		"power_supply": 0,
		"power_demand": SCANNER_POWER_DEMAND,
		"conduit": false,
	},
	"deep_driller": {
		"footprint": [2, 2],
		"interact_offset": [0, 2],
		"unlock": "deep_drilling",
		"stage": "02C-D",
		"power_supply": 0,
		"power_demand": DEEP_DRILLER_POWER_DEMAND,
		"conduit": false,
	},
}


static func is_known(type_id: String) -> bool:
	return _DEFINITIONS.has(type_id)


static func is_placeable(type_id: String) -> bool:
	return _DEFINITIONS.has(type_id) and not RESERVED_TYPES.has(type_id)


static func is_reserved(type_id: String) -> bool:
	return _DEFINITIONS.has(type_id) and RESERVED_TYPES.has(type_id)


## Stable, sorted list of ids this stage can place.
static func placeable_types() -> Array:
	var result: Array = []
	for type_id in _DEFINITIONS.keys():
		if not RESERVED_TYPES.has(str(type_id)):
			result.append(str(type_id))
	result.sort()
	return result


static func footprint(type_id: String) -> Vector2i:
	if not _DEFINITIONS.has(type_id):
		return Vector2i.ZERO
	var raw: Array = (_DEFINITIONS[type_id] as Dictionary).get("footprint", [0, 0])
	return Vector2i(int(raw[0]), int(raw[1]))


static func cell_count(type_id: String) -> int:
	var size: Vector2i = footprint(type_id)
	return size.x * size.y


static func footprint_cells(type_id: String, origin: Vector2i) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var size: Vector2i = footprint(type_id)
	for dy in size.y:
		for dx in size.x:
			cells.append(Vector2i(origin.x + dx, origin.y + dy))
	return cells


static func interact_tile(type_id: String, origin: Vector2i) -> Vector2i:
	if not _DEFINITIONS.has(type_id):
		return origin
	var raw: Array = (_DEFINITIONS[type_id] as Dictionary).get("interact_offset", [0, 0])
	return Vector2i(origin.x + int(raw[0]), origin.y + int(raw[1]))


static func types_unlocked_by(tech_id: String) -> Array:
	var result: Array = []
	for type_id in _DEFINITIONS.keys():
		if str((_DEFINITIONS[type_id] as Dictionary).get("unlock", "")) == tech_id:
			result.append(str(type_id))
	result.sort()
	return result


static func required_tech(type_id: String) -> String:
	if not _DEFINITIONS.has(type_id):
		return ""
	return str((_DEFINITIONS[type_id] as Dictionary).get("unlock", ""))


static func stage_of(type_id: String) -> String:
	if not _DEFINITIONS.has(type_id):
		return ""
	return str((_DEFINITIONS[type_id] as Dictionary).get("stage", ""))


static func power_supply(type_id: String) -> int:
	if not _DEFINITIONS.has(type_id):
		return 0
	return int((_DEFINITIONS[type_id] as Dictionary).get("power_supply", 0))


static func power_demand(type_id: String) -> int:
	if not _DEFINITIONS.has(type_id):
		return 0
	return int((_DEFINITIONS[type_id] as Dictionary).get("power_demand", 0))


static func is_power_conduit(type_id: String) -> bool:
	if not _DEFINITIONS.has(type_id):
		return false
	return bool((_DEFINITIONS[type_id] as Dictionary).get("conduit", false))


static func participates_in_power_grid(type_id: String) -> bool:
	return is_power_conduit(type_id) or power_supply(type_id) > 0 or power_demand(type_id) > 0
