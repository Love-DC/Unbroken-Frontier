class_name BuildingTypes
extends RefCounted

## MVP-02C-A building type table.
##
## Only data: footprint, interaction cell, unlock gate and the stage that owns
## the behaviour. No simulation lives here, so the table can grow in 02C-B/C/D
## without this file starting to run anything.
##
## MVP-02C-A delivers the research bench only. The other four types from the
## specification are reserved here on purpose: a reserved id is rejected with a
## clear message instead of being silently placed as an inert building that
## would then have to be migrated once its real behaviour lands.

const TYPE_RESEARCH_BENCH: String = "research_bench"

## Declared by the specifications for later stages; not placeable in 02C-A.
const RESERVED_TYPES: Array[String] = [
	"basic_generator",
	"power_conduit",
	"underground_scanner",
	"deep_driller",
]

## Kept as plain arrays so the entries stay constant expressions.
const _DEFINITIONS: Dictionary = {
	"research_bench": {
		"footprint": [2, 1],
		# The colonist stands directly south of the bench centre-left cell.
		"interact_offset": [0, 1],
		"unlock": "",
		"stage": "02C-A",
	},
}


static func is_known(type_id: String) -> bool:
	return _DEFINITIONS.has(type_id) or RESERVED_TYPES.has(type_id)


static func is_placeable(type_id: String) -> bool:
	return _DEFINITIONS.has(type_id)


static func is_reserved(type_id: String) -> bool:
	return RESERVED_TYPES.has(type_id)


## Stable, sorted list of ids this stage can place. Used by tests and the HUD so
## the "what is buildable" answer never comes from Dictionary order.
static func placeable_types() -> Array:
	var result: Array = _DEFINITIONS.keys()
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


## Footprint cells in a fixed row-major order, so overlap checks and serialized
## state never depend on hash iteration. Typed so callers iterate real Vector2i.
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


## Building type ids that a tech unlocks. Empty for techs with no building.
static func types_unlocked_by(tech_id: String) -> Array:
	var result: Array = []
	for type_id in _DEFINITIONS.keys():
		if str((_DEFINITIONS[type_id] as Dictionary).get("unlock", "")) == tech_id:
			result.append(str(type_id))
	result.sort()
	return result


## "" means "no research required" for a type.
static func required_tech(type_id: String) -> String:
	if not _DEFINITIONS.has(type_id):
		return ""
	return str((_DEFINITIONS[type_id] as Dictionary).get("unlock", ""))


static func stage_of(type_id: String) -> String:
	if not _DEFINITIONS.has(type_id):
		return ""
	return str((_DEFINITIONS[type_id] as Dictionary).get("stage", ""))
