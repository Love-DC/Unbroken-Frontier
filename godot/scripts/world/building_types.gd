class_name BuildingTypes
extends RefCounted

## MVP-02C-A building type table.
##
## Only data: footprint, interaction cell, unlock gate and the stage that owns
## the behaviour. No simulation lives here, so the table can grow in 02C-B/C/D
## without this file starting to run anything.
##
## The research bench shipped in 02C-A. 02C-B now registers the power and
## underground equipment types with fixed footprints and configuration metadata;
## their scanning and drilling behaviors belong to later stages.

const TYPE_RESEARCH_BENCH: String = "research_bench"
## MVP-03-A structural pieces. They exist to close the first build loop: a wall
## that blocks movement once finished and a door passable by residents.
const TYPE_WOOD_BED: String = "wood_bed"
const TYPE_WOOD_CHAIR: String = "wood_chair"
const TYPE_WOOD_TABLE: String = "wood_table"
const TYPE_WOOD_COOKSTOVE: String = "wood_cookstove"
const TYPE_WOOD_FOOD_BIN: String = "wood_food_bin"
const TYPE_WOOD_WALL: String = "wood_wall"
const TYPE_WOVEN_FENCE: String = "woven_fence"
const TYPE_REINFORCED_WALL: String = "reinforced_wall"
const REPAIR_WOODEN_WALL: Dictionary = {"item": "wood.log", "seconds": 2.0, "max_hp": 60}
const DEFAULT_STRUCTURE_HP: int = 80
const WOOD_WALL_HP: int = 120
const TYPE_WOOD_FLOOR: String = "wood_floor"
const TYPE_WOOD_ROOF: String = "wood_roof"
const TYPE_THATCH_ROOF: String = "thatch_roof"
const TYPE_WOOD_DOOR: String = "wood_door"
const TYPE_REINFORCED_DOOR: String = "reinforced_door"
## MVP-05-A: the first real storage container. It uses the existing building
## lifecycle; its contents live in ColonyState under this stable building id.
const TYPE_WOOD_STORAGE: String = "wood_storage"
## MVP-05-C: the plank-built higher-capacity local storehouse.
const TYPE_WOOD_STOREHOUSE: String = "wood_storehouse"
## MVP-05-B: the first production facility. It consumes a carried log and
## produces a real plank at this building's own work cycle; the recipe itself
## lives in RecipeTypes so the numbers are not split across files.
const TYPE_WOOD_WORKSHOP: String = "wood_workshop"
const TYPE_COPPER_SAWBENCH: String = "copper_sawbench"
const TYPE_MINERAL_DEPOT: String = "mineral_depot"
const TYPE_IRON_SMELTER: String = "iron_smelter"
const TYPE_REINFORCED_STOREHOUSE: String = "reinforced_storehouse"
## MVP-02C-B power network and underground equipment.
const TYPE_BASIC_GENERATOR: String = "basic_generator"
const TYPE_POWER_CONDUIT: String = "power_conduit"
const TYPE_COPPER_ISOLATOR: String = "copper_isolator"
const TYPE_COPPER_WORK_LAMP: String = "copper_work_lamp"
const TYPE_UNDERGROUND_SCANNER: String = "underground_scanner"
const TYPE_DEEP_DRILLER: String = "deep_driller"

## Menu grouping. The Architect menu is built from these, so adding a type never
## means touching the UI: it only has to declare a category.
const CATEGORY_STRUCTURE: String = "structure"
const CATEGORY_FUNCTION: String = "function"
const CATEGORIES: Array[String] = ["structure", "function"]

## Types deferred beyond the implemented prototype stages remain reserved here.
const RESERVED_TYPES: Array[String] = [
]

## Kept as plain arrays so the entries stay constant expressions.
##
## `materials` is the exact bill of the blueprint: what a colonist has to carry
## to the site before construction may start. `build_seconds` is simulated time,
## not frames, so a paused colony cannot advance a build.
##
## `blocks_movement` describes the FINISHED building only. A blueprint never
## blocks anything -- otherwise placing a wall blueprint would trap colonists
## behind a wall that does not exist yet.
const ActiveContent := preload("res://scripts/rules/active_content.gd")
const _BASE: Dictionary = {
	"research_bench": {
		"footprint": [2, 1],
		# The colonist stands directly south of the bench centre-left cell.
		"interact_offset": [0, 1],
		"unlock": "",
		"stage": "02C-A",
		"category": "function",
		"blocks_movement": true,
		"materials": {"wood.log": 6},
		"build_seconds": 8.0,
	},
	"wood_bed": {
		"footprint": [1, 2],
		"interact_offset": [0, 0],
		"unlock": "",
		"stage": "colony-furniture",
		"category": "function",
		"blocks_movement": false,
		"materials": {"wood.log": 6},
		"build_seconds": 8.0,
		"interaction_marker": false,
	},
	"wood_door": {
		"door": true,
		"repair": REPAIR_WOODEN_WALL,
		"footprint": [1, 1],
		"interact_offset": [0, 0],
		"unlock": "",
		"stage": "MVP-03-A",
		"category": "structure",
		"blocks_movement": false,
		"materials": {"wood.log": 3},
		"build_seconds": 5.0,
		"room_boundary": true,
		"blocks_wildlife": true,
	},
	"reinforced_door": {
		"door": true,
		"footprint": [1, 1],
		"interact_offset": [0, 0],
		"unlock": "deep_drilling",
		"stage": "industrial-materials",
		"category": "structure",
		"blocks_movement": false,
		"blocks_wildlife": true,
		"room_boundary": true,
		"materials": {"wood.log": 3, "metal.iron": 1},
		"build_seconds": 7.0,
		"structure_hp": 160,
		"visual_template": TYPE_WOOD_DOOR,
	},
	"wood_roof": {
		"footprint": [1, 1],
		"interact_offset": [0, 0],
		"unlock": "",
		"stage": "colony-roof",
		"category": "structure",
		"blocks_movement": false,
		"materials": {"wood.log": 1},
		"build_seconds": 3.0,
		"interaction_marker": false,
	},
	"thatch_roof": {
		"footprint": [1, 1],
		"interact_offset": [0, 0],
		"unlock": "",
		"stage": "colony-roof",
		"category": "structure",
		"blocks_movement": false,
		"materials": {"plant.material": 4},
		"build_seconds": 3.0,
		"interaction_marker": false,
		"visual_template": TYPE_WOOD_ROOF,
	},
	"wood_floor": {
		"footprint": [1, 1],
		"interact_offset": [0, 0],
		"unlock": "",
		"stage": "colony-floor",
		"category": "structure",
		"blocks_movement": false,
		"materials": {"wood.log": 1},
		"build_seconds": 2.0,
		"interaction_marker": false,
	},
	"woven_fence": {
		"footprint": [1, 1],
		"interact_offset": [0, 0],
		"unlock": "",
		"stage": "colony-cultivation",
		"category": "structure",
		"blocks_movement": false,
		"blocks_wildlife": true,
		"materials": {"plant.material": 3},
		"build_seconds": 3.0,
		"interaction_marker": false,
		"structure_hp": 30,
	},
	"wood_wall": {
		"footprint": [1, 1],
		"interact_offset": [0, 0],
		"unlock": "",
		"stage": "MVP-03-A",
		"category": "structure",
		"blocks_movement": true,
		"materials": {"wood.log": 2},
		"build_seconds": 4.0,
		"room_boundary": true,
		"structure_hp": WOOD_WALL_HP,
		"repair": REPAIR_WOODEN_WALL,
	},
	"reinforced_wall": {
		"footprint": [1, 1],
		"interact_offset": [0, 0],
		"unlock": "",
		"stage": "industrial-materials",
		"category": "structure",
		"blocks_movement": true,
		"materials": {"wood.log": 2, "metal.iron": 1},
		"build_seconds": 4.0,
		"room_boundary": true,
		"structure_hp": 180,
		"repair": REPAIR_WOODEN_WALL,
		"visual_template": TYPE_WOOD_WALL,
	},
	"wood_chair": {
		"footprint": [1, 1],
		"interact_offset": [0, 0],
		"unlock": "",
		"stage": "colony-dining",
		"category": "function",
		"blocks_movement": false,
		"materials": {"wood.log": 2},
		"build_seconds": 3.0,
		"interaction_marker": false,
	},
	"wood_table": {
		"footprint": [1, 1],
		"interact_offset": [0, 0],
		"unlock": "",
		"stage": "colony-dining",
		"category": "function",
		"blocks_movement": true,
		"materials": {"wood.log": 3},
		"build_seconds": 4.0,
		"interaction_marker": false,
	},
	"wood_cookstove": {
		"footprint": [2, 1],
		"interact_offset": [0, 1],
		"unlock": "",
		"stage": "colony-cooking",
		"category": "function",
		"blocks_movement": true,
		"materials": {"wood.log": 6},
		"build_seconds": 8.0,
		"production_recipe": "berry_meal",
	},
	"wood_food_bin": {
		"footprint": [1, 1],
		"interact_offset": [0, 1],
		"unlock": "",
		"stage": "colony-food",
		"category": "function",
		"blocks_movement": true,
		"materials": {"wood.log": 4},
		"build_seconds": 6.0,
		"storage_capacity": 60,
		"storage_items": ["food.berry", "food.meal", "food.raw_meat"],
	},
	"wood_storage": {
		"footprint": [1, 1],
		# The hauler stands south of the crate; the crate itself blocks movement.
		"interact_offset": [0, 1],
		"unlock": "",
		"stage": "MVP-05-A",
		"category": "function",
		"blocks_movement": true,
		"materials": {"wood.log": 4},
		"build_seconds": 6.0,
		# Prototype values, centralised here as the design docs require. Capacity
		# counts individual item units, not stacks. MVP-05-B adds wood.plank so
		# the workshop's output can be hauled back through the same deposit path;
		# the capacity number itself is unchanged.
		"storage_capacity": 80,
		"storage_items": ["wood.log", "wood.plank"],
	},
	"wood_storehouse": {
		"footprint": [2, 1],
		"interact_offset": [0, 1],
		"unlock": "",
		"stage": "MVP-05-C",
		"category": "function",
		"blocks_movement": true,
		"materials": {"wood.plank": 4},
		"build_seconds": 10.0,
		"storage_capacity": 200,
		"storage_items": ["wood.log", "wood.plank"],
	},
	"wood_workshop": {
		# Two cells wide like the research bench, so it reads as a work surface
		# rather than a crate. The worker stands south of the origin cell.
		"footprint": [2, 1],
		"interact_offset": [0, 1],
		"unlock": "",
		"stage": "MVP-05-B",
		"category": "function",
		"blocks_movement": true,
		# Prototype build cost and time. The bill is logs only: planks are not a
		# construction material in this slice (Issue #77 keeps the first consumer
		# of planks out of scope), so building a workshop cannot depend on its
		# own output.
		"materials": {"wood.log": 8},
		"build_seconds": 10.0,
		# Recipe id resolved through RecipeTypes; "" would mean "not a producer".
		"production_recipe": "plank",
		"plank_reserve": true,
	},
	"copper_sawbench": {
		"footprint": [2, 1],
		"interact_offset": [0, 1],
		"unlock": "ground_penetrating_scanner",
		"stage": "industrial-materials",
		"category": "function",
		"blocks_movement": true,
		"materials": {"wood.plank": 3, "metal.copper": 2},
		"build_seconds": 12.0,
		"production_recipe": "sawn_planks",
		"plank_reserve": true,
		"power_demand": 4,
		"repair": {"item": "metal.copper", "seconds": 3.0, "max_hp": 60, "needs_paused_production": true},
		"visual_template": TYPE_WOOD_WORKSHOP,
	},
	# Industrial material progression: prototype values, pending playtests.
	"mineral_depot": {
		"footprint": [2, 1],
		"interact_offset": [0, 1],
		"unlock": "",
		"stage": "industrial-materials",
		"category": "function",
		"blocks_movement": true,
		"materials": {"wood.log": 6},
		"build_seconds": 8.0,
		"storage_capacity": 160,
		"storage_items": ["ore.iron", "ore.copper", "metal.iron", "metal.copper"],
	},
	"iron_smelter": {
		"footprint": [2, 1],
		"interact_offset": [0, 1],
		"unlock": "",
		"stage": "industrial-materials",
		"category": "function",
		"blocks_movement": true,
		"materials": {"wood.log": 8, "ore.iron": 4},
		"build_seconds": 12.0,
		"production_recipe": "iron_ingot",
	},
	"reinforced_storehouse": {
		"footprint": [2, 1],
		"interact_offset": [0, 1],
		"unlock": "",
		"stage": "industrial-materials",
		"category": "function",
		"blocks_movement": true,
		"materials": {"wood.plank": 4, "metal.iron": 2},
		"build_seconds": 14.0,
		"storage_capacity": 360,
		"storage_items": ["wood.log", "wood.plank", "ore.iron", "ore.copper", "metal.iron", "metal.copper"],
	},
	"basic_generator": {
		"footprint": [2, 2],
		"interact_offset": [0, 2],
		"unlock": "",
		"stage": "MVP-02C-B",
		"category": "function",
		"blocks_movement": true,
		"materials": {},
		"build_seconds": 0.0,
		"power_supply": 12,
		"prototype_free": true,
		"prototype_free_label": "Free prototype (no fuel; temporary)",
		"interaction_marker": false,
	},
	"power_conduit": {
		"footprint": [1, 1],
		"interact_offset": [0, 0],
		"unlock": "",
		"stage": "MVP-02C-B",
		"category": "structure",
		"blocks_movement": false,
		"materials": {},
		"build_seconds": 0.0,
		"conduit": true,
		"prototype_free": true,
		"interaction_marker": false,
	},
	"copper_isolator": {
		"footprint": [1, 1],
		"interact_offset": [0, 0],
		"unlock": "ground_penetrating_scanner",
		"stage": "industrial-materials",
		"category": "structure",
		"blocks_movement": false,
		"materials": {"metal.copper": 1},
		"build_seconds": 3.0,
		"conduit": true,
		"circuit_isolator": true,
		"visual_template": TYPE_POWER_CONDUIT,
		"interaction_marker": false,
	},
	"copper_work_lamp": {
		"footprint": [1, 1],
		"interact_offset": [0, 0],
		"unlock": "ground_penetrating_scanner",
		"stage": "industrial-materials",
		"category": "function",
		"blocks_movement": false,
		"materials": {"wood.plank": 1, "metal.copper": 1},
		"build_seconds": 5.0,
		"power_demand": 2,
		"visual_template": TYPE_POWER_CONDUIT,
	},
	"underground_scanner": {
		"footprint": [2, 2],
		"interact_offset": [0, 2],
		"unlock": "ground_penetrating_scanner",
		"stage": "MVP-02C-B",
		"category": "function",
		"blocks_movement": true,
		"materials": {},
		"build_seconds": 0.0,
		"power_demand": 6,
		"prototype_free": true,
		"interaction_marker": false,
	},
	"deep_driller": {
		"footprint": [2, 2],
		"interact_offset": [0, 2],
		"unlock": "deep_drilling",
		"stage": "MVP-02C-B",
		"category": "function",
		"blocks_movement": true,
		"materials": {},
		"build_seconds": 0.0,
		"power_demand": 8,
		"prototype_free": true,
		"interaction_marker": false,
	},
}


## Keep the original workshop as a template, including its construction bill,
## footprint and interaction offset. Rebuild only on a world-content swap.
static var _source: Array = []
static var _plant_source: Array = []
static var _building_source: Array = []
static var _DEFINITIONS: Dictionary = _BASE:
	get:
		if not is_same(_source, ActiveContent.recipes) or not is_same(_plant_source, ActiveContent.plants) \
				or not is_same(_building_source, ActiveContent.buildings):
			_source = ActiveContent.recipes
			_plant_source = ActiveContent.plants
			_building_source = ActiveContent.buildings
			_DEFINITIONS = _BASE.duplicate()
			var needs_fibre := false
			for row in _source:
				if not row.has("station"):
					_DEFINITIONS[row.id] = _BASE[TYPE_WOOD_WORKSHOP].merged({
						"production_recipe": row.id, "name": row.name, "stage": "mod",
					}, true)
				if row.input.has("plant.material") or row.output.has("plant.material"):
					needs_fibre = true
			var extra: Array = ActiveContent.crop_item_ids()
			if needs_fibre:
				extra.append("plant.material")
			if not extra.is_empty():
				for type_id in [TYPE_WOOD_STORAGE, TYPE_WOOD_STOREHOUSE]:
					var items: Array = _BASE[type_id].storage_items + extra
					_DEFINITIONS[type_id] = _BASE[type_id].merged({"storage_items": items}, true)
			for row in _building_source:
				var variant: Dictionary = _BASE[TYPE_WOOD_STORAGE].merged({
					"name": row.name, "stage": "mod", "storage_items": row.accepts.duplicate(),
					"visual_template": TYPE_WOOD_STORAGE,
				}, true)
				if row.has("materials"):
					variant["materials"] = row.materials.duplicate()
				_DEFINITIONS[row.id] = variant
		return _DEFINITIONS


static func workshop_name(type_id: String) -> String:
	return str(_DEFINITIONS.get(type_id, {}).get("name", ""))


static func is_roof(type_id: String) -> bool:
	return type_id == TYPE_WOOD_ROOF or type_id == TYPE_THATCH_ROOF


static func visual_template(type_id: String) -> String:
	if is_production_type(type_id) and workshop_name(type_id) != "":
		return TYPE_WOOD_WORKSHOP
	return str(_DEFINITIONS.get(type_id, {}).get("visual_template", type_id))


## True when a finished building of this type owns a storage ledger.
static func is_storage_type(type_id: String) -> bool:
	return storage_capacity(type_id) > 0


## Data-only storage variant installed for the current world, not a native building.
static func is_authored_storage_type(type_id: String) -> bool:
	return is_storage_type(type_id) and not _BASE.has(type_id)


## Prototype capacity in individual item units. 0 for non-storage types.
static func storage_capacity(type_id: String) -> int:
	if not _DEFINITIONS.has(type_id):
		return 0
	var raw: Variant = (_DEFINITIONS[type_id] as Dictionary).get("storage_capacity", 0)
	return maxi(0, int(raw))


## Sorted, stable accepted-item set. Empty for non-storage types.
static func storage_accepted_items(type_id: String) -> Array:
	if not _DEFINITIONS.has(type_id):
		return []
	var raw: Variant = (_DEFINITIONS[type_id] as Dictionary).get("storage_items", [])
	if not (raw is Array):
		return []
	var out: Array = []
	for item_v in (raw as Array):
		var item_id: String = str(item_v)
		if item_id != "" and not out.has(item_id):
			out.append(item_id)
	if type_id == TYPE_WOOD_FOOD_BIN:
		for item_id: String in ActiveContent.extra_food_ids():
			if not out.has(item_id):
				out.append(item_id)
	out.sort()
	return out


## True when a finished building of this type owns a production order record.
static func is_production_type(type_id: String) -> bool:
	if not _DEFINITIONS.has(type_id):
		return false
	return str((_DEFINITIONS[type_id] as Dictionary).get("production_recipe", "")) != ""


## Recipe id this building type runs, or "" when it produces nothing.
static func can_hold_plank_reserve(type_id: String) -> bool:
	return bool(_DEFINITIONS.get(type_id, {}).get("plank_reserve", false))


static func production_recipe(type_id: String) -> String:
	if not _DEFINITIONS.has(type_id):
		return ""
	return str((_DEFINITIONS[type_id] as Dictionary).get("production_recipe", ""))


## Power metadata for the derived PowerGrid evaluator; ordinary buildings default to zero.
static func power_supply(type_id: String) -> int:
	if not _DEFINITIONS.has(type_id):
		return 0
	return maxi(0, int((_DEFINITIONS[type_id] as Dictionary).get("power_supply", 0)))


static func can_switch_industrial_power(type_id: String) -> bool:
	return type_id in [TYPE_UNDERGROUND_SCANNER, TYPE_DEEP_DRILLER]


## Opening an isolator removes its electrical cell; turning off a load does not.
static func is_power_isolator(type_id: String) -> bool:
	return is_power_conduit(type_id) and bool(_DEFINITIONS.get(type_id, {}).get("circuit_isolator", false))


static func can_switch_generator(type_id: String) -> bool:
	return type_id == TYPE_BASIC_GENERATOR


## Work lamps and powered workbenches can shed their load like other devices,
## but do not offer the scanner/drill operator command.
static func can_switch_power_consumer(type_id: String) -> bool:
	return can_switch_industrial_power(type_id) or type_id in [TYPE_COPPER_SAWBENCH, TYPE_COPPER_WORK_LAMP]


static func can_toggle_power_setting(type_id: String) -> bool:
	return can_switch_power_consumer(type_id) or is_power_isolator(type_id) or can_switch_generator(type_id)


static func power_demand(type_id: String) -> int:
	if not _DEFINITIONS.has(type_id):
		return 0
	return maxi(0, int((_DEFINITIONS[type_id] as Dictionary).get("power_demand", 0)))


static func is_power_conduit(type_id: String) -> bool:
	if not _DEFINITIONS.has(type_id):
		return false
	return bool((_DEFINITIONS[type_id] as Dictionary).get("conduit", false))


static func is_door(type_id: String) -> bool:
	return bool(_DEFINITIONS.get(type_id, {}).get("door", false))


static func is_room_boundary(type_id: String) -> bool:
	return bool(_DEFINITIONS.get(type_id, {}).get("room_boundary", false))


static func repair_profile(type_id: String) -> Dictionary:
	var profile: Dictionary = _DEFINITIONS.get(type_id, {}).get("repair", {})
	return profile.duplicate()


static func structure_max_health(type_id: String) -> int:
	return int(_DEFINITIONS.get(type_id, {}).get("structure_hp", DEFAULT_STRUCTURE_HP))


static func is_known(type_id: String) -> bool:
	return _DEFINITIONS.has(type_id) or RESERVED_TYPES.has(type_id)


static func is_placeable(type_id: String) -> bool:
	return _DEFINITIONS.has(type_id)


static func is_reserved(type_id: String) -> bool:
	return RESERVED_TYPES.has(type_id)


## Category of a placeable type, or "" when the id is unknown/reserved.
static func category(type_id: String) -> String:
	if not _DEFINITIONS.has(type_id):
		return ""
	return str((_DEFINITIONS[type_id] as Dictionary).get("category", ""))


## Placeable types of one category, sorted. The Architect menu reads this so the
## order never depends on Dictionary iteration.
static func types_in_category(category_id: String) -> Array:
	var result: Array = []
	for type_id in _DEFINITIONS.keys():
		if str((_DEFINITIONS[type_id] as Dictionary).get("category", "")) == category_id:
			result.append(str(type_id))
	result.sort()
	return result


## True when the FINISHED building occupies its cells for movement purposes.
## Blueprints are handled by ColonyState, which only consults this for records
## whose state is `complete`.
static func blocks_movement(type_id: String, for_wildlife: bool = false) -> bool:
	if not _DEFINITIONS.has(type_id):
		return false
	var definition: Dictionary = _DEFINITIONS[type_id]
	return bool(definition.get("blocks_movement", false)) \
		or (for_wildlife and bool(definition.get("blocks_wildlife", false)))


## Exact bill of materials: item type id -> count. Empty means "builds for free"
## (no such type exists today, but the rule is explicit rather than implied).
static func build_materials(type_id: String) -> Dictionary:
	if not _DEFINITIONS.has(type_id):
		return {}
	var raw: Variant = (_DEFINITIONS[type_id] as Dictionary).get("materials", {})
	if not (raw is Dictionary):
		return {}
	var out: Dictionary = {}
	for key in (raw as Dictionary).keys():
		var item_id: String = str(key)
		var count: int = int((raw as Dictionary)[key])
		if item_id != "" and count > 0:
			out[item_id] = count
	return out


## Simulated seconds a finished building needs. 0.0 for unknown ids.
static func build_seconds(type_id: String) -> float:
	if not _DEFINITIONS.has(type_id):
		return 0.0
	return float((_DEFINITIONS[type_id] as Dictionary).get("build_seconds", 0.0))


## 02C buildings are temporary free prototypes until material costs are designed.
static func is_prototype_free(type_id: String) -> bool:
	return bool(_DEFINITIONS.get(type_id, {}).get("prototype_free", false))


## FUNCTION buildings normally expose an interaction cell; prototypes can opt
## out until their player-command behavior exists.
static func has_interaction_marker(type_id: String) -> bool:
	if not _DEFINITIONS.has(type_id):
		return false
	var definition: Dictionary = _DEFINITIONS[type_id] as Dictionary
	if definition.has("interaction_marker"):
		return bool(definition.get("interaction_marker", false))
	return str(definition.get("category", "")) == CATEGORY_FUNCTION


static func prototype_free_label(type_id: String) -> String:
	return str(_DEFINITIONS.get(type_id, {}).get("prototype_free_label", "Free prototype (temporary)"))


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
