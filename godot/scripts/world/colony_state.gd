class_name ColonyState
extends RefCounted

## MVP-02C-A colony state: buildings + research + the (still empty) underground
## deposit ledger that 02C-C will fill.
##
## This object is pure data plus validation. It owns no nodes, no rendering and
## no clock: the controller drives work cycles and calls the mutators below.
##
## Two rules keep it honest:
##   1. deserialize() decodes into locals and only assigns at the very end, so a
##      rejected payload leaves the previous colony state untouched.
##   2. Every invariant that a save file could violate is re-checked here rather
##      than in the loader, so there is exactly one place that decides whether a
##      building id, a footprint or a research value is legal.
##   3. Research progress is a complete record, never a sparse one: serialize()
##      writes a value for every known node and deserialize() rejects a payload
##      that omits any of them, because "missing" and "0 seconds" must not decode
##      to the same thing. A locked node also cannot sit at full progress, and a
##      node with any progress at all needs its prerequisites unlocked: the runtime
##      only accumulates seconds after prereqs_met(), so a save with orphaned
##      partial progress could not have been produced by normal play.

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const RecipeTypesScript = preload("res://scripts/world/recipe_types.gd")
const ResearchTreeScript = preload("res://scripts/world/research_tree.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const GeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const WalkabilityScript = preload("res://scripts/world/walkability.gd")
const FoodConfigScript = preload("res://scripts/world/food_config.gd")
const RestConfigScript = preload("res://scripts/world/rest_config.gd")
const HealthConfigScript = preload("res://scripts/world/health_config.gd")

## Sub-schema of the colony payload. Root WorldSave stays at version 4; this
## counter only tracks the colony object itself.
##   1 -> buildings + research + empty deposit ledger (MVP-02C-A).
##   2 -> adds the colonist cargo ledger (Issue #30).
##   3 -> adds the building lifecycle: state / delivered / progress (MVP-03-A).
##   4 -> adds each colonist's persisted food value (MVP-04A).
##   5 -> adds each colonist's persisted energy value (MVP-04B).
##   6 -> adds the per-building storage ledger (MVP-05A). v5 saves migrate by
##        adding empty storage entries; no existing field is rewritten.
##   7 -> adds the per-building production record: order enabled + committed
##        work seconds (MVP-05B). v6 saves migrate by adding one DISABLED record
##        per existing workshop; nothing else is rewritten, so an upgraded colony
##        never starts producing until the player turns an order on.
## Anything older migrates forward instead of being refused: 1 and 2 both
## describe a colony whose buildings were all finished, so their records become
## complete and their bill is rebuilt from the type table. A pre-food save has
## no `food` field; the controller initialises every current colonist to the
## documented new-colonist default (100) when it adopts the colony. A pre-energy
## save works the same way and starts every colonist at 100 energy.
## v8 adds health, v9 adds underground discovery state.
const SCHEMA_VERSION: int = 10
const THREAT_SCHEMA_VERSION: int = 10
const ThreatsScript = preload("res://scripts/world/frontier_threats.gd")
const UNDERGROUND_SCHEMA_VERSION: int = 9
const UndergroundLedgerScript = preload("res://scripts/world/underground_ledger.gd")
const UndergroundCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const LEGACY_SCHEMA_VERSION: int = 1
## The cargo generation, named so "pre-cargo" and "cargo without lifecycle" stay
## distinguishable without counting up from the bottom.
const CARGO_SCHEMA_VERSION: int = 2
## The generation whose payload carries the food channel. Kept separate from
## SCHEMA_VERSION because "before food" also covers schema 1 and 2 files.
const FOOD_SCHEMA_VERSION: int = 4
## The generation whose payload carries the energy channel.
const ENERGY_SCHEMA_VERSION: int = 5
## The generation whose payload carries the per-building storage ledger.
const STORAGE_SCHEMA_VERSION: int = 6
## The generation whose payload carries the per-building production record.
const PRODUCTION_SCHEMA_VERSION: int = 7
const HEALTH_SCHEMA_VERSION: int = 8
## Building lifecycle fields arrived in v3. Later child-schema bumps must not
## make a v3+ record look like a pre-lifecycle legacy record.
const LIFECYCLE_SCHEMA_VERSION: int = 3
const MAX_FOOD_HOLDERS: int = 64
const MAX_ENERGY_HOLDERS: int = 64
const MAX_HEALTH_HOLDERS: int = 64
const ID_PREFIX: String = "building:"

## Blueprint lifecycle. A blueprint owns its cells (nothing may overlap it) but
## blocks no movement and is not usable until it becomes `complete`.
const STATE_BLUEPRINT: String = "blueprint"
const STATE_COMPLETE: String = "complete"

## Cargo identity lives in its own namespace. A ground stack id encodes the
## chunk, the cell and an allocation ordinal, so carrying one of those around
## would tie a colonist's inventory to a place it has already left.
const CARGO_ID_PREFIX: String = "cargo:"
const MAX_CARGO_RECORDS: int = 4096

const COORD_MIN: int = -2147483648
const COORD_MAX: int = 2147483647

const MAX_BUILDINGS: int = 4096
const MAX_NEXT_ID: int = 1000000
const MAX_PROGRESS_SECONDS: float = 1000000000.0
const PROGRESS_EPSILON: float = 0.000001

## Persistent building id counter. The next placed building gets this number.
var next_building_id: int = 1

## Persistent cargo id counter, independent of the ground-stack namespace.
var next_cargo_id: int = 1

## Set whenever a rule that must be written to disk changed.
var modified: bool = false

## Why the last deserialize() failed; empty after a successful decode.
var last_error: String = ""

var _buildings: Dictionary = {}
var _preferred_construction_site: String = ""
## Vector2i tile -> building id. Runtime only, updated by footprint deltas.
var _occupied: Dictionary = {}
var _floors: Dictionary = {}
var _roofs: Dictionary = {}
var _unlocked: Dictionary = {}
var _progress: Dictionary = {}
## holder colonist stable id -> {cargo_id, item_type_id, count}. One active
## stack per colonist, keyed by stable id (never a node id or array index).
var _cargo: Dictionary = {}
## stable colonist id -> food value in [0, 100]. Authoritative and persisted:
## the HUD, the work provider and the eat commit all read/write this one ledger.
var _food: Dictionary = {}
## stable colonist id -> energy value in [0, 100]. Same contract as _food: one
## authoritative ledger, persisted, written only through the mutators below.
var _energy: Dictionary = {}
## stable colonist id -> health in [0, 100]. A zero value means dead; damage is
## event-driven, so only an explicit threat source may change this ledger.
var _health: Dictionary = {}
var _population = preload("res://scripts/world/population_roster.gd").new()
## True only between decoding a current health schema and validating it against
## the live colonist roster. Prevents a missing save row from becoming full health.
var _health_requires_complete_roster: bool = false
## stable building id -> {"building": id, "items": {item type id -> count}}.
## One authoritative storage ownership bucket per finished storage building.
## It is NOT a global inventory: an item here is physically at that building's
## world tile and can only leave through colonist cargo.
var _storage: Dictionary = {}
## stable building id -> {"building": id, "enabled": bool, "progress": float}.
## One record per finished-or-planned production building. `progress` counts
## COMMITTED simulated work seconds towards the current output unit; the worker's
## own swing, the scheduler claim and any untransferred input reservation stay
## runtime-only, exactly as SDD-04 (as aligned by PR #76) requires.
var _production: Dictionary = {}
var _underground = UndergroundLedgerScript.new()
var _threats = ThreatsScript.new()
## Optional read-only site provider (the shared Walkability service in play).
## When absent, can_place() keeps the data-only gate used by standalone fixtures.
## The controller owns Walkability. A strong back-reference here would
## retain the colony, save session and modified chunks after leaving play.
var _placement_provider: WeakRef = null
## Derived room classification. Only completed sleeping beds are cached; no saved fields.
enum BedRoomComfort { EXPOSED, SHELTERED, FLOORED }
var _room_benefit_cache: Dictionary = {}

## Runtime-only. A completion changes the building art but not its footprint.
## An empty delta means an atomic replacement of the entire colony on load.
signal footprint_changed(cells: Array, occupied: bool)
## Empty id invalidates all render batches after a successful load.
signal building_changed(id: String, origin: Vector2i)
signal power_setting_changed


func _init() -> void:
	_clear()


func _clear() -> void:
	_room_benefit_cache.clear()
	_threats = ThreatsScript.new()
	_underground = UndergroundLedgerScript.new()
	next_building_id = 1
	next_cargo_id = 1
	_buildings = {}
	_preferred_construction_site = ""
	_occupied = {}
	_floors = {}
	_roofs = {}
	_unlocked = {}
	_progress = {}
	_cargo = {}
	_food = {}
	_energy = {}
	_health = {}
	_population = preload("res://scripts/world/population_roster.gd").new()
	_health_requires_complete_roster = false
	_storage = {}
	_production = {}
	modified = false
	for tech_id in ResearchTreeScript.all_ids():
		_progress[str(tech_id)] = 0.0


## Wires the live Walkability service into the placement gate. The provider is
## never serialized: it is a view of the current world, reconstructed on load.
func set_placement_provider(provider: Object) -> void:
	if provider == null:
		_placement_provider = null
	elif placement_provider() != provider:
		_placement_provider = weakref(provider)


func placement_provider() -> Object:
	return _placement_provider.get_ref() if _placement_provider != null else null


## --- Buildings -------------------------------------------------------------

func building_count() -> int:
	return _buildings.size()


## Numeric order, so HUD text and serialized arrays never follow hash order.
func building_ids() -> Array:
	# Dictionary preserves insertion order. Placement appends increasing ids,
	# demolition preserves survivor order, and deserialize normalizes old saves.
	return _buildings.keys()


## Snapshot keys only. Views must not mutate the authoritative occupancy map.
func occupied_tiles() -> Array:
	if _floors.is_empty() and _roofs.is_empty():
		return _occupied.keys()
	var covered := _occupied.duplicate()
	covered.merge(_floors)
	covered.merge(_roofs)
	return covered.keys()


func has_building(building_id: String) -> bool:
	return _buildings.has(building_id)


## Returns a copy so callers cannot mutate the registry by accident.
func get_building(building_id: String) -> Dictionary:
	if not _buildings.has(building_id):
		return {}
	return (_buildings[building_id] as Dictionary).duplicate()


## On a load this controls demand; on an isolator it opens the circuit.
## Omit the on-state so legacy saves need no migration.
func set_industrial_power_disabled(id: String, disabled: bool) -> bool:
	if not _buildings.has(id) or not is_complete(id):
		return false
	var record: Dictionary = _buildings[id]
	if not BuildingTypesScript.can_toggle_power_setting(str(record["type"])):
		return false
	if bool(record.get("power_disabled", false)) == disabled:
		return true
	if disabled:
		record["power_disabled"] = true
	else:
		record.erase("power_disabled")
	modified = true
	power_setting_changed.emit()
	return true


## Priority is a property of an existing completed consumer, not power stored
## in a save. Both the world power cache and visual lights use the same event.
func set_power_priority(id: String, enabled: bool) -> bool:
	if not is_complete(id) or BuildingTypesScript.power_demand(str(get_building(id).get("type", ""))) <= 0:
		return false
	var record: Dictionary = _buildings[id]
	if bool(record.get("power_priority", false)) == enabled:
		return true
	if enabled:
		record["power_priority"] = true
	else:
		record.erase("power_priority")
	modified = true
	power_setting_changed.emit()
	return true


## Admission is per completed wooden door. The absent state preserves the
## default block used by older saves; resident walkability is independent.
func set_wildlife_door_open(id: String, allow_passage: bool) -> bool:
	if not is_complete(id):
		return false
	var record: Dictionary = _buildings[id]
	if not BuildingTypesScript.is_door(str(record.get("type", ""))):
		return false
	if bool(record.get("wildlife_door_open", false)) == allow_passage:
		return true
	if allow_passage:
		record["wildlife_door_open"] = true
	else:
		record.erase("wildlife_door_open")
	modified = true
	return true


## Player intake policy only; static storage eligibility and existing contents stay intact.
func pantry_meals_only(id: String) -> bool:
	return bool((_buildings.get(id, {}) as Dictionary).get("pantry_meals_only", false))


func set_pantry_meals_only(id: String, enabled: bool) -> bool:
	if not is_complete(id) or str((_buildings[id] as Dictionary).get("type", "")) != BuildingTypesScript.TYPE_WOOD_FOOD_BIN:
		return false
	var record: Dictionary = _buildings[id]
	if bool(record.get("pantry_meals_only", false)) == enabled:
		return true
	if enabled:
		record["pantry_meals_only"] = true
	else:
		record.erase("pantry_meals_only")
	modified = true
	return true


## An incoming policy, not a physical stock restriction. Withdrawals, saves
## and exact ledger rollback must still work while a pantry is paused.
func pantry_intake_paused(id: String) -> bool:
	return bool((_buildings.get(id, {}) as Dictionary).get("pantry_intake_paused", false))


func set_pantry_intake_paused(id: String, paused: bool) -> bool:
	if not is_complete(id) or str((_buildings[id] as Dictionary).get("type", "")) != BuildingTypesScript.TYPE_WOOD_FOOD_BIN:
		return false
	var record: Dictionary = _buildings[id]
	if bool(record.get("pantry_intake_paused", false)) == paused:
		return true
	if paused:
		record["pantry_intake_paused"] = true
	else:
		record.erase("pantry_intake_paused")
	modified = true
	return true


## Changes incoming wood orders only. Historical stock and ledger rollback remain valid.
## A live resident preference, not an occupancy lock or a work target.
func bed_preference_owner(id: String) -> String:
	var record: Dictionary = _buildings.get(id, {})
	if str(record.get("type", "")) != BuildingTypesScript.TYPE_WOOD_BED or not is_complete(id):
		return ""
	var owner := str(record.get("preferred_bed_owner", ""))
	return owner if _population.contains(owner) and is_alive(owner) else ""


func preferred_bed_of(resident: String) -> String:
	if resident.is_empty():
		return ""
	for bed: String in buildings_of_type(BuildingTypesScript.TYPE_WOOD_BED):
		if bed_preference_owner(bed) == resident:
			return bed
	return ""


## The controller already checked the two beds' live occupancy. Recheck both
## ownership records before updating either one; no extra saved relationship.
func reassign_preferred_bed(id: String, previous: String, resident: String, expected_old_bed: String) -> bool:
	if previous.is_empty() or resident.is_empty() or previous == resident \
			or not _population.contains(resident) or not is_alive(resident) \
			or bed_preference_owner(id) != previous or preferred_bed_of(resident) != expected_old_bed:
		return false
	if not expected_old_bed.is_empty():
		(_buildings[expected_old_bed] as Dictionary).erase("preferred_bed_owner")
	_buildings[id]["preferred_bed_owner"] = resident
	modified = true
	return true


func set_bed_preference(id: String, resident: String, assigned: bool) -> bool:
	if resident.is_empty() or not _population.contains(resident) or not is_alive(resident) \
			or not is_complete(id) or str((_buildings[id] as Dictionary).get("type", "")) != BuildingTypesScript.TYPE_WOOD_BED:
		return false
	var owner := bed_preference_owner(id)
	if assigned:
		if not owner.is_empty():
			return false
		for bed: String in buildings_of_type(BuildingTypesScript.TYPE_WOOD_BED):
			if bed_preference_owner(bed) == resident:
				(_buildings[bed] as Dictionary).erase("preferred_bed_owner")
		_buildings[id]["preferred_bed_owner"] = resident
	else:
		if owner != resident:
			return false
		(_buildings[id] as Dictionary).erase("preferred_bed_owner")
	modified = true
	return true


func wood_intake_mode(id: String) -> String:
	return str((_buildings.get(id, {}) as Dictionary).get("wood_intake_mode", "both"))


func set_wood_intake_mode(id: String, mode: String) -> bool:
	if not is_complete(id) or mode not in ["both", "logs", "planks"]:
		return false
	var record: Dictionary = _buildings[id]
	if str(record.get("type", "")) not in [BuildingTypesScript.TYPE_WOOD_STORAGE, BuildingTypesScript.TYPE_WOOD_STOREHOUSE]:
		return false
	if wood_intake_mode(id) == mode:
		return true
	if mode == "both":
		record.erase("wood_intake_mode")
	else:
		record["wood_intake_mode"] = mode
	modified = true
	return true


func wood_intake_allows(id: String, item: String) -> bool:
	var mode := wood_intake_mode(id)
	return mode == "both" or (mode == "logs" and item == ItemTypesScript.ID_WOOD_LOG) \
		or (mode == "planks" and item == ItemTypesScript.ID_WOOD_PLANK)


## A pause controls new automatic work only; it does not own any current ticket.
func blueprint_auto_dispatch_paused(id: String) -> bool:
	return bool((_buildings.get(id, {}) as Dictionary).get("blueprint_auto_dispatch_paused", false))


func set_blueprint_auto_dispatch_paused(id: String, paused: bool) -> bool:
	if building_state(id) != STATE_BLUEPRINT or blueprint_auto_dispatch_paused(id) == paused:
		return false
	var record: Dictionary = _buildings[id]
	if paused:
		record["blueprint_auto_dispatch_paused"] = true
	else:
		record.erase("blueprint_auto_dispatch_paused")
	modified = true
	return true


## One saved preference for future automatic construction, not a work claim.
func preferred_construction_site() -> String:
	return _preferred_construction_site


func set_preferred_construction_site(id: String) -> bool:
	if not id.is_empty() and building_state(id) != STATE_BLUEPRINT:
		return false
	if id != _preferred_construction_site:
		_preferred_construction_site = id
		modified = true
	return true


func building_at_tile(tile: Vector2i) -> Dictionary:
	var id: String = str(_occupied.get(tile, ""))
	if id == "":
		return {}
	return get_building(id)


## Floor finishes are a distinct layer, not furniture or a walkability blocker.
func floor_at_tile(tile: Vector2i) -> Dictionary:
	return get_building(str(_floors.get(tile, "")))


func roof_at_tile(tile: Vector2i) -> Dictionary:
	return get_building(str(_roofs.get(tile, "")))


## A dining seat is usable only next to a real completed table.
func is_dining_seat(tile: Vector2i) -> bool:
	var chair: Dictionary = building_at_tile(tile)
	if str(chair.get("type", "")) != BuildingTypesScript.TYPE_WOOD_CHAIR or str(chair.get("state", "")) != STATE_COMPLETE:
		return false
	for direction in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var table: Dictionary = building_at_tile(tile + direction)
		if str(table.get("type", "")) == BuildingTypesScript.TYPE_WOOD_TABLE and str(table.get("state", "")) == STATE_COMPLETE:
			return true
	return false


## Rooms are derived from completed walls and doors, not a second saved map.
## Doors partition rooms without blocking the existing movement system.
const MAX_ROOM_CELLS: int = 256


func _room_boundary(tile: Vector2i) -> bool:
	var record: Dictionary = building_at_tile(tile)
	return str(record.get("state", "")) == STATE_COMPLETE \
		and BuildingTypesScript.is_room_boundary(str(record.get("type", "")))


## Classify enclosed space on demand. Furniture does not partition a room.
## A search exceeding the prototype limit is reported as open/too large;
## a partially constructed wall never seals a room.
func room_at(tile: Vector2i, include_doorless_cells: bool = false, include_roof_gap := false) -> Dictionary:
	return _room_at_with_roof_preview_memo(tile, include_doorless_cells, null, include_roof_gap)


func _memo_roof_component(memo: Variant, connected_cells: Array[Vector2i], enclosed: bool) -> void:
	if memo is Dictionary:
		for member: Vector2i in connected_cells:
			(memo as Dictionary)[member] = enclosed


func _room_at_with_roof_preview_memo(tile: Vector2i, include_doorless_cells: bool,
		roof_preview_memo: Variant, include_roof_gap := false) -> Dictionary:
	if _room_boundary(tile):
		if roof_preview_memo is Dictionary:
			(roof_preview_memo as Dictionary)[tile] = false
		return {"enclosed": false, "reason": "boundary"}
	var pending: Array[Vector2i] = [tile]
	var seen: Dictionary = {tile: true}
	var furniture: Dictionary = {}
	var floor_count: int = 0
	var roof_count: int = 0
	var roof_gap := Vector2i.ZERO
	var beds: int = 0
	var dining_seats: int = 0
	var stoves: int = 0
	var storage: int = 0
	var doors: Dictionary = {}
	var cursor: int = 0
	while cursor < pending.size():
		var current: Vector2i = pending[cursor]
		cursor += 1
		var floor: Dictionary = floor_at_tile(current)
		if str(floor.get("state", "")) == STATE_COMPLETE:
			floor_count += 1
		if str(roof_at_tile(current).get("state", "")) == STATE_COMPLETE:
			roof_count += 1
		elif include_roof_gap:
			roof_gap = current
		var record: Dictionary = building_at_tile(current)
		var id: String = str(record.get("id", ""))
		if id != "" and not furniture.has(id) and str(record.get("state", "")) == STATE_COMPLETE:
			furniture[id] = true
			var type_id: String = str(record.get("type", ""))
			if type_id == BuildingTypesScript.TYPE_WOOD_BED:
				beds += 1
			elif type_id == BuildingTypesScript.TYPE_WOOD_CHAIR and is_dining_seat(current):
				dining_seats += 1
			elif type_id == BuildingTypesScript.TYPE_WOOD_COOKSTOVE:
				stoves += 1
			elif BuildingTypesScript.is_storage_type(type_id):
				storage += 1
		for direction in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var nx: int = int(current.x) + int(direction.x)
			var ny: int = int(current.y) + int(direction.y)
			if not _is_coord(nx) or not _is_coord(ny):
				_memo_roof_component(roof_preview_memo, pending, false)
				return {"enclosed": false, "reason": "open_or_large"}
			var neighbor := Vector2i(nx, ny)
			if seen.has(neighbor):
				continue
			if _room_boundary(neighbor):
				var boundary: Dictionary = building_at_tile(neighbor)
				if BuildingTypesScript.is_door(str(boundary.get("type", ""))):
					doors[str(boundary.get("id", ""))] = true
				continue
			if pending.size() >= MAX_ROOM_CELLS:
				_memo_roof_component(roof_preview_memo, pending, false)
				return {"enclosed": false, "reason": "open_or_large"}
			seen[neighbor] = true
			pending.append(neighbor)
	_memo_roof_component(roof_preview_memo, pending, true)
	# Mixed-use rooms remain legal. The role is descriptive, never a build rule.
	var role: String = "empty"
	var uses: int = int(beds > 0) + int(stoves > 0) + int(storage > 0) + int(dining_seats > 0)
	if uses > 1:
		role = "mixed"
	elif beds > 0:
		role = "bedroom"
	elif stoves > 0:
		role = "kitchen"
	elif storage > 0:
		role = "storage"
	elif dining_seats > 0:
		role = "dining"
	elif not furniture.is_empty():
		role = "general"
	var room := {"enclosed": true, "role": role, "area": pending.size(),
		"floor_count": floor_count, "roof_count": roof_count, "sheltered": roof_count == pending.size(),
		"beds": beds, "stoves": stoves,
		"storage": storage, "dining_seats": dining_seats, "doors": doors.size()}
	if include_doorless_cells and doors.is_empty():
		room["closed_cells"] = pending
	if include_roof_gap and roof_count == pending.size() - 1:
		room["last_roof_gap"] = roof_gap
	return room


## Reuse the room's completed walls/doors/roof/floor snapshot. Beds and
## research benches share one per-building cache and structural invalidation.
func bed_room_comfort(id: String) -> int:
	if _room_benefit_cache.has(id):
		return int(_room_benefit_cache[id])
	var record: Dictionary = _buildings.get(id, {})
	if record.get("type", "") != BuildingTypesScript.TYPE_WOOD_BED or record.get("state", "") != STATE_COMPLETE:
		return BedRoomComfort.EXPOSED
	var tile := Vector2i(int(record.x), int(record.y))
	var room := room_at(tile)
	var grade := BedRoomComfort.EXPOSED
	if bool(room.get("sheltered", false)):
		grade = BedRoomComfort.FLOORED if int(room.get("floor_count", 0)) == int(room.get("area", -1)) \
			else BedRoomComfort.SHELTERED
	_room_benefit_cache[id] = grade
	return grade


func bed_is_sheltered(id: String) -> bool:
	return bed_room_comfort(id) >= BedRoomComfort.SHELTERED


## Read only during a real research work cycle. Roof over a single square
## is not a study; the bench's accessible interaction cell must share a
## fully roofed enclosure with an ordinary completed door.
func research_bench_is_sheltered(id: String) -> bool:
	var key := "research:" + id
	if _room_benefit_cache.has(key):
		return int(_room_benefit_cache[key]) != 0
	var record: Dictionary = _buildings.get(id, {})
	if record.get("type", "") != BuildingTypesScript.TYPE_RESEARCH_BENCH or record.get("state", "") != STATE_COMPLETE:
		return false
	var station := building_interact_tile(id)
	var sheltered := false
	if str(roof_at_tile(station).get("state", "")) == STATE_COMPLETE:
		var room := room_at(station)
		sheltered = bool(room.get("sheltered", false)) and int(room.get("doors", 0)) > 0
	_room_benefit_cache[key] = int(sheltered)
	return sheltered


func _invalidate_room_benefits(type_id: String, id: String) -> void:
	if BuildingTypesScript.is_room_boundary(type_id) \
			or BuildingTypesScript.is_roof(type_id) or type_id == BuildingTypesScript.TYPE_WOOD_FLOOR:
		_room_benefit_cache.clear()
	elif type_id == BuildingTypesScript.TYPE_WOOD_BED:
		_room_benefit_cache.erase(id)
	elif type_id == BuildingTypesScript.TYPE_RESEARCH_BENCH:
		_room_benefit_cache.erase("research:" + id)


func building_origin(building_id: String) -> Vector2i:
	var record: Dictionary = get_building(building_id)
	if record.is_empty():
		return Vector2i.ZERO
	return Vector2i(int(record.get("x", 0)), int(record.get("y", 0)))


func building_interact_tile(building_id: String) -> Vector2i:
	var record: Dictionary = get_building(building_id)
	if record.is_empty():
		return Vector2i.ZERO
	return BuildingTypesScript.interact_tile(str(record.get("type", "")), building_origin(building_id))


## These nonblocking fixtures can share the floor layer even while it is
## unfinished. Neither layer owns the other's construction or removal.
func floor_can_share_furniture_type(type_id: String) -> bool:
	return type_id in [
		BuildingTypesScript.TYPE_WOOD_BED,
		BuildingTypesScript.TYPE_WOOD_CHAIR,
		BuildingTypesScript.TYPE_POWER_CONDUIT,
	]


## Placement gate. Kept separate from place_building() so a UI can preview
## validity without touching state. With a site provider attached this is also
## the single rule used by the click path: preview and commit both land here.
func can_place(type_id: String, origin: Vector2i, remembered_terrain: Callable = Callable()) -> Dictionary:
	return _can_place_with_entries(type_id, origin, null, null, "", remembered_terrain)


## Read-only, one synchronous wall preview. Each cell still passes every
## placement rule. The real commit always calls the ordinary fresh can_place.
func preview_buildable_wall_tiles(tiles: Array) -> Array:
	var accepted: Array = []
	if tiles.is_empty():
		return accepted
	var external_entries: Dictionary = {}
	for previous in _buildings.values():
		var entry: Variant = _external_placement_entry(previous as Dictionary)
		if entry != null:
			external_entries[entry] = true
	for tile: Vector2i in tiles:
		if bool(_can_place_with_entries(BuildingTypesScript.TYPE_WOOD_WALL, tile, external_entries).get("ok", false)):
			accepted.append(tile)
	return accepted


func _external_placement_entry(previous: Dictionary) -> Variant:
	var type_id := str(previous.get("type", ""))
	var origin := Vector2i(int(previous.get("x", 0)), int(previous.get("y", 0)))
	var entry: Vector2i = BuildingTypesScript.interact_tile(type_id, origin)
	return null if BuildingTypesScript.footprint_cells(type_id, origin).has(entry) else entry


## One synchronous rectangle only. All discovered cells are connected to the
## same origin: a real room result colors that component, and a coordinate
## escape or the room-size limit proves the reachable component is open for
## every member. No marks survive this preview; wall changes affect the next.
func preview_buildable_roof_tiles(tiles: Array, type_id: String = BuildingTypesScript.TYPE_WOOD_ROOF) -> Array:
	var accepted: Array = []
	if not BuildingTypesScript.is_roof(type_id):
		return accepted
	var enclosures: Dictionary = {}
	for tile: Vector2i in tiles:
		if bool(_can_place_with_entries(type_id, tile, null, enclosures).get("ok", false)):
			accepted.append(tile)
	return accepted


## A floor sweep has a bounded rectangle and is read-only. Reuse the real
## source-priority lookup's short query while evaluating the whole preview,
## so a not-yet-active chunk isn't regenerated once per target or approach.
## An already-open owner retains its scope; commit never uses this preview.
func preview_buildable_floor_tiles(tiles: Array) -> Array:
	var accepted: Array = []
	if tiles.is_empty():
		return accepted
	var walk := placement_provider() as WalkabilityScript
	var owns_query := walk != null and not walk.query_is_open()
	if owns_query:
		walk.begin_query()
	for tile: Vector2i in tiles:
		if bool(can_place(BuildingTypesScript.TYPE_WOOD_FLOOR, tile).get("ok", false)):
			accepted.append(tile)
	if owns_query:
		walk.end_query()
	return accepted


func recheck_blueprint_site(building_id: String) -> bool:
	if building_state(building_id) != STATE_BLUEPRINT:
		return false
	var record: Dictionary = _buildings[building_id]
	return bool(_can_place_with_entries(str(record.type), Vector2i(record.x, record.y),
		null, null, building_id).get("ok", false))


func _can_place_with_entries(type_id: String, origin: Vector2i, external_entries: Variant,
		roof_preview_memo: Variant = null, own_blueprint: String = "",
		remembered_terrain: Callable = Callable()) -> Dictionary:
	var use_memory := remembered_terrain.is_valid()
	if use_memory and (BuildingTypesScript.is_roof(type_id) or BuildingTypesScript.is_prototype_free(type_id)):
		return {"ok": false, "error": tr("Observe this building site before placing it")}
	if BuildingTypesScript.is_reserved(type_id):
		return {"ok": false, "error": tr("building type '%s' is reserved for a later MVP-02C stage") % type_id}
	if not BuildingTypesScript.is_placeable(type_id):
		return {"ok": false, "error": tr("unknown building type '%s'") % type_id}
	if own_blueprint.is_empty() and _buildings.size() >= MAX_BUILDINGS:
		return {"ok": false, "error": tr("building limit reached (%d)") % MAX_BUILDINGS}
	var required_tech: String = BuildingTypesScript.required_tech(type_id)
	if required_tech != "" and not is_unlocked(required_tech):
		return {"ok": false, "error": tr("building type '%s' requires research '%s'") % [type_id, required_tech]}
	# Vector2i components are int32, so `origin + size - 1` can wrap inside
	# footprint_cells(). Do the edge test in plain ints before asking for cells.
	var size: Vector2i = BuildingTypesScript.footprint(type_id)
	if not _is_coord(int(origin.x) + int(size.x) - 1) \
		or not _is_coord(int(origin.y) + int(size.y) - 1):
		return {"ok": false, "error": tr("footprint leaves the int32 coordinate range")}
	var cells: Array = BuildingTypesScript.footprint_cells(type_id, origin)
	for cell in cells:
		var tile: Vector2i = cell
		if not _is_coord(tile.x) or not _is_coord(tile.y):
			return {"ok": false, "error": tr("footprint leaves the int32 coordinate range")}
		if BuildingTypesScript.is_roof(type_id):
			if _roofs.has(tile) and str(_roofs[tile]) != own_blueprint:
				return {"ok": false, "error": tr("Tile already has a roof")}
			var enclosed: bool
			if roof_preview_memo is Dictionary:
				var memo: Dictionary = roof_preview_memo
				if memo.has(tile):
					enclosed = bool(memo[tile])
				else:
					enclosed = bool(_room_at_with_roof_preview_memo(tile, false, memo).get("enclosed", false))
			else:
				enclosed = bool(room_at(tile).get("enclosed", false))
			if not enclosed:
				return {"ok": false, "error": tr("Build a closed room before roofing")}
			continue
		var occupied_by: String = str(_occupied.get(tile, ""))
		var floor_id: String = str(_floors.get(tile, ""))
		if floor_id != "" and floor_id != own_blueprint and (type_id == BuildingTypesScript.TYPE_WOOD_FLOOR \
				or (not is_complete(floor_id) and not floor_can_share_furniture_type(type_id))):
			return {"ok": false, "error": tr("Tile already has a floor or unfinished floor")}
		if occupied_by != "" and occupied_by != own_blueprint and not (type_id == BuildingTypesScript.TYPE_WOOD_FLOOR \
				and floor_can_share_furniture_type(str(get_building(occupied_by).get("type", "")))):
			return {"ok": false, "error": tr("footprint overlaps building '%s' at (%d,%d)") % [occupied_by, tile.x, tile.y]}
	# Blocking construction must not cover the outside tile another building
	# uses to work, even if that building is still a blueprint.
	if BuildingTypesScript.blocks_movement(type_id):
		var blocked_entry: Variant = null
		if external_entries is Dictionary:
			# Only the 1×1 wall batch supplies this local index.
			for tile: Vector2i in cells:
				if (external_entries as Dictionary).has(tile):
					blocked_entry = tile
					break
		else:
			for value in _buildings.values():
				var previous: Dictionary = value
				if str(previous.get("id", "")) == own_blueprint:
					continue
				var previous_type := str(previous.get("type", ""))
				var previous_origin := Vector2i(int(previous.get("x", 0)), int(previous.get("y", 0)))
				var previous_entry: Vector2i = BuildingTypesScript.interact_tile(previous_type, previous_origin)
				if cells.has(previous_entry) and not BuildingTypesScript.footprint_cells(previous_type, previous_origin).has(previous_entry):
					blocked_entry = previous_entry
					break
		if blocked_entry != null:
			var tile: Vector2i = blocked_entry
			return {"ok": false, "error": tr("Would block another building's interaction tile (%d,%d)") % [tile.x, tile.y]}
	if _placement_provider == null and not use_memory:
		return {"ok": true, "error": ""}
	# SDD-03 §4.2: terrain rules apply to every footprint cell, not just the
	# origin. Only water is forbidden here; corruption is deliberately not a
	# placement rule (§2.1 / §9.3).
	for cell in cells:
		var tile: Vector2i = cell
		var info: Dictionary
		if use_memory:
			var terrain := int(remembered_terrain.call(tile))
			info = {"available": terrain >= 0, "terrain": terrain}
		else:
			info = _placement_tile_info(tile)
		if not bool(info.get("available", false)):
			return {"ok": false, "error": tr("terrain data is unavailable at (%d,%d)") % [tile.x, tile.y]}
		if str(info.get("reason", "")) == WalkabilityScript.REASON_WORLD_BOUNDARY:
			return {"ok": false, "error": tr("cannot build outside world bounds at (%d,%d)") % [tile.x, tile.y]}
		if int(info.get("terrain", -1)) == GeneratorScript.TERRAIN_OCEAN \
			or str(info.get("reason", "")) == WalkabilityScript.REASON_OCEAN:
			return {"ok": false, "error": tr("cannot build on ocean or deep water at (%d,%d)") % [tile.x, tile.y]}
	# A plan based on memory cannot read live access or its interaction cell.
	# Both are checked by the same gate when the first worker reaches the site.
	if use_memory:
		return {"ok": true, "error": ""}
	# SDD-03 §4.1/§4.3: a plan nobody can reach is not a buildable plan.
	var access: Dictionary = _construction_access(type_id, origin)
	if not bool(access.get("ok", false)):
		return access
	# A functional building must still be usable once its own footprint starts
	# blocking movement. Types whose declared interact cell is inside their own
	# footprint (walls/doors) have no such external function to preserve.
	var inside: Dictionary = {}
	for cell in cells:
		inside[cell] = true
	var interact: Vector2i = BuildingTypesScript.interact_tile(type_id, origin)
	if not inside.has(interact) and not _site_tile_usable(interact):
		return {"ok": false, "error": tr("functional interaction tile (%d,%d) is blocked; the finished building would be unusable") % [interact.x, interact.y]}
	return {"ok": true, "error": ""}


## Read-only view of one tile through the attached provider. Walkability.check()
## caches per query but never mutates the world, so preview() stays side-effect
## free. A missing provider is only legal for standalone data fixtures.
func _placement_tile_info(tile: Vector2i) -> Dictionary:
	if not _is_coord(tile.x) or not _is_coord(tile.y):
		return {"available": false, "walkable": false,
			"reason": WalkabilityScript.REASON_INVALID, "terrain": -1}
	# Expired is distinct from never configured. Live-world checks must
	# refuse placement when the service disappears.
	var provider := placement_provider()
	if provider == null or not provider.has_method("check"):
		return {"available": false, "walkable": false,
			"reason": WalkabilityScript.REASON_UNAVAILABLE, "terrain": -1}
	var raw: Variant = provider.call("check", tile)
	if not (raw is Dictionary):
		return {"available": false, "walkable": false,
			"reason": WalkabilityScript.REASON_UNAVAILABLE, "terrain": -1}
	var result: Dictionary = raw as Dictionary
	return {
		"available": bool(result.get("available", false)),
		"walkable": bool(result.get("walkable", false)),
		"reason": str(result.get("reason", WalkabilityScript.REASON_UNAVAILABLE)),
		"terrain": int(result.get("terrain", -1)),
	}


## A cell can host a builder or a player interaction only when it is passable
## now and no planned wall will take it over later. Finished doors stay usable.
func _site_tile_usable(tile: Vector2i) -> bool:
	var info: Dictionary = _placement_tile_info(tile)
	if not bool(info.get("available", false)) or not bool(info.get("walkable", false)):
		return false
	var id: String = str(_occupied.get(tile, ""))
	if id != "" and _buildings.has(id):
		var record: Dictionary = _buildings[id] as Dictionary
		if str(record.get("state", STATE_COMPLETE)) == STATE_BLUEPRINT \
			and BuildingTypesScript.blocks_movement(str(record.get("type", ""))):
			return false
	return true


## Cells outside the footprint where a builder could stand. The construction
## planner (ExplorationScript.APPROACH_ORDER) uses eight neighbours and accepts
## diagonal adjacency, so the placement gate must use the same eight cells.
## This checks local tile usability only: it is not a promise about a global
## path from any given colonist, and the reason says "usable" for that reason.
func _construction_access(type_id: String, origin: Vector2i) -> Dictionary:
	var cells: Array = BuildingTypesScript.footprint_cells(type_id, origin)
	var inside: Dictionary = {}
	for cell in cells:
		inside[cell] = true
	var dirs: Array[Vector2i] = [
		Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1),
		Vector2i(-1, -1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(1, 1),
	]
	var candidates: Array[Vector2i] = []
	for cell in cells:
		var tile: Vector2i = cell
		for dir in dirs:
			var step: Vector2i = dir
			var nx: int = int(tile.x) + int(step.x)
			var ny: int = int(tile.y) + int(step.y)
			if not _is_coord(nx) or not _is_coord(ny):
				continue
			var neighbour: Vector2i = Vector2i(nx, ny)
			if inside.has(neighbour) or candidates.has(neighbour):
				continue
			candidates.append(neighbour)
	for tile in candidates:
		if _site_tile_usable(tile):
			return {"ok": true, "error": ""}
	return {"ok": false, "error": tr("no usable construction position around the footprint at (%d,%d)") % [origin.x, origin.y]}


## Instant, free placement of a FINISHED building.
##
## Kept as the direct path because it is what every pre-MVP-03 caller (and the
## 02C-A regression suite) means by "place a bench": the building exists, works
## and can be researched at immediately. Gameplay places blueprints instead --
## see place_blueprint().
## Only the finished single-tile table is repositionable. No new ID, materials
## or build progress: both footprint map changes precede observer notifications.
func nudge_wood_table(id: String, source: Vector2i, target: Vector2i) -> bool:
	var record: Dictionary = _buildings.get(id, {})
	if str(record.get("type", "")) != BuildingTypesScript.TYPE_WOOD_TABLE \
			or str(record.get("state", "")) != STATE_COMPLETE \
			or building_origin(id) != source or _occupied.get(source, "") != id \
			or absi(target.x - source.x) + absi(target.y - source.y) != 1:
		return false
	if not bool(can_place(BuildingTypesScript.TYPE_WOOD_TABLE, target).get("ok", false)):
		return false
	_occupied.erase(source)
	_occupied[target] = id
	record["x"] = target.x
	record["y"] = target.y
	modified = true
	building_changed.emit(id, target)
	if not _floors.has(source) and not _roofs.has(source):
		footprint_changed.emit([source], false)
	footprint_changed.emit([target], true)
	return true


func place_building(type_id: String, origin: Vector2i) -> Dictionary:
	var gate: Dictionary = can_place(type_id, origin)
	if not bool(gate.get("ok", false)):
		return {"ok": false, "id": "", "error": str(gate.get("error", "placement rejected"))}
	if next_building_id > MAX_NEXT_ID:
		return {"ok": false, "id": "", "error": "building id counter exhausted"}
	var building_id: String = "%s%d" % [ID_PREFIX, next_building_id]
	_buildings[building_id] = _complete_record(building_id, type_id, origin)
	_init_storage(building_id, type_id)
	_init_production(building_id, type_id)
	next_building_id += 1
	modified = true
	_set_footprint(building_id, true)
	return {"ok": true, "id": building_id, "error": ""}


## Place a BLUEPRINT: the site exists, owns its cells and is saved, but it is
## not a building yet. Nothing can overlap it; it blocks no movement; it is not
## a valid research target. `id` is the same stable id the finished building will
## keep, so every reference (a colonist's haul job, a HUD row, a save) survives
## the completion instead of having to be re-pointed.
func place_blueprint(type_id: String, origin: Vector2i, remembered_terrain: Callable = Callable()) -> Dictionary:
	var gate: Dictionary = can_place(type_id, origin, remembered_terrain)
	if not bool(gate.get("ok", false)):
		return {"ok": false, "id": "", "error": str(gate.get("error", "placement rejected"))}
	if next_building_id > MAX_NEXT_ID:
		return {"ok": false, "id": "", "error": "building id counter exhausted"}
	var building_id: String = "%s%d" % [ID_PREFIX, next_building_id]
	var delivered: Dictionary = {}
	for item_id in BuildingTypesScript.build_materials(type_id).keys():
		delivered[str(item_id)] = 0
	_buildings[building_id] = {
		"id": building_id,
		"type": type_id,
		"x": origin.x,
		"y": origin.y,
		"state": STATE_BLUEPRINT,
		"delivered": delivered,
		"progress": 0.0,
	}
	_init_storage(building_id, type_id)
	_init_production(building_id, type_id)
	next_building_id += 1
	modified = true
	_set_footprint(building_id, true)
	return {"ok": true, "id": building_id, "error": ""}


func _complete_record(building_id: String, type_id: String, origin: Vector2i) -> Dictionary:
	var delivered: Dictionary = {}
	var bill: Dictionary = BuildingTypesScript.build_materials(type_id)
	for item_id in bill.keys():
		delivered[str(item_id)] = int(bill[item_id])
	var record := {
		"id": building_id,
		"type": type_id,
		"x": origin.x,
		"y": origin.y,
		"state": STATE_COMPLETE,
		"delivered": delivered,
		"progress": BuildingTypesScript.build_seconds(type_id),
	}
	if BuildingTypesScript.is_power_isolator(type_id):
		record["power_disabled"] = true
	return record


## Storage is created with the building and keeps the same stable id for its
## whole life. An empty entry is written explicitly so a save never has to guess
## whether "missing storage" means empty or corrupt.
func _init_storage(building_id: String, type_id: String) -> void:
	if BuildingTypesScript.is_storage_type(type_id):
		_storage[building_id] = {"building": building_id, "items": {}}


## Production records are created with the building, like storage. A brand-new
## workshop starts with its order OFF: an order is a player decision, and a
## blueprint cannot run one anyway.
func _init_production(building_id: String, type_id: String) -> void:
	if BuildingTypesScript.is_production_type(type_id):
		_production[building_id] = {"building": building_id, "enabled": false, "progress": 0.0}


## "blueprint" / "complete" / "" for an unknown id.
func building_state(building_id: String) -> String:
	if not _buildings.has(building_id):
		return ""
	return str((_buildings[building_id] as Dictionary).get("state", STATE_COMPLETE))


func is_complete(building_id: String) -> bool:
	return building_state(building_id) == STATE_COMPLETE


## Exact bill of this blueprint. Empty for unknown ids.
func build_materials(building_id: String) -> Dictionary:
	if not _buildings.has(building_id):
		return {}
	return BuildingTypesScript.build_materials(
		str((_buildings[building_id] as Dictionary).get("type", "")))


## What has already been carried to the site, item type id -> count.
func delivered_of(building_id: String) -> Dictionary:
	if not _buildings.has(building_id):
		return {}
	var raw: Variant = (_buildings[building_id] as Dictionary).get("delivered", {})
	if not (raw is Dictionary):
		return {}
	var out: Dictionary = {}
	for key in (raw as Dictionary).keys():
		out[str(key)] = int((raw as Dictionary)[key])
	return out


## Bill minus delivered, clamped at zero. Empty when the site is fully supplied.
func missing_materials(building_id: String) -> Dictionary:
	var bill: Dictionary = build_materials(building_id)
	var have: Dictionary = delivered_of(building_id)
	var out: Dictionary = {}
	for item_id in bill.keys():
		var need: int = int(bill[item_id]) - int(have.get(item_id, 0))
		if need > 0:
			out[str(item_id)] = need
	return out


## True when every item of the bill has arrived. A blueprint with an empty bill
## is supplied from the start.
func is_supplied(building_id: String) -> bool:
	if not _buildings.has(building_id):
		return false
	return missing_materials(building_id).is_empty()


## Deliver materials to a blueprint.
##
## Refuses anything the bill does not ask for, refuses to overfill, and refuses
## a completed building. Partial delivery is legal and the normal case: a
## colonist may arrive with a smaller load than the site still needs. The
## remainder stays with the caller, so a refused or partial delivery never
## destroys items -- the accounting is "accepted, not consumed".
func deliver_material(building_id: String, item_type_id: String, count: int) -> Dictionary:
	if not _buildings.has(building_id):
		return {"ok": false, "accepted": 0, "error": "unknown building '%s'" % building_id}
	if building_state(building_id) == STATE_COMPLETE:
		return {"ok": false, "accepted": 0, "error": "building '%s' is already complete" % building_id}
	if count <= 0:
		return {"ok": false, "accepted": 0, "error": "delivery count must be positive"}
	var bill: Dictionary = build_materials(building_id)
	if not bill.has(item_type_id):
		return {"ok": false, "accepted": 0,
			"error": "building '%s' does not require '%s'" % [building_id, item_type_id]}
	var record: Dictionary = _buildings[building_id] as Dictionary
	var delivered: Dictionary = delivered_of(building_id)
	var have: int = int(delivered.get(item_type_id, 0))
	var need: int = int(bill[item_type_id]) - have
	if need <= 0:
		return {"ok": false, "accepted": 0,
			"error": "building '%s' already has enough '%s'" % [building_id, item_type_id]}
	var accepted: int = mini(count, need)
	delivered[item_type_id] = have + accepted
	record["delivered"] = delivered
	modified = true
	return {"ok": true, "accepted": accepted, "error": ""}


## Advance construction by `seconds` of SIMULATED time. The caller owns the
## clock: a paused colony passes 0 and nothing happens, which is what makes
## pause / interrupt / resume fall out of the design instead of needing extra
## flags. Returns `completed` on the tick that crosses the finish line.
func advance_construction(building_id: String, seconds: float) -> Dictionary:
	if not _buildings.has(building_id):
		return {"ok": false, "completed": false, "progress": 0.0, "error": "unknown building '%s'" % building_id}
	if building_state(building_id) == STATE_COMPLETE:
		return {"ok": true, "completed": false,
			"progress": BuildingTypesScript.build_seconds(str((_buildings[building_id] as Dictionary).get("type", ""))),
			"error": ""}
	if not is_finite(seconds) or seconds < 0.0:
		return {"ok": false, "completed": false, "progress": float((_buildings[building_id] as Dictionary).get("progress", 0.0)), "error": "seconds must be a finite non-negative number"}
	# Materials gate construction. Without this a wall could be finished out of
	# thin air the moment it was blueprinted.
	if not is_supplied(building_id):
		return {"ok": false, "completed": false,
			"progress": float((_buildings[building_id] as Dictionary).get("progress", 0.0)),
			"error": "building '%s' is still missing materials" % building_id}
	var record: Dictionary = _buildings[building_id] as Dictionary
	var type_id: String = str(record.get("type", ""))
	var required: float = BuildingTypesScript.build_seconds(type_id)
	var progress: float = float(record.get("progress", 0.0)) + seconds
	if progress + PROGRESS_EPSILON < required:
		record["progress"] = progress
		modified = true
		return {"ok": true, "completed": false, "progress": progress, "error": ""}
	record["progress"] = required
	record["state"] = STATE_COMPLETE
	record.erase("blueprint_auto_dispatch_paused")
	if BuildingTypesScript.is_power_isolator(type_id):
		record["power_disabled"] = true
	if _preferred_construction_site == building_id:
		_preferred_construction_site = ""
	modified = true
	_invalidate_room_benefits(type_id, building_id)
	building_changed.emit(building_id, Vector2i(record.x, record.y))
	return {"ok": true, "completed": true, "progress": required, "error": ""}


## Finished construction as a fraction of the required time, 0..1. A complete
## building is 1.0; an unknown id is 0.0.
func construction_fraction(building_id: String) -> float:
	if not _buildings.has(building_id):
		return 0.0
	if building_state(building_id) == STATE_COMPLETE:
		return 1.0
	var type_id: String = str((_buildings[building_id] as Dictionary).get("type", ""))
	var required: float = BuildingTypesScript.build_seconds(type_id)
	if required <= 0.0:
		return 1.0
	var progress: float = float((_buildings[building_id] as Dictionary).get("progress", 0.0))
	return clampf(progress / required, 0.0, 1.0)


## True when the FINISHED building at that tile blocks movement. A blueprint
## (and an unknown tile) never blocks: placing a wall must not wall anyone in
## before it exists.
func blocks_movement_at(tile: Vector2i) -> bool:
	return _building_blocks_tile(tile, false)


func blocks_wildlife_movement_at(tile: Vector2i) -> bool:
	return _building_blocks_tile(tile, true)


func _building_blocks_tile(tile: Vector2i, for_wildlife: bool) -> bool:
	var record: Dictionary = building_at_tile(tile)
	if record.is_empty():
		return false
	if str(record.get("state", STATE_COMPLETE)) != STATE_COMPLETE:
		return false
	var wildlife_block: bool = for_wildlife and not bool(record.get("wildlife_door_open", false))
	return BuildingTypesScript.blocks_movement(str(record.get("type", "")), wildlife_block)


## Demolition. Research progress and the deposit ledger are deliberately
## untouched: losing a bench must never roll back what was already discovered.
func remove_building(building_id: String, destroyed: bool = false) -> bool:
	if not _buildings.has(building_id):
		return false
	# A stocked storage cannot be demolished: there is no existing "items spill
	# to the ground" path, and deleting the record would destroy real items.
	# Refusing here keeps the conservation invariant instead of inventing a new
	# demolition economy in this slice.
	if not destroyed and _storage.has(building_id) and storage_total(building_id) > 0:
		return false
	_storage.erase(building_id)
	# A production record is order state, not an item, so losing it on demolition
	# destroys nothing: any input is in a colonist's cargo (a durable ledger) and
	# the remaining progress describes a building that no longer exists.
	_production.erase(building_id)
	_threats.forget_structure(building_id)
	if _preferred_construction_site == building_id:
		_preferred_construction_site = ""
	modified = true
	_set_footprint(building_id, false)
	return true


## Every placed building that can be worked at, in stable id order.
func buildings_of_type(type_id: String) -> Array:
	var result: Array = []
	for building_id in building_ids():
		if str((_buildings[building_id] as Dictionary).get("type", "")) == type_id:
			result.append(str(building_id))
	return result


## The bench whose interaction cell is `tile`, or "" when no building matches.
##
## Only FINISHED buildings answer: a blueprint owns its cells but is not usable,
## so a colonist must never walk to a foundation and start researching at it.
func building_working_at(tile: Vector2i) -> String:
	for building_id in building_ids():
		var id: String = str(building_id)
		if not is_complete(id):
			continue
		var type_id: String = str(get_building(id).get("type", ""))
		if type_id == BuildingTypesScript.TYPE_WOOD_FLOOR or BuildingTypesScript.is_roof(type_id):
			continue
		if building_interact_tile(id) == tile:
			return id
	return ""


## --- Research --------------------------------------------------------------

func is_unlocked(tech_id: String) -> bool:
	return _unlocked.has(tech_id)


func unlocked_ids() -> Array:
	var ids: Array = _unlocked.keys()
	ids.sort()
	return ids


func progress_of(tech_id: String) -> float:
	return float(_progress.get(tech_id, 0.0))


func research_fraction(tech_id: String) -> float:
	if is_unlocked(tech_id):
		return 1.0
	var required: float = ResearchTreeScript.required_seconds(tech_id)
	if required <= 0.0:
		return 0.0
	return clampf(progress_of(tech_id) / required, 0.0, 1.0)


## A tech can be worked on when it exists, is not finished and its prerequisite
## chain is already unlocked.
func can_research(tech_id: String) -> bool:
	if not ResearchTreeScript.is_known(tech_id):
		return false
	if is_unlocked(tech_id):
		return false
	return ResearchTreeScript.prereqs_met(tech_id, _unlocked)


## Only unfinished, prerequisite-ready nodes; stable order for the HUD.
func available_research(include_manual: bool = false) -> Array:
	var result: Array = []
	for tech_id: String in ResearchTreeScript.all_ids():
		if can_research(tech_id) and (include_manual or not ResearchTreeScript.is_manual_only(tech_id)):
			result.append(tech_id)
	return result


## Credit one completed work cycle. `seconds` is whatever the caller accumulated
## (the colonist's work period), so the prototype numbers stay in one place.
func add_research_seconds(tech_id: String, seconds: float) -> Dictionary:
	if not ResearchTreeScript.is_known(tech_id):
		return {"ok": false, "completed": false, "error": "unknown research '%s'" % tech_id}
	if is_unlocked(tech_id):
		return {"ok": false, "completed": false, "error": "research '%s' is already complete" % tech_id}
	if not ResearchTreeScript.prereqs_met(tech_id, _unlocked):
		return {"ok": false, "completed": false, "error": "research '%s' is missing a prerequisite" % tech_id}
	if not is_finite(seconds) or seconds <= 0.0:
		return {"ok": false, "completed": false, "error": "research seconds must be a positive finite number"}
	var required: float = ResearchTreeScript.required_seconds(tech_id)
	var updated: float = minf(progress_of(tech_id) + seconds, required)
	_progress[tech_id] = updated
	modified = true
	if updated + PROGRESS_EPSILON < required:
		return {"ok": true, "completed": false, "progress": updated, "required": required, "error": ""}
	_unlocked[tech_id] = true
	_progress[tech_id] = required
	return {"ok": true, "completed": true, "progress": required, "required": required, "error": ""}


## --- Underground discovery and extraction ----------------------------------

## --- Frontier threat state --------------------------------------------------

func monster_region_known(region: Vector2i) -> bool:
	return _threats.has_region(region)


func introduce_monster(row: Dictionary) -> bool:
	if not _threats.introduce(row):
		return false
	modified = true
	return true


func has_living_monsters() -> bool:
	return _threats.has_living()


func living_monsters() -> Array:
	return _threats.living()


func monster_record(id: String) -> Dictionary:
	return _threats.get_monster(id)


func move_monster(id: String, tile: Vector2i) -> bool:
	if not _threats.move(id, tile):
		return false
	modified = true
	return true


func damage_monster(id: String, amount: int, corrupt: Callable) -> Dictionary:
	var result: Dictionary = _threats.hit(id, amount, corrupt)
	if not result.is_empty():
		modified = true
	return result


func building_health(id: String) -> int:
	var row: Dictionary = get_building(id)
	if row.is_empty():
		return 0
	return _threats.structure_health(id, str(row.get("type", "")))


## Restore at most the building's advertised repair allowance. All gates
## precede the sole inventory removal; the deterministic HP write follows.
func repair_wall_from_cargo(id: String, resident: String, expected_cargo: String, expected_type: String) -> int:
	var wall := get_building(id)
	var wall_kind := str(wall.get("type", ""))
	if wall_kind != expected_type or not is_complete(id) or not is_alive(resident):
		return 0
	var profile := BuildingTypesScript.repair_profile(wall_kind)
	if profile.is_empty() or (bool(profile.get("needs_paused_production", false)) and production_enabled(id)):
		return 0
	var capacity := ThreatsScript.structure_max(wall_kind)
	var hp := building_health(id)
	var held := cargo_of(resident)
	if hp <= 0 or hp >= capacity or expected_cargo.is_empty() \
			or str(held.get("cargo_id", "")) != expected_cargo or str(held.get("item_type_id", "")) != str(profile.item) \
			or int(held.get("count", 0)) < 1:
		return 0
	if not bool(remove_cargo(resident, 1).get("ok", false)):
		return 0
	var repaired: int = _threats.repair_structure(id, wall_kind, int(profile.max_hp))
	modified = true
	return repaired - hp


func damage_building(id: String, amount: int) -> Dictionary:
	var row: Dictionary = get_building(id)
	if row.is_empty() or amount <= 0:
		return {}
	var hp: int = _threats.damage_structure(id, str(row.get("type", "")), amount)
	modified = true
	# Prototype destruction loses the destroyed building's contents as well.
	# Normal voluntary demolition still refuses stocked storage.
	var destroyed: bool = hp == 0 and remove_building(id, true)
	return {"hp": hp, "destroyed": destroyed}


func deposit_count() -> int:
	return _underground.count()


func underground_deposits() -> Array:
	return _underground.deposits()


func underground_target(origin: Vector2i) -> Dictionary:
	return _underground.nearest(origin)


func discovered_underground_at(tile: Vector2i) -> Dictionary:
	return _underground.discovered_cell_at(tile)


func discover_underground(scanner_id: String, bounds: Object = null, ore_filter: int = 0) -> Dictionary:
	var record: Dictionary = get_building(scanner_id)
	if str(record.get("type", "")) != "underground_scanner" or not is_complete(scanner_id):
		return {}
	var result: Dictionary = _underground.discover(UndergroundCoordsScript.SEED, scanner_id,
		building_origin(scanner_id), bounds, ore_filter)
	if not result.is_empty():
		modified = true
	return result


func extract_underground(drill_id: String, write_output: Callable) -> Dictionary:
	var record: Dictionary = get_building(drill_id)
	if str(record.get("type", "")) != "deep_driller" or not is_complete(drill_id):
		return {}
	var result: Dictionary = _underground.extract_one(building_origin(drill_id), write_output)
	if not result.is_empty():
		modified = true
	return result


## --- Colonist cargo (Issue #30) --------------------------------------------
##
## The authoritative record of what each colonist is carrying. It is deliberately
## here and not on the Colonist node: a node id must never become a save
## identity, and cargo has to survive an interrupted work cycle, a chunk unload
## and a process restart.
##
## Every mutator validates first and assigns last, so a refused call leaves the
## ledger byte-identical. Callers that pair this with a ground-stack change use
## the returned result to decide whether to roll the other side back.

func cargo_holder_ids() -> Array:
	var ids: Array = _cargo.keys()
	ids.sort()
	var out: Array = []
	for holder in ids:
		out.append(str(holder))
	return out


## Copy, so a caller cannot mutate the ledger by accident. Empty when the
## colonist carries nothing.
func cargo_of(colonist_id: String) -> Dictionary:
	if colonist_id == "" or not _cargo.has(colonist_id):
		return {}
	return (_cargo[colonist_id] as Dictionary).duplicate()


func cargo_id_of(colonist_id: String) -> String:
	if not _cargo.has(colonist_id):
		return ""
	return str((_cargo[colonist_id] as Dictionary).get("cargo_id", ""))


## How much of `item_type_id` every colonist carries, summed. Used by the
## conservation checks: ground + carried must stay equal across a transfer.
func cargo_total(item_type_id: String = "") -> int:
	var total: int = 0
	for holder in _cargo.keys():
		var record: Dictionary = _cargo[holder] as Dictionary
		if item_type_id != "" and str(record.get("item_type_id", "")) != item_type_id:
			continue
		total += int(record.get("count", 0))
	return total


func carried_count(colonist_id: String) -> int:
	if not _cargo.has(colonist_id):
		return 0
	return int((_cargo[colonist_id] as Dictionary).get("count", 0))


## Capacity gate. Kept separate from add_cargo() so a UI can preview how much a
## pickup would actually take without touching state.
func can_accept_cargo(colonist_id: String, item_type_id: String, count: int) -> Dictionary:
	if colonist_id == "":
		return {"ok": false, "accepted": 0, "capacity_left": 0, "error": "empty colonist id"}
	if not ItemTypesScript.is_valid_id(item_type_id):
		return {"ok": false, "accepted": 0, "capacity_left": 0, "error": "unknown item type '%s'" % item_type_id}
	if count < 1:
		return {"ok": false, "accepted": 0, "capacity_left": 0, "error": "illegal item count"}
	if _cargo.has(colonist_id):
		var held: Dictionary = _cargo[colonist_id] as Dictionary
		if str(held.get("item_type_id", "")) != item_type_id:
			return {"ok": false, "accepted": 0, "capacity_left": 0,
				"error": "already carrying '%s'" % str(held.get("item_type_id", ""))}
	var left: int = ItemTypesScript.CARRY_CAPACITY - carried_count(colonist_id)
	if left <= 0:
		return {"ok": false, "accepted": 0, "capacity_left": 0, "error": "carry capacity is full"}
	var accepted: int = mini(count, left)
	return {"ok": true, "accepted": accepted, "capacity_left": left - accepted, "error": ""}


## Add to the carried stack, merging into an existing same-type stack. Refuses a
## second item type: this phase keeps exactly one active stack per colonist.
func add_cargo(colonist_id: String, item_type_id: String, count: int) -> Dictionary:
	var gate: Dictionary = can_accept_cargo(colonist_id, item_type_id, count)
	if not bool(gate.get("ok", false)):
		return {"ok": false, "cargo_id": "", "count": 0, "total": carried_count(colonist_id),
			"error": str(gate.get("error", "cargo rejected"))}
	var take: int = int(gate.get("accepted", 0))
	if _cargo.has(colonist_id):
		var existing: Dictionary = _cargo[colonist_id] as Dictionary
		existing["count"] = int(existing.get("count", 0)) + take
		modified = true
		return {"ok": true, "cargo_id": str(existing.get("cargo_id", "")), "count": take,
			"total": int(existing.get("count", 0)), "error": ""}
	if next_cargo_id > MAX_NEXT_ID:
		return {"ok": false, "cargo_id": "", "count": 0, "total": 0, "error": "cargo id counter exhausted"}
	var cargo_id: String = "%s%d" % [CARGO_ID_PREFIX, next_cargo_id]
	_cargo[colonist_id] = {
		"cargo_id": cargo_id,
		"item_type_id": item_type_id,
		"count": take,
	}
	next_cargo_id += 1
	modified = true
	return {"ok": true, "cargo_id": cargo_id, "count": take, "total": take, "error": ""}


## Remove `count` from the carried stack. The stack keeps its cargo id while it
## still holds something; the id retires when the stack empties, so a later
## pickup never reuses a dead identity.
func remove_cargo(colonist_id: String, count: int) -> Dictionary:
	if not _cargo.has(colonist_id):
		return {"ok": false, "removed": 0, "remaining": 0, "error": "colonist carries nothing"}
	if count < 1:
		return {"ok": false, "removed": 0, "remaining": carried_count(colonist_id), "error": "illegal item count"}
	var held: Dictionary = _cargo[colonist_id] as Dictionary
	var have: int = int(held.get("count", 0))
	if count > have:
		return {"ok": false, "removed": 0, "remaining": have,
			"error": "cannot remove %d of %d carried" % [count, have]}
	var left: int = have - count
	if left == 0:
		_cargo.erase(colonist_id)
	else:
		held["count"] = left
	modified = true
	return {"ok": true, "removed": count, "remaining": left, "error": ""}


## One explicit handoff between two carry ledgers: validate both and commit in
## one synchronous operation. A refused destination never modifies the source.
## Consume one real carried food on a different living resident's behalf.
## Use the normal meal/nutrition ledger, not a parallel healing calculation.
func feed_one_carried_food(sender: String, receiver: String, item: String, expected_cargo_id: String) -> bool:
	if sender == receiver or sender.is_empty() or receiver.is_empty() \
			or not is_alive(sender) or not is_alive(receiver) or not has_food_value(receiver) \
			or food_value(receiver) >= FoodConfigScript.MAX_FOOD or expected_cargo_id.is_empty() \
			or cargo_id_of(sender) != expected_cargo_id or FoodConfigScript.restore_for(item) <= 0.0:
		return false
	var donor: Dictionary = _cargo.get(sender, {})
	var have := int(donor.get("count", 0))
	if have < 1 or str(donor.get("item_type_id", "")) != item or not eat_food(receiver, item):
		return false
	# Both operations are synchronous. The validated donor still holds the
	# same stack, so retiring it or reducing it cannot fail after nutrition.
	if have == 1:
		_cargo.erase(sender)
	else:
		donor["count"] = have - 1
	modified = true
	return true


func give_one_carried_food(sender: String, receiver: String, item: String, expected_cargo_id: String) -> bool:
	if sender == receiver or sender.is_empty() or receiver.is_empty() \
			or not is_alive(sender) or not is_alive(receiver) \
			or expected_cargo_id.is_empty() or cargo_id_of(sender) != expected_cargo_id \
			or FoodConfigScript.restore_for(item) <= 0.0:
		return false
	var donor: Dictionary = _cargo.get(sender, {})
	var have := int(donor.get("count", 0))
	if have < 1 or donor.get("item_type_id", "") != item:
		return false
	# add_cargo owns capacity, matching types and new stack identities. Its
	# failure is side-effect-free; once it succeeds the validated debit cannot
	# fail or yield between the two ledgers.
	if not bool(add_cargo(receiver, item, 1).get("ok", false)):
		return false
	if have == 1:
		_cargo.erase(sender)
	else:
		donor["count"] = have - 1
	modified = true
	return true


## Reject a save whose cargo names a colonist this scene does not have. Called by
## the controller after a load, because only the scene knows its stable ids.
## SDD-02 §6: a record pointing at a missing holder is corruption, not a record
## to drop silently.
func validate_cargo_holders(known_ids: Array) -> String:
	var known: Dictionary = {}
	for colonist_id in known_ids:
		known[str(colonist_id)] = true
	for holder in cargo_holder_ids():
		if not known.has(holder):
			return "cargo is held by unknown colonist '%s'" % holder
	return ""


## --- Per-building storage (MVP-05A) ---------------------------------------
##
## Storage is a count-only ledger attached to a stable building id. Counts are
## integers; capacity is measured in individual units, not stacks. There is no
## global inventory and no reservation field: a work claim is runtime-only and
## the count here is always the authoritative ownership.

func storage_ids() -> Array:
	var ids: Array = _storage.keys()
	ids.sort()
	var out: Array = []
	for building_id in ids:
		out.append(str(building_id))
	return out


func is_storage_building(building_id: String) -> bool:
	return _storage.has(building_id) and _buildings.has(building_id)


func storage_capacity(building_id: String) -> int:
	if not is_storage_building(building_id):
		return 0
	var type_id: String = str((_buildings[building_id] as Dictionary).get("type", ""))
	return BuildingTypesScript.storage_capacity(type_id)


func storage_accepted_items(building_id: String) -> Array:
	if not is_storage_building(building_id):
		return []
	var type_id: String = str((_buildings[building_id] as Dictionary).get("type", ""))
	return BuildingTypesScript.storage_accepted_items(type_id)


## Defensive copy: a caller must not be able to mutate the ledger by holding
## the returned Dictionary.
func storage_of(building_id: String) -> Dictionary:
	if not is_storage_building(building_id):
		return {}
	var items: Variant = (_storage[building_id] as Dictionary).get("items", {})
	if not (items is Dictionary):
		return {}
	var out: Dictionary = {}
	for key in (items as Dictionary).keys():
		out[str(key)] = int((items as Dictionary)[key])
	return out


func storage_total(building_id: String, item_type_id: String = "") -> int:
	var items: Dictionary = storage_of(building_id)
	var total: int = 0
	for key in items.keys():
		if item_type_id != "" and str(key) != item_type_id:
			continue
		total += int(items[key])
	return total


func storage_total_all(item_type_id: String = "") -> int:
	var total: int = 0
	for building_id in storage_ids():
		total += storage_total(str(building_id), item_type_id)
	return total


func storage_remaining(building_id: String) -> int:
	return storage_capacity(building_id) - storage_total(building_id)


## Preview gate. Refuses an incomplete/invalid building, a disallowed item and
## any non-positive count; accepts at most the remaining unit capacity.
func can_accept_storage(building_id: String, item_type_id: String, count: int) -> Dictionary:
	if not is_storage_building(building_id):
		return {"ok": false, "accepted": 0, "remaining": 0,
			"error": "unknown storage '%s'" % building_id}
	if not is_complete(building_id):
		return {"ok": false, "accepted": 0, "remaining": 0,
			"error": "storage '%s' is not complete" % building_id}
	if not storage_accepted_items(building_id).has(item_type_id):
		return {"ok": false, "accepted": 0, "remaining": storage_remaining(building_id),
			"error": "storage '%s' does not accept '%s'" % [building_id, item_type_id]}
	if count < 1:
		return {"ok": false, "accepted": 0, "remaining": storage_remaining(building_id),
			"error": "storage count must be positive"}
	var left: int = storage_remaining(building_id)
	if left <= 0:
		return {"ok": false, "accepted": 0, "remaining": 0, "error": "storage is full"}
	var take: int = mini(count, left)
	return {"ok": true, "accepted": take, "remaining": left - take, "error": ""}


## Commit an inbound transfer. Partial acceptance is reported so the caller can
## leave the unaccepted amount in cargo instead of destroying it.
func add_storage(building_id: String, item_type_id: String, count: int) -> Dictionary:
	var gate: Dictionary = can_accept_storage(building_id, item_type_id, count)
	if not bool(gate.get("ok", false)):
		return {"ok": false, "accepted": 0, "error": str(gate.get("error", "storage rejected"))}
	var take: int = int(gate.get("accepted", 0))
	var record: Dictionary = _storage[building_id] as Dictionary
	var items: Dictionary = record.get("items", {}) as Dictionary
	items[item_type_id] = int(items.get(item_type_id, 0)) + take
	record["items"] = items
	modified = true
	return {"ok": true, "accepted": take, "error": ""}


## Preview of an outbound transfer. The amount is clamped by real stock.
func can_remove_storage(building_id: String, item_type_id: String, count: int) -> Dictionary:
	if not is_storage_building(building_id):
		return {"ok": false, "available": 0, "error": "unknown storage '%s'" % building_id}
	if not is_complete(building_id):
		return {"ok": false, "available": 0, "error": "storage '%s' is not complete" % building_id}
	if not storage_accepted_items(building_id).has(item_type_id):
		return {"ok": false, "available": 0,
			"error": "storage '%s' does not hold '%s'" % [building_id, item_type_id]}
	if count < 1:
		return {"ok": false, "available": 0, "error": "storage count must be positive"}
	var available: int = storage_total(building_id, item_type_id)
	if available <= 0:
		return {"ok": false, "available": 0, "error": "storage is empty"}
	return {"ok": true, "available": mini(count, available), "error": ""}


## Commit an outbound transfer. Returns the amount actually removed; callers
## must use that number when writing the destination ledger.
func remove_storage(building_id: String, item_type_id: String, count: int) -> Dictionary:
	var gate: Dictionary = can_remove_storage(building_id, item_type_id, count)
	if not bool(gate.get("ok", false)):
		return {"ok": false, "removed": 0, "error": str(gate.get("error", "storage rejected"))}
	var take: int = int(gate.get("available", 0))
	var record: Dictionary = _storage[building_id] as Dictionary
	var items: Dictionary = record.get("items", {}) as Dictionary
	var left: int = int(items.get(item_type_id, 0)) - take
	if left > 0:
		items[item_type_id] = left
	else:
		items.erase(item_type_id)
	record["items"] = items
	modified = true
	return {"ok": true, "removed": take, "error": ""}


## --- Per-building production (MVP-05B) -------------------------------------
##
## The order switch and the committed work seconds of one workshop live here, for
## the same reason storage does: they are facts about the colony that a save must
## carry, and a second bookkeeping object would only be able to disagree with
## this one. The transient half of production -- the scheduler claim, the
## worker's current swing, an input still sitting in storage -- is deliberately
## absent (SDD-04 §8 as aligned by PR #76).

## Stable building ids that own a production record, in id order.
func production_ids() -> Array:
	var ids: Array = _production.keys()
	ids.sort()
	return ids


func is_production_building(building_id: String) -> bool:
	return _production.has(building_id) and _buildings.has(building_id)


## Active finite alternate recipe, otherwise the default for this building type.
func production_recipe_of(building_id: String) -> String:
	if not is_production_building(building_id):
		return ""
	var building: Dictionary = _buildings[building_id]
	var type_id: String = str(building.get("type", ""))
	return str((_production[building_id] as Dictionary).get("recipe",
		building.get("meal_reserve_recipe", BuildingTypesScript.production_recipe(type_id))))


func can_start_alternate_production(id: String, recipe: String) -> bool:
	if not is_production_building(id) or not is_complete(id) or production_enabled(id) \
			or meal_reserve(id) or production_remaining(id) != 0 or production_progress(id) != 0.0:
		return false
	var type_id := str((_buildings[id] as Dictionary).get("type", ""))
	return RecipeTypesScript.is_alternate_for(recipe, type_id)


## Reduce only the outstanding shared quantity, never current progress or
## the recipe. The normal successful-output commit will finish this last batch.
func can_finish_current_alternate(id: String) -> bool:
	if not is_production_building(id) or not is_complete(id) or not production_enabled(id) \
			or production_remaining(id) < 2 or production_progress(id) <= 0.0:
		return false
	var type_id := str((_buildings[id] as Dictionary).get("type", ""))
	return type_id == BuildingTypesScript.TYPE_WOOD_COOKSTOVE \
		and (_production[id] as Dictionary).has("recipe") \
		and RecipeTypesScript.is_alternate_for(production_recipe_of(id), type_id)


func finish_current_alternate(id: String, expected_recipe: String, expected_remaining: int) -> bool:
	if not can_finish_current_alternate(id) or production_recipe_of(id) != expected_recipe \
			or production_remaining(id) != expected_remaining:
		return false
	(_production[id] as Dictionary)["remaining"] = 1
	modified = true
	return true


func start_alternate_production(id: String, recipe: String, batches: int = 1) -> bool:
	if batches not in [1, 4] or not can_start_alternate_production(id, recipe):
		return false
	var record: Dictionary = _production[id]
	record["recipe"] = recipe
	record["remaining"] = batches
	record["enabled"] = true
	modified = true
	return true


func production_enabled(building_id: String) -> bool:
	if not is_production_building(building_id):
		return false
	return bool((_production[building_id] as Dictionary).get("enabled", false))


const PLANK_RESERVE_TARGET: int = 4
const PLANK_RESERVE_TARGETS: Array[int] = [4, 8]


func has_output_reserve(id: String) -> bool:
	return (_buildings.get(id, {}) as Dictionary).has("output_reserve")


func plank_reserve_target(id: String) -> int:
	var reserve: Dictionary = (_buildings.get(id, {}) as Dictionary).get("output_reserve", {})
	return int(reserve.get("target", 0))


## The default recipe and the same declared building capability govern the
## live actions and save decoder alike. An alternate bill is not a reserve.
static func _plank_reserve_recipe(type_id: String) -> String:
	if not BuildingTypesScript.can_hold_plank_reserve(type_id):
		return ""
	var recipe := BuildingTypesScript.production_recipe(type_id)
	return recipe if RecipeTypesScript.output_item(recipe) == ItemTypesScript.ID_WOOD_PLANK else ""


func _has_plank_reserve_recipe(id: String) -> bool:
	var recipe := _plank_reserve_recipe(str(get_building(id).get("type", "")))
	return not recipe.is_empty() and production_recipe_of(id) == recipe


## This changes the existing intent only: do not toggle, preempt, consume
## inventory or reset a production cycle, even when a target is lowered.
func change_plank_reserve_target(id: String, target: int) -> bool:
	if not PLANK_RESERVE_TARGETS.has(target) or not has_output_reserve(id) or not is_complete(id) \
			or not _has_plank_reserve_recipe(id):
		return false
	var reserve: Dictionary = (_buildings[id] as Dictionary)["output_reserve"]
	if reserve.get("item") != ItemTypesScript.ID_WOOD_PLANK:
		return false
	if int(reserve.get("target", 0)) != target:
		reserve["target"] = target
		modified = true
	return true


func can_start_plank_reserve(id: String) -> bool:
	if not is_unlocked(ResearchTreeScript.TECH_STOCK_PLANNING) or not is_complete(id) \
			or not _has_plank_reserve_recipe(id) \
			or production_enabled(id) or production_remaining(id) != 0 or production_progress(id) != 0.0:
		return false
	for other: String in production_ids():
		if has_output_reserve(other):
			return false
	return true


func set_plank_reserve(id: String) -> bool:
	if not can_start_plank_reserve(id) or not bool(set_production_enabled(id, true, 0).get("ok", false)):
		return false
	(_buildings[id] as Dictionary)["output_reserve"] = {"item": ItemTypesScript.ID_WOOD_PLANK, "target": PLANK_RESERVE_TARGET}
	modified = true
	return true


func clear_output_reserve(id: String) -> bool:
	if not has_output_reserve(id) or not bool(set_production_enabled(id, false).get("ok", false)):
		return false
	(_buildings[id] as Dictionary).erase("output_reserve")
	modified = true
	return true


## Optional mode for the base berry-meal stove. Pause/resume keeps it; an
## explicit batch or continuous order replaces it.
func meal_reserve(id: String) -> bool:
	return bool((_buildings.get(id, {}) as Dictionary).get("meal_reserve", false))


func can_change_meal_reserve_recipe(id: String, recipe: String) -> bool:
	if not is_complete(id) or str((_buildings[id] as Dictionary).get("type", "")) != BuildingTypesScript.TYPE_WOOD_COOKSTOVE \
			or recipe not in [RecipeTypesScript.RECIPE_BERRY_MEAL, RecipeTypesScript.RECIPE_MEAT_MEAL] \
			or production_enabled(id) or production_remaining(id) != 0 or production_progress(id) != 0.0:
		return false
	var record: Dictionary = _production.get(id, {})
	return not record.is_empty() and not record.has("recipe") and production_recipe_of(id) != recipe


func set_meal_reserve(id: String, recipe: String = RecipeTypesScript.RECIPE_BERRY_MEAL) -> bool:
	if not is_complete(id) or str((_buildings[id] as Dictionary).get("type", "")) != BuildingTypesScript.TYPE_WOOD_COOKSTOVE:
		return false
	if recipe != RecipeTypesScript.RECIPE_BERRY_MEAL or production_recipe_of(id) != RecipeTypesScript.RECIPE_BERRY_MEAL:
		if not can_change_meal_reserve_recipe(id, recipe):
			return false
	if not bool(set_production_enabled(id, true, 0).get("ok", false)):
		return false
	var building: Dictionary = _buildings[id]
	building["meal_reserve"] = true
	if recipe == RecipeTypesScript.RECIPE_MEAT_MEAL:
		building["meal_reserve_recipe"] = recipe
	modified = true
	return true


func clear_meat_meal_reserve(id: String) -> bool:
	if not meal_reserve(id) or production_recipe_of(id) != RecipeTypesScript.RECIPE_MEAT_MEAL \
			or not can_change_meal_reserve_recipe(id, RecipeTypesScript.RECIPE_BERRY_MEAL):
		return false
	var building: Dictionary = _buildings[id]
	building.erase("meal_reserve")
	building.erase("meal_reserve_recipe")
	modified = true
	return true


## Zero means continuous. Pausing does not consume the unfinished batch.
func production_remaining(building_id: String) -> int:
	return int(_production.get(building_id, {}).get("remaining", 0))


## Turn the order on or off. A blueprint cannot run an order: the site has no
## interior yet, and letting one be "enabled" would mean the record disagrees
## with what the player sees. Nothing is produced or destroyed by this call.
func set_production_enabled(building_id: String, enabled: bool, limit: int = -1) -> Dictionary:
	if limit not in [-1, 0, 1, 4] or (not enabled and limit != -1):
		return {"ok": false, "error": "invalid production limit"}
	if not is_production_building(building_id):
		return {"ok": false, "error": "building '%s' is not a production building" % building_id}
	if production_recipe_of(building_id) == "":
		return {"ok": false, "error": "building '%s' has no recipe" % building_id}
	if not is_complete(building_id):
		return {"ok": false, "error": "building '%s' is not finished yet" % building_id}
	var record: Dictionary = _production[building_id] as Dictionary
	if limit >= 0 and record.has("recipe"):
		return {"ok": false, "error": "pause or discard the existing alternate order first"}
	if limit >= 0 and has_output_reserve(building_id):
		(_buildings[building_id] as Dictionary).erase("output_reserve")
		modified = true
	if limit >= 0 and meal_reserve(building_id):
		(_buildings[building_id] as Dictionary).erase("meal_reserve")
		(_buildings[building_id] as Dictionary).erase("meal_reserve_recipe")
		modified = true
	if limit >= 0 and production_remaining(building_id) != limit:
		record["remaining"] = limit
		modified = true
	if bool(record.get("enabled", false)) == enabled:
		return {"ok": true, "error": ""}
	record["enabled"] = enabled
	modified = true
	return {"ok": true, "error": ""}


## Cancel a paused finite batch, without touching physical inventories.
func discard_paused_batch(id: String) -> bool:
	if not is_production_building(id) or not is_complete(id) or production_enabled(id) \
			or meal_reserve(id) or production_remaining(id) <= 0:
		return false
	var record: Dictionary = _production[id]
	record["remaining"] = 0
	record["progress"] = 0.0
	record.erase("recipe")
	modified = true
	return true


## Committed simulated seconds towards the current output unit.
func production_progress(building_id: String) -> float:
	if not is_production_building(building_id):
		return 0.0
	return maxf(0.0, float((_production[building_id] as Dictionary).get("progress", 0.0)))


## Simulated seconds one output unit needs. 0.0 when the recipe is unknown.
func production_seconds(building_id: String) -> float:
	return RecipeTypesScript.seconds_of(production_recipe_of(building_id))


## Committed progress as a fraction of one output unit, 0..1.
func production_fraction(building_id: String) -> float:
	var required: float = production_seconds(building_id)
	if required <= 0.0:
		return 0.0
	return clampf(production_progress(building_id) / required, 0.0, 1.0)


## Credit `seconds` of real workshop work. The caller owns the clock: a paused
## colony passes 0 (or simply never calls) and nothing advances.
##
## `completed` means "one output unit is ready to be committed". This function
## only moves the clock -- the controller removes the carried input and spawns
## the output, so a failed commit can retry without the ledger ever claiming a
## product that does not exist. Progress is clamped at the finish line rather
## than wrapping, which is what makes that retry idempotent.
func advance_production(building_id: String, seconds: float) -> Dictionary:
	if not is_production_building(building_id):
		return {"ok": false, "completed": false, "progress": 0.0,
			"error": "building '%s' is not a production building" % building_id}
	var progress_now: float = production_progress(building_id)
	if not is_complete(building_id):
		return {"ok": false, "completed": false, "progress": progress_now,
			"error": "building '%s' is not finished yet" % building_id}
	if not production_enabled(building_id):
		return {"ok": false, "completed": false, "progress": progress_now,
			"error": "the order at '%s' is paused" % building_id}
	var required: float = production_seconds(building_id)
	if required <= 0.0:
		return {"ok": false, "completed": false, "progress": progress_now,
			"error": "building '%s' has no usable recipe" % building_id}
	if not is_finite(seconds) or seconds < 0.0:
		return {"ok": false, "completed": false, "progress": progress_now,
			"error": "seconds must be a finite non-negative number"}
	var record: Dictionary = _production[building_id] as Dictionary
	var progress: float = progress_now + seconds
	if progress + PROGRESS_EPSILON < required:
		record["progress"] = progress
		modified = true
		return {"ok": true, "completed": false, "progress": progress, "error": ""}
	if progress_now < required:
		record["progress"] = required
		modified = true
	return {"ok": true, "completed": true, "progress": required, "error": ""}


## Start the next output unit. Called only after the output really exists, so a
## failed commit can leave the clock at the finish line and retry. Returns false
## when the workshop is not actually at the finish line (nothing is reset).
func complete_production(building_id: String) -> bool:
	if not is_production_building(building_id):
		return false
	var required: float = production_seconds(building_id)
	if required <= 0.0 or production_progress(building_id) + PROGRESS_EPSILON < required:
		return false
	var record: Dictionary = _production[building_id] as Dictionary
	record["progress"] = 0.0
	var left := production_remaining(building_id)
	if left > 0:
		record["remaining"] = left - 1
		if left == 1:
			record["enabled"] = false
			record.erase("recipe")
	modified = true
	return true


## Stable [building_id, [enabled, progress, remaining?, alternate recipe?]] rows, sorted by building id
## so two saves of the same colony stay byte-identical.
func production_report_as_array() -> Array:
	var rows: Array = []
	for building_id in production_ids():
		var record: Dictionary = _production[building_id] as Dictionary
		var values := [bool(record.get("enabled", false)), float(record.get("progress", 0.0))]
		var left := production_remaining(building_id)
		if left > 0:
			values.append(left)
			if record.has("recipe"):
				values.append(record.recipe)
		rows.append([str(building_id), values])
	return rows


## --- Serialization ---------------------------------------------------------

## Deterministic payload: buildings by numeric id, research ids sorted. Two
## colonies in the same logical state must produce byte-identical JSON.
## --- Colonist food (MVP-04A) -----------------------------------------------
##
## One float per stable colonist id. Everything that changes it goes through
## set_food_value()/advance_food(), so a save, a load and an eat commit cannot
## disagree about who holds how much food.

static func _valid_holder_id(holder: Variant) -> bool:
	if not (holder is String):
		return false
	var s: String = str(holder)
	return s.length() > 0 and s.length() <= 64 and not s.contains("\n") and not s.contains(",")


## Kept as the explicit food spelling because the food decoder reads it in a
## dozen places; it is the same "stable colonist id" rule every ledger uses.
static func _valid_food_holder(holder: Variant) -> bool:
	return _valid_holder_id(holder)


## Missing means "new colonist", i.e. the documented default. Never writes: a
## read-only HUD probe must not turn an absent value into a persisted record.
func food_value(colonist_id: String) -> float:
	if not _food.has(colonist_id):
		return FoodConfigScript.INITIAL_FOOD
	return clampf(float(_food[colonist_id]), FoodConfigScript.MIN_FOOD, FoodConfigScript.MAX_FOOD)


func has_food_value(colonist_id: String) -> bool:
	return _food.has(colonist_id)


func set_food_value(colonist_id: String, value: float) -> bool:
	if not _valid_food_holder(colonist_id):
		last_error = "food holder id is invalid"
		return false
	# Only a recorded colonist may hold food. A setter that silently invented a
	# holder would write a save the scene's own loader must then reject, so the
	# ledgers are kept in step here instead of failing at load time.
	if not _food.has(colonist_id):
		last_error = "unknown food holder '%s'" % colonist_id
		return false
	if not is_finite(value) or value < FoodConfigScript.MIN_FOOD \
			or value > FoodConfigScript.MAX_FOOD:
		last_error = "food value must be a finite number in 0..100"
		return false
	if _food.has(colonist_id) and is_equal_approx(float(_food[colonist_id]), value):
		return true
	_food[colonist_id] = value
	modified = true
	return true


## Legacy migration helper: give every colonist in the current scene a persisted
## value. Existing values are never overwritten, so loading an old slot can't
## reset food the player already earned. Returns how many records were added.
func ensure_food_values(ids: Array) -> int:
	var added: int = 0
	for id_v in ids:
		var id: String = str(id_v)
		if _valid_food_holder(id) and not _food.has(id):
			_food[id] = FoodConfigScript.INITIAL_FOOD
			added += 1
	if added > 0:
		modified = true
	return added


## The only time-driven mutation. Uses a delta the caller already sourced from
## SimulationClock; a paused/invalid frame passes 0 and is a true no-op.
func advance_food(delta: float, living_ids: Variant = null) -> int:
	if not is_finite(delta) or delta <= 0.0:
		return 0
	var living: Dictionary = {}
	if living_ids is Array:
		for id_v in living_ids:
			living[str(id_v)] = true
	var changed: int = 0
	var drain: float = FoodConfigScript.DRAIN_PER_SIMULATED_SECOND * delta
	for id in _food.keys():
		if living_ids is Array and not living.has(str(id)):
			continue
		var before: float = float(_food[id])
		var after: float = clampf(before - drain, FoodConfigScript.MIN_FOOD, FoodConfigScript.MAX_FOOD)
		# Exact comparison, deliberately (issue #49). One 60 fps frame moves food
		# by drain / 60 == ~5.8e-5, while is_equal_approx() calls anything within
		# ~1e-3 of a value near 100 "equal". Every frame was therefore discarded,
		# so the value never moved in normal play and only jumped when a caller
		# advanced by a huge delta. advance_energy() already does it this way.
		# A clamped value (0 or 100) still compares equal, so the clamp itself
		# never marks the save dirty.
		if after == before:
			continue
		_food[id] = after
		changed += 1
	if changed > 0:
		modified = true
	return changed


func should_seek_food(colonist_id: String) -> bool:
	return food_value(colonist_id) <= FoodConfigScript.SEEK_THRESHOLD


## One atomic eat: the caller has already removed one real ground berry and this
## is the other half of the same logical transaction.
func eat_one_berry(colonist_id: String) -> bool:
	return eat_food(colonist_id, FoodConfigScript.FOOD_ITEM_ID)


func eat_food(colonist_id: String, item: String) -> bool:
	var amount: float = FoodConfigScript.restore_for(item)
	if not _food.has(colonist_id) or amount <= 0.0:
		return false
	return set_food_value(colonist_id, minf(food_value(colonist_id) + amount, FoodConfigScript.MAX_FOOD))


func food_holder_ids() -> Array:
	var ids: Array = _food.keys()
	ids.sort()
	return ids


func food_report() -> Dictionary:
	var out: Dictionary = {}
	for id in food_holder_ids():
		out[str(id)] = food_value(str(id))
	return out


## Refuse a save that names a colonist this scene does not have, with the same
## strictness already applied to cargo holders.
func validate_food_holders(known_ids: Array) -> String:
	for holder in food_holder_ids():
		if not known_ids.has(str(holder)):
			return "food is recorded for unknown colonist '%s'" % str(holder)
	return ""


## --- Colonist energy (MVP-04B) --------------------------------------------
##
## One float per stable colonist id, in parallel with the food ledger. Rest is a
## personal activity, not a world target, so nothing here knows about beds,
## reservations or the scheduler: it only owns the number every other system
## reads.

## Missing means "new colonist", i.e. the documented default. Never writes: a
## read-only HUD probe must not turn an absent value into a persisted record.
func energy_value(colonist_id: String) -> float:
	if not _energy.has(colonist_id):
		return RestConfigScript.INITIAL_ENERGY
	return clampf(float(_energy[colonist_id]), RestConfigScript.MIN_ENERGY,
		RestConfigScript.MAX_ENERGY)


func has_energy_value(colonist_id: String) -> bool:
	return _energy.has(colonist_id)


func set_energy_value(colonist_id: String, value: float) -> bool:
	if not _valid_holder_id(colonist_id):
		last_error = "energy holder id is invalid"
		return false
	# Same rule as food: only a recorded colonist may hold an energy value, so a
	# setter can never invent a holder the scene's own loader would reject.
	if not _energy.has(colonist_id):
		last_error = "unknown energy holder '%s'" % colonist_id
		return false
	if not is_finite(value) or value < RestConfigScript.MIN_ENERGY \
			or value > RestConfigScript.MAX_ENERGY:
		last_error = "energy value must be a finite number in 0..100"
		return false
	# Exact comparison for the same reason advance_energy() uses it: an
	# "approximately equal" test would treat a real 3e-5 move as no change.
	if float(_energy[colonist_id]) == value:
		return true
	_energy[colonist_id] = value
	modified = true
	return true


## Migration helper: give every colonist in the current scene a persisted value.
## Existing values are never overwritten, so a pre-energy save starts everybody
## at 100 without resetting what a current save already recorded.
func ensure_energy_values(ids: Array) -> int:
	var added: int = 0
	for id_v in ids:
		var id: String = str(id_v)
		if _valid_holder_id(id) and not _energy.has(id):
			_energy[id] = RestConfigScript.INITIAL_ENERGY
			added += 1
	if added > 0:
		modified = true
	return added


## The only time-driven mutation. Every holder drains at the awake rate except
## the ids the caller reports as resting, which recover at the rest rate. A
## paused or invalid frame passes 0 and is a true no-op, and both rates are
## applied to the same simulation delta, so one frame can never advance energy
## by more than one step.
func advance_energy(delta: float, resting_ids: Array = [], living_ids: Variant = null, bed_resting_ids: Array = [],
		sheltered_bed_resting_ids: Array = [], floored_sheltered_bed_resting_ids: Array = []) -> int:
	if not is_finite(delta) or delta <= 0.0:
		return 0
	var resting: Dictionary = {}
	var living: Dictionary = {}
	for id_v in resting_ids:
		resting[str(id_v)] = true
	if living_ids is Array:
		for id_v in living_ids:
			living[str(id_v)] = true
	var changed: int = 0
	var drain: float = RestConfigScript.DRAIN_PER_SIMULATED_SECOND * delta
	var restore: float = RestConfigScript.RESTORE_PER_SIMULATED_SECOND * delta
	for id in _energy.keys():
		if living_ids is Array and not living.has(str(id)):
			continue
		var before: float = float(_energy[id])
		var step: float = restore if resting.has(str(id)) else -drain
		if resting.has(str(id)) and bed_resting_ids.has(str(id)):
			step *= RestConfigScript.BED_RESTORE_MULTIPLIER
			if sheltered_bed_resting_ids.has(str(id)):
				step *= RestConfigScript.SHELTERED_BED_RESTORE_MULTIPLIER
				if floored_sheltered_bed_resting_ids.has(str(id)):
					step *= RestConfigScript.FLOORED_SHELTERED_BED_RESTORE_MULTIPLIER
		var after: float = clampf(before + step, RestConfigScript.MIN_ENERGY,
			RestConfigScript.MAX_ENERGY)
		# Exact comparison, deliberately: a 60 fps frame moves energy by ~3e-5,
		# which is_equal_approx() would treat as "no change" and silently drop,
		# leaving the value frozen at whatever a test last assigned.
		if after == before:
			continue
		_energy[id] = after
		changed += 1
	if changed > 0:
		modified = true
	return changed


## At or below the start threshold a colonist should interrupt ordinary work.
func should_rest(colonist_id: String) -> bool:
	return energy_value(colonist_id) <= RestConfigScript.REST_START_THRESHOLD


## A rest that already started is kept until the (higher) end threshold, which
## is what prevents the value hovering around one number from toggling activity.
func should_end_rest(colonist_id: String) -> bool:
	return energy_value(colonist_id) >= RestConfigScript.REST_END_THRESHOLD


func energy_holder_ids() -> Array:
	var ids: Array = _energy.keys()
	ids.sort()
	return ids


func energy_report() -> Dictionary:
	var out: Dictionary = {}
	for id in energy_holder_ids():
		out[str(id)] = energy_value(str(id))
	return out


## Refuse a save that names a colonist this scene does not have, with the same
## strictness already applied to cargo and food holders.
func validate_energy_holders(known_ids: Array) -> String:
	for holder in energy_holder_ids():
		if not known_ids.has(str(holder)):
			return "energy is recorded for unknown colonist '%s'" % str(holder)
	return ""


## --- Colonist health (MVP survival) ---------------------------------------

func health_value(colonist_id: String) -> float:
	if not _health.has(colonist_id):
		return HealthConfigScript.INITIAL_HEALTH
	return clampf(float(_health[colonist_id]), HealthConfigScript.MIN_HEALTH,
		HealthConfigScript.MAX_HEALTH)


func ensure_health_values(ids: Array) -> int:
	var added: int = 0
	for id_v in ids:
		var id: String = str(id_v)
		if _valid_holder_id(id) and not _health.has(id):
			_health[id] = HealthConfigScript.INITIAL_HEALTH
			added += 1
	if added > 0:
		modified = true
	return added


func apply_damage(colonist_id: String, amount: float) -> float:
	if not _valid_holder_id(colonist_id) or not _health.has(colonist_id):
		last_error = "unknown health holder '%s'" % colonist_id
		return 0.0
	if not is_finite(amount) or amount <= 0.0:
		last_error = "damage must be a finite positive number"
		return 0.0
	var before: float = health_value(colonist_id)
	if before <= HealthConfigScript.MIN_HEALTH:
		return 0.0
	var after: float = maxf(HealthConfigScript.MIN_HEALTH, before - amount)
	_health[colonist_id] = after
	modified = true
	return before - after


## Rest can heal a living colonist, never revive a dead one.
func recover_health(colonist_id: String, amount: float) -> float:
	if not _health.has(colonist_id) or not is_alive(colonist_id):
		return 0.0
	if not is_finite(amount) or amount <= 0.0:
		return 0.0
	var before: float = health_value(colonist_id)
	var after: float = minf(HealthConfigScript.MAX_HEALTH, before + amount)
	if after > before:
		_health[colonist_id] = after
		modified = true
	return after - before


## Food is drained by the caller immediately afterwards. Credit only the
## fraction of the step actually spent at zero food or above the rest threshold.
func advance_survival_health(colonist_id: String, delta: float, resting: bool) -> float:
	if not is_finite(delta) or delta <= 0.0 or not _health.has(colonist_id) or not is_alive(colonist_id):
		return 0.0
	var food: float = food_value(colonist_id)
	var drain: float = FoodConfigScript.DRAIN_PER_SIMULATED_SECOND
	var starved: float = maxf(0.0, delta - food / drain)
	if starved > 0.0:
		return -apply_damage(colonist_id, starved * HealthConfigScript.STARVATION_DAMAGE_PER_HOUR / 3600.0)
	if resting and food > HealthConfigScript.RECOVERY_MIN_FOOD:
		var fed_seconds: float = minf(delta, (food - HealthConfigScript.RECOVERY_MIN_FOOD) / drain)
		return recover_health(colonist_id, fed_seconds * HealthConfigScript.REST_RECOVERY_PER_HOUR / 3600.0)
	return 0.0


func is_alive(colonist_id: String) -> bool:
	return health_value(colonist_id) > HealthConfigScript.MIN_HEALTH


## Non-lethal incapacitation is derived from the existing saved HP ledger.
func is_downed(colonist_id: String) -> bool:
	var value := health_value(colonist_id)
	return value > HealthConfigScript.MIN_HEALTH and value <= HealthConfigScript.DOWNED_HEALTH


func needs_food_aid(resident: String) -> bool:
	return _food.has(resident) and is_downed(resident) \
		and food_value(resident) <= HealthConfigScript.RECOVERY_MIN_FOOD


func health_holder_ids() -> Array:
	var ids: Array = _health.keys()
	ids.sort()
	return ids


func health_report() -> Dictionary:
	var out: Dictionary = {}
	for id in health_holder_ids():
		out[str(id)] = health_value(str(id))
	return out


func health_report_as_array() -> Array:
	var rows: Array = []
	for id in health_holder_ids():
		rows.append([str(id), health_value(str(id))])
	return rows


func validate_health_holders(known_ids: Array) -> String:
	var known: Dictionary = {}
	for id_v in known_ids:
		known[str(id_v)] = true
	for holder in health_holder_ids():
		if not known.has(str(holder)):
			return "health is recorded for unknown colonist '%s'" % str(holder)
	# A current-schema save promises an explicit row for every colonist. Do not
	# let ensure_health_values() silently resurrect an omitted dead colonist.
	if _health_requires_complete_roster:
		for id_v in known_ids:
			var id: String = str(id_v)
			if not _health.has(id):
				return "health is missing colonist '%s'" % id
		_health_requires_complete_roster = false
	return ""


## Migration/initialization of actual existing founders only. No new actor
## is produced here, and dead identities remain historical members.
func ensure_founder_identity(id: String, name: String) -> bool:
	if _population.contains(id):
		return true
	if not _population.add_member(id, name, "founder", 0.0):
		return false
	modified = true
	return true


func population_ids() -> Array:
	return _population.ids()


func population_member(id: String) -> Dictionary:
	return _population.member(id)


func serialize() -> Dictionary:
	var building_list: Array = []
	for building_id in building_ids():
		var record: Dictionary = _buildings[building_id] as Dictionary
		var type_id: String = str(record.get("type", ""))
		# A blueprint's bill is fully described by its type, so only the
		# delivered amounts and the clock are per-instance. Sorted keys keep the
		# payload byte-identical for identical colonies.
		var delivered: Dictionary = {}
		var raw_delivered: Dictionary = delivered_of(str(building_id))
		var item_ids: Array = raw_delivered.keys()
		item_ids.sort()
		for item_id in item_ids:
			delivered[str(item_id)] = int(raw_delivered[item_id])
		var saved_record := {
			"id": str(record.get("id", building_id)),
			"type": type_id,
			"x": int(record.get("x", 0)),
			"y": int(record.get("y", 0)),
			"state": str(record.get("state", STATE_COMPLETE)),
			"delivered": delivered,
			"progress": float(record.get("progress", 0.0)),
		}
		if bool(record.get("blueprint_auto_dispatch_paused", false)):
			saved_record["blueprint_auto_dispatch_paused"] = true
		if bool(record.get("power_disabled", false)):
			saved_record["power_disabled"] = true
		if bool(record.get("power_priority", false)):
			saved_record["power_priority"] = true
		if bool(record.get("wildlife_door_open", false)):
			saved_record["wildlife_door_open"] = true
		if bool(record.get("pantry_meals_only", false)):
			saved_record["pantry_meals_only"] = true
		if bool(record.get("pantry_intake_paused", false)):
			saved_record["pantry_intake_paused"] = true
		if record.has("wood_intake_mode"):
			saved_record["wood_intake_mode"] = record["wood_intake_mode"]
		if record.has("output_reserve"):
			saved_record["output_reserve"] = (record["output_reserve"] as Dictionary).duplicate()
		if bool(record.get("meal_reserve", false)):
			saved_record["meal_reserve"] = true
			if record.has("meal_reserve_recipe"):
				saved_record["meal_reserve_recipe"] = record["meal_reserve_recipe"]
		var bed_owner := bed_preference_owner(str(building_id))
		if not bed_owner.is_empty():
			saved_record["preferred_bed_owner"] = bed_owner
		building_list.append(saved_record)
	var progress: Dictionary = {}
	var tech_ids: Array = ResearchTreeScript.all_ids()
	for tech_id: String in tech_ids:
		var seconds := progress_of(tech_id)
		if not ResearchTreeScript.is_manual_only(tech_id) or seconds > 0.0:
			progress[tech_id] = seconds
	var held: Array = []
	for holder in cargo_holder_ids():
		var record: Dictionary = _cargo[holder] as Dictionary
		held.append({
			"cargo_id": str(record.get("cargo_id", "")),
			"holder_id": holder,
			"item_type_id": str(record.get("item_type_id", "")),
			"count": int(record.get("count", 0)),
		})
	var payload := {
		"schema_version": SCHEMA_VERSION,
		"population": _population.serialize(),
		"next_building_id": next_building_id,
		"buildings": building_list,
		"research": {
			"unlocked": unlocked_ids(),
			"progress": progress,
		},
		"underground_deposits": _underground.deposits(),
		"scanner_states": _underground.serialize()["next"],
		"frontier_threats": _threats.serialize(),
		# Schema 2 (Issue #30). Written even when empty, so "nobody carries
		# anything" is an explicit statement rather than a missing field.
		"cargo": {
			"next_cargo_id": next_cargo_id,
			"held": held,
		},
		# Schema 4 (MVP-04A). Written even when empty: "nobody has a recorded
		# value" is an explicit state, not a missing field to guess at.
		"food": {
			"values": food_report_as_array(),
		},
		"energy": {
			"values": energy_report_as_array(),
		},
		"health": {
			"values": health_report_as_array(),
		},
		# Schema 6 (MVP-05A). Explicit rows in stable building-id order; an empty
		# ledger is still written, so "no storage" and "lost storage" differ.
		"storage": {
			"entries": storage_report_as_array(),
		},
		# Schema 7 (MVP-05B). Same explicit-row rule: one [id, [enabled, seconds]]
		# row per production building, even at 0.000, so a truncated save cannot
		# masquerade as "the player never built a workshop".
		"production": {
			"entries": production_report_as_array(),
		},
	}
	if not _preferred_construction_site.is_empty():
		payload["preferred_construction_site"] = _preferred_construction_site
	return payload


## Stable [[holder, value], ...] form: JSON objects do not guarantee key order,
## and a byte-identical save for identical state is useful in regression tests.
func food_report_as_array() -> Array:
	var rows: Array = []
	for id in food_holder_ids():
		rows.append([str(id), food_value(str(id))])
	return rows


func energy_report_as_array() -> Array:
	var rows: Array = []
	for id in energy_holder_ids():
		rows.append([str(id), energy_value(str(id))])
	return rows


## [[building id, [[item id, count], ...]], ...] in stable id order. The nested
## item rows are sorted so identical colonies serialize identically.
func storage_report_as_array() -> Array:
	var rows: Array = []
	for building_id in storage_ids():
		var items: Dictionary = storage_of(str(building_id))
		var keys: Array = items.keys()
		keys.sort()
		var item_rows: Array = []
		for item_id in keys:
			item_rows.append([str(item_id), int(items[item_id])])
		rows.append([str(building_id), item_rows])
	return rows


## Strict decode. Returns false and changes nothing when any invariant fails.
## The first violated rule is kept in last_error so a rejected save reports why
## it was rejected instead of a generic "invalid colony state".
func deserialize(data: Variant) -> bool:
	last_error = ""
	if not (data is Dictionary):
		return _reject("colony state is not an object")

	var payload: Dictionary = data as Dictionary
	if not payload.has("schema_version"):
		return _reject("missing schema_version")
	if not _is_integral_number(payload.get("schema_version")):
		return _reject("schema_version is not an integer")
	var payload_version: int = int(payload.get("schema_version"))
	if payload_version < LEGACY_SCHEMA_VERSION or payload_version > SCHEMA_VERSION:
		return _reject("unsupported schema_version %d (this build reads %d..%d)" % [
			payload_version, LEGACY_SCHEMA_VERSION, SCHEMA_VERSION])
	# Only v1/v2 describe a colony whose buildings were all finished and whose
	# per-record lifecycle fields do not exist yet. Child-schema bumps after v3
	# (food, energy, storage) must leave this rule alone.
	var legacy_lifecycle: bool = payload_version < LIFECYCLE_SCHEMA_VERSION

	if not _is_nonneg_integral(payload.get("next_building_id")):
		return _reject("next_building_id is not a non-negative integer")
	var next_id: int = int(payload.get("next_building_id"))
	if next_id < 1 or next_id > MAX_NEXT_ID:
		return _reject("next_building_id %d is out of range" % next_id)

	if not (payload.get("buildings") is Array):
		return _reject("buildings is not an array")
	var raw_buildings: Array = payload.get("buildings") as Array
	if raw_buildings.size() > MAX_BUILDINGS:
		return _reject("building count %d exceeds the limit" % raw_buildings.size())

	var decoded: Dictionary = {}
	var decoded_occupancy: Dictionary = {}
	var decoded_floors: Dictionary = {}
	var decoded_roofs: Dictionary = {}
	var reserve_owner := ""
	var max_seen_id: int = 0
	var out_of_order := false
	for i in raw_buildings.size():
		var item: Variant = raw_buildings[i]
		if not (item is Dictionary):
			return _reject("buildings[%d] is not an object" % i)
		var record: Dictionary = item as Dictionary
		var raw_id: Variant = record.get("id")
		if not (raw_id is String):
			return _reject("buildings[%d] has a non-string id" % i)
		var building_id: String = str(raw_id)
		var number: int = _id_number(building_id)
		if number < 1:
			return _reject("buildings[%d] has a malformed id '%s'" % [i, building_id])
		if decoded.has(building_id):
			return _reject("duplicate building id '%s'" % building_id)
		var type_id: String = str(record.get("type", ""))
		if not BuildingTypesScript.is_placeable(type_id):
			return _reject("building '%s' has unknown type '%s'" % [building_id, type_id])
		if not _is_coord_variant(record.get("x")) or not _is_coord_variant(record.get("y")):
			return _reject("building '%s' has a non-integer or out-of-range position" % building_id)
		var origin := Vector2i(int(record.get("x")), int(record.get("y")))
		var required_tech: String = BuildingTypesScript.required_tech(type_id)
		if required_tech != "" and not _unlocked_from_payload(payload, required_tech):
			return _reject("building '%s' requires research '%s' that is not unlocked" % [building_id, required_tech])
		for cell in BuildingTypesScript.footprint_cells(type_id, origin):
			var tile: Vector2i = cell
			if not _is_coord(tile.x) or not _is_coord(tile.y):
				return _reject("building '%s' footprint leaves the int32 range" % building_id)
			var key: Vector2i = tile
			var layer: Dictionary = decoded_occupancy
			if type_id == BuildingTypesScript.TYPE_WOOD_FLOOR:
				layer = decoded_floors
			elif BuildingTypesScript.is_roof(type_id):
				layer = decoded_roofs
			if layer.has(key):
				return _reject("building '%s' footprint overlaps '%s' at (%d,%d)" % [building_id, str(layer[key]), tile.x, tile.y])
			layer[key] = building_id
		# --- lifecycle: blueprint vs finished --------------------------------
		var record_state: String = STATE_COMPLETE
		var record_delivered: Dictionary = {}
		var record_progress: float = 0.0
		if legacy_lifecycle:
			# v1 carried no lifecycle: every record it wrote was a finished
			# building. Reconstruct the bill and the clock from the type table so
			# a migrated colony is indistinguishable from one built today.
			if record.has("state") or record.has("delivered") or record.has("progress"):
				return _reject("buildings[%d] is a legacy record carrying lifecycle fields from a newer generation" % i)
			var legacy_bill: Dictionary = BuildingTypesScript.build_materials(type_id)
			var legacy_items: Array = legacy_bill.keys()
			legacy_items.sort()
			for legacy_item in legacy_items:
				record_delivered[str(legacy_item)] = int(legacy_bill[legacy_item])
			record_progress = BuildingTypesScript.build_seconds(type_id)
		else:
			var raw_state: Variant = record.get("state", null)
			if not (raw_state is String):
				return _reject("buildings[%d] has no state" % i)
			record_state = str(raw_state)
			if record_state != STATE_BLUEPRINT and record_state != STATE_COMPLETE:
				return _reject("building '%s' has unknown state '%s'" % [building_id, record_state])
			if not (record.get("delivered") is Dictionary):
				return _reject("building '%s' has no delivered map" % building_id)
			var raw_delivered: Dictionary = record.get("delivered") as Dictionary
			var record_bill: Dictionary = BuildingTypesScript.build_materials(type_id)
			for delivered_key in raw_delivered.keys():
				if not (delivered_key is String):
					return _reject("building '%s' has a non-string delivered key" % building_id)
				var delivered_id: String = str(delivered_key)
				if not record_bill.has(delivered_id):
					return _reject("building '%s' delivered '%s' that its bill does not require" % [building_id, delivered_id])
				if not _is_nonneg_integral(raw_delivered.get(delivered_key)):
					return _reject("building '%s' delivered a non-integer amount of '%s'" % [building_id, delivered_id])
				var delivered_amount: int = int(raw_delivered.get(delivered_key))
				if delivered_amount > int(record_bill[delivered_id]):
					return _reject("building '%s' delivered more '%s' than its bill requires" % [building_id, delivered_id])
				record_delivered[delivered_id] = delivered_amount
			# Every bill item needs an explicit amount. A missing key would be
			# indistinguishable from "0 delivered" and could hide a corrupt save.
			var bill_item_ids: Array = record_bill.keys()
			bill_item_ids.sort()
			for bill_item in bill_item_ids:
				if not record_delivered.has(str(bill_item)):
					return _reject("building '%s' is missing the delivered amount for '%s'" % [building_id, str(bill_item)])
			var raw_progress: Variant = record.get("progress", null)
			if not (typeof(raw_progress) == TYPE_INT or typeof(raw_progress) == TYPE_FLOAT):
				return _reject("building '%s' has a non-numeric progress" % building_id)
			record_progress = float(raw_progress)
			if not is_finite(record_progress) or record_progress < 0.0 or record_progress > MAX_PROGRESS_SECONDS:
				return _reject("building '%s' has an invalid progress" % building_id)
			var required_seconds: float = BuildingTypesScript.build_seconds(type_id)
			if record_progress > required_seconds + PROGRESS_EPSILON:
				return _reject("building '%s' has more progress than its type needs" % building_id)
			# A complete record must be fully supplied and at the finish line; a
			# blueprint must not be. Any other combination is an impossible state
			# that no API in this file can produce.
			var fully_supplied: bool = true
			for bill_item in bill_item_ids:
				if int(record_delivered.get(str(bill_item), 0)) < int(record_bill[bill_item]):
					fully_supplied = false
			if record_state == STATE_COMPLETE:
				if not fully_supplied:
					return _reject("building '%s' is complete without its full bill" % building_id)
				if record_progress + PROGRESS_EPSILON < required_seconds:
					return _reject("building '%s' is complete without finishing its build time" % building_id)
			elif fully_supplied and required_seconds > 0.0 \
					and record_progress + PROGRESS_EPSILON >= required_seconds:
				return _reject("building '%s' has finished construction but is still a blueprint" % building_id)
		decoded[building_id] = {
			"id": building_id,
			"type": type_id,
			"x": origin.x,
			"y": origin.y,
			"state": record_state,
			"delivered": record_delivered,
			"progress": record_progress,
		}
		if record.has("blueprint_auto_dispatch_paused"):
			if typeof(record["blueprint_auto_dispatch_paused"]) != TYPE_BOOL or record_state != STATE_BLUEPRINT:
				return _reject("building '%s' has an invalid blueprint dispatch pause" % building_id)
			if bool(record["blueprint_auto_dispatch_paused"]):
				decoded[building_id]["blueprint_auto_dispatch_paused"] = true
		if record.has("power_disabled"):
			if typeof(record["power_disabled"]) != TYPE_BOOL or record_state != STATE_COMPLETE \
					or not BuildingTypesScript.can_toggle_power_setting(type_id):
				return _reject("building '%s' has an invalid power switch state" % building_id)
			if record["power_disabled"]:
				decoded[building_id]["power_disabled"] = true
		if record.has("power_priority"):
			if typeof(record["power_priority"]) != TYPE_BOOL or record_state != STATE_COMPLETE \
					or BuildingTypesScript.power_demand(type_id) <= 0:
				return _reject("building '%s' has invalid power priority" % building_id)
			if record["power_priority"]:
				decoded[building_id]["power_priority"] = true
		if record.has("wildlife_door_open"):
			if typeof(record["wildlife_door_open"]) != TYPE_BOOL or record_state != STATE_COMPLETE \
					or not BuildingTypesScript.is_door(type_id):
				return _reject("building '%s' has invalid wildlife passage" % building_id)
			if record["wildlife_door_open"]:
				decoded[building_id]["wildlife_door_open"] = true
		if record.has("pantry_meals_only"):
			if typeof(record["pantry_meals_only"]) != TYPE_BOOL or record_state != STATE_COMPLETE \
					or type_id != BuildingTypesScript.TYPE_WOOD_FOOD_BIN:
				return _reject("building '%s' has an invalid pantry intake mode" % building_id)
			if record["pantry_meals_only"]:
				decoded[building_id]["pantry_meals_only"] = true
		if record.has("pantry_intake_paused"):
			if typeof(record["pantry_intake_paused"]) != TYPE_BOOL or record_state != STATE_COMPLETE \
					or type_id != BuildingTypesScript.TYPE_WOOD_FOOD_BIN:
				return _reject("building '%s' has an invalid pantry intake pause" % building_id)
			if record["pantry_intake_paused"]:
				decoded[building_id]["pantry_intake_paused"] = true
		if record.has("wood_intake_mode"):
			var intake: Variant = record["wood_intake_mode"]
			if typeof(intake) != TYPE_STRING or intake not in ["both", "logs", "planks"] or record_state != STATE_COMPLETE \
					or type_id not in [BuildingTypesScript.TYPE_WOOD_STORAGE, BuildingTypesScript.TYPE_WOOD_STOREHOUSE]:
				return _reject("building '%s' has an invalid wood intake mode" % building_id)
			if intake != "both":
				decoded[building_id]["wood_intake_mode"] = intake
		var raw_bed_owner: Variant = record.get("preferred_bed_owner")
		if raw_bed_owner is String and not str(raw_bed_owner).is_empty() and record_state == STATE_COMPLETE \
				and type_id == BuildingTypesScript.TYPE_WOOD_BED:
			decoded[building_id]["preferred_bed_owner"] = raw_bed_owner
		if record.has("output_reserve"):
			var reserve: Variant = record["output_reserve"]
			if not reserve is Dictionary or reserve.size() != 2 or record_state != STATE_COMPLETE \
					or _plank_reserve_recipe(type_id).is_empty() or not reserve_owner.is_empty() \
					or reserve.get("item") != ItemTypesScript.ID_WOOD_PLANK \
					or not _is_integral_number(reserve.get("target")) or not PLANK_RESERVE_TARGETS.has(int(reserve.target)):
				return _reject("invalid or duplicate output reserve")
			reserve_owner = building_id
			decoded[building_id]["output_reserve"] = {"item": ItemTypesScript.ID_WOOD_PLANK, "target": int(reserve.target)}
		if record.has("meal_reserve"):
			if typeof(record["meal_reserve"]) != TYPE_BOOL or record_state != STATE_COMPLETE \
					or type_id != BuildingTypesScript.TYPE_WOOD_COOKSTOVE:
				return _reject("building '%s' has an invalid meal reserve mode" % building_id)
			if record["meal_reserve"]:
				decoded[building_id]["meal_reserve"] = true
		if record.has("meal_reserve_recipe"):
			if not bool(decoded[building_id].get("meal_reserve", false)) \
					or not (record["meal_reserve_recipe"] is String) \
					or record["meal_reserve_recipe"] != RecipeTypesScript.RECIPE_MEAT_MEAL:
				return _reject("building '%s' has an invalid meal reserve recipe" % building_id)
			decoded[building_id]["meal_reserve_recipe"] = record["meal_reserve_recipe"]
		if number < max_seen_id:
			out_of_order = true
		max_seen_id = maxi(max_seen_id, number)

	for key in decoded_floors.keys():
		if decoded_occupancy.has(key) and str(decoded[decoded_floors[key]].get("state", "")) != STATE_COMPLETE \
				and not floor_can_share_furniture_type(str(decoded[decoded_occupancy[key]].get("type", ""))):
			return _reject("unfinished floor overlaps a building at " + str(key))

	# A counter that is not ahead of the ids already in use would hand out a
	# duplicate id on the next placement, so it is corruption, not a warning.
	if max_seen_id >= next_id:
		return _reject("next_building_id %d is not ahead of the highest used id %d" % [next_id, max_seen_id])

	if not (payload.get("research") is Dictionary):
		return _reject("research is not an object")
	var research: Dictionary = payload.get("research") as Dictionary
	if not (research.get("unlocked") is Array):
		return _reject("research.unlocked is not an array")
	if not (research.get("progress") is Dictionary):
		return _reject("research.progress is not an object")
	var raw_unlocked: Array = research.get("unlocked") as Array
	var raw_progress: Dictionary = research.get("progress") as Dictionary

	var decoded_unlocked: Dictionary = {}
	for i in raw_unlocked.size():
		var raw_tech: Variant = raw_unlocked[i]
		if not (raw_tech is String):
			return _reject("research.unlocked[%d] is not a string" % i)
		var tech_id: String = str(raw_tech)
		if not ResearchTreeScript.is_known(tech_id):
			return _reject("research.unlocked has unknown tech '%s'" % tech_id)
		if decoded_unlocked.has(tech_id):
			return _reject("research.unlocked repeats '%s'" % tech_id)
		decoded_unlocked[tech_id] = true

	var decoded_progress: Dictionary = {}
	for key in raw_progress.keys():
		if not (key is String):
			return _reject("research.progress has a non-string key")
		var tech_id: String = str(key)
		if not ResearchTreeScript.is_known(tech_id):
			return _reject("research.progress has unknown tech '%s'" % tech_id)
		var raw_value: Variant = raw_progress.get(key)
		if not (typeof(raw_value) == TYPE_INT or typeof(raw_value) == TYPE_FLOAT):
			return _reject("research.progress['%s'] is not a number" % tech_id)
		var value: float = float(raw_value)
		if not is_finite(value) or value < 0.0 or value > MAX_PROGRESS_SECONDS:
			return _reject("research.progress['%s'] is not a finite non-negative number" % tech_id)
		decoded_progress[tech_id] = value

	# Legacy research rows remain required. Unstarted opt-in projects are sparse
	# so saves created before they existed still load.
	for tech_id in ResearchTreeScript.all_ids():
		var required_id: String = str(tech_id)
		if not raw_progress.has(required_id) and not ResearchTreeScript.is_manual_only(required_id):
			return _reject("research.progress is missing '%s'" % required_id)

	# Unlocking and progress must agree in both directions, and prerequisites must be
	# unlocked: otherwise a hand-edited save could grant a scanner without deep
	# drilling, or park a node at full progress while keeping it locked.
	for tech_id in ResearchTreeScript.all_ids():
		var tech: String = str(tech_id)
		var required: float = ResearchTreeScript.required_seconds(tech)
		var progress: float = float(decoded_progress.get(tech, 0.0))
		if decoded_unlocked.has(tech):
			if progress + PROGRESS_EPSILON < required:
				return _reject("research '%s' is unlocked without the required progress" % tech)
			if not ResearchTreeScript.prereqs_met(tech, decoded_unlocked):
				return _reject("research '%s' is unlocked without its prerequisite" % tech)
		elif required > 0.0 and progress + PROGRESS_EPSILON >= required:
			return _reject("research '%s' has full progress but is not unlocked" % tech)
		elif progress > 0.0 and not ResearchTreeScript.prereqs_met(tech, decoded_unlocked):
			# add_research_seconds() refuses to credit a node before its prerequisites
			# are unlocked, so even a single second here is an impossible save.
			return _reject("research '%s' has progress but its prerequisite is not unlocked" % tech)

	if not (payload.get("underground_deposits") is Array):
		return _reject("underground_deposits is not an array")
	var decoded_underground = UndergroundLedgerScript.new()
	if payload_version < UNDERGROUND_SCHEMA_VERSION:
		if not (payload.get("underground_deposits") as Array).is_empty() or payload.has("scanner_states"):
			return _reject("legacy save contains underground state")
	else:
		if not decoded_underground.deserialize({"deposits": payload["underground_deposits"], "next": payload.get("scanner_states")}):
			return _reject("invalid underground discovery ledger")
		for row in decoded_underground.deposits():
			if int(row["seed"]) != UndergroundCoordsScript.SEED:
				return _reject("underground deposit has wrong world seed")
			var scanner_id: String = str(row["scanner_id"])
			if _id_number(scanner_id) >= next_id:
				return _reject("underground deposit has unallocated scanner id")
			if decoded.has(scanner_id) and str(decoded[scanner_id].get("type", "")) != "underground_scanner":
				return _reject("underground discovery refers to a non-scanner")

	# Version 1 predates cargo. Adding the field there would let a hand-edited old
	# save smuggle in items that no version-1 build could have produced, so it is
	# treated as corruption; the migration is "empty ledger", not "whatever the
	# file claims". From version 2 on the ledger must be present, because that is
	# the only shape those builds ever wrote.
	var decoded_cargo: Dictionary = {}
	var decoded_next_cargo: int = 1
	if payload_version < CARGO_SCHEMA_VERSION:
		if payload.has("cargo"):
			return _reject("schema_version %d must not carry cargo" % payload_version)
	else:
		if not (payload.get("cargo") is Dictionary):
			return _reject("cargo is not an object")
		var cargo: Dictionary = payload.get("cargo") as Dictionary
		if not _is_nonneg_integral(cargo.get("next_cargo_id")):
			return _reject("cargo.next_cargo_id is not a non-negative integer")
		decoded_next_cargo = int(cargo.get("next_cargo_id"))
		if decoded_next_cargo < 1 or decoded_next_cargo > MAX_NEXT_ID:
			return _reject("cargo.next_cargo_id %d is out of range" % decoded_next_cargo)
		if not (cargo.get("held") is Array):
			return _reject("cargo.held is not an array")
		var raw_held: Array = cargo.get("held") as Array
		if raw_held.size() > MAX_CARGO_RECORDS:
			return _reject("cargo.held count %d exceeds the limit" % raw_held.size())
		var seen_cargo_ids: Dictionary = {}
		var seen_holders: Dictionary = {}
		var max_cargo_number: int = 0
		for i in raw_held.size():
			var entry: Variant = raw_held[i]
			if not (entry is Dictionary):
				return _reject("cargo.held[%d] is not an object" % i)
			var record: Dictionary = entry as Dictionary
			var raw_cargo_id: Variant = record.get("cargo_id")
			if not (raw_cargo_id is String):
				return _reject("cargo.held[%d] has a non-string cargo_id" % i)
			var cargo_id: String = str(raw_cargo_id)
			var number: int = _cargo_number(cargo_id)
			if number < 1:
				return _reject("cargo.held[%d] has a malformed cargo_id '%s'" % [i, cargo_id])
			if seen_cargo_ids.has(cargo_id):
				return _reject("duplicate cargo_id '%s'" % cargo_id)
			seen_cargo_ids[cargo_id] = true
			var raw_holder: Variant = record.get("holder_id")
			if not (raw_holder is String) or str(raw_holder) == "":
				return _reject("cargo.held[%d] has an empty holder_id" % i)
			var holder: String = str(raw_holder)
			if seen_holders.has(holder):
				return _reject("colonist '%s' holds two cargo stacks" % holder)
			seen_holders[holder] = true
			var type_id: String = str(record.get("item_type_id", ""))
			if not ItemTypesScript.is_valid_id(type_id):
				return _reject("cargo '%s' has unknown item type '%s'" % [cargo_id, type_id])
			# Upper bound is the stack limit, not CARRY_CAPACITY: lowering the
			# prototype capacity later must not turn existing saves into
			# corruption. The runtime gate still refuses to exceed capacity.
			if not _is_integral_number(record.get("count")):
				return _reject("cargo '%s' has a non-integer count" % cargo_id)
			var count: int = int(record.get("count"))
			if count < 1 or count > ItemTypesScript.MAX_STACK_COUNT:
				return _reject("cargo '%s' has an illegal count %d" % [cargo_id, count])
			decoded_cargo[holder] = {
				"cargo_id": cargo_id,
				"item_type_id": type_id,
				"count": count,
			}
			max_cargo_number = maxi(max_cargo_number, number)
		if max_cargo_number >= decoded_next_cargo:
			return _reject("cargo.next_cargo_id %d is not ahead of the highest used id %d" % [decoded_next_cargo, max_cargo_number])

	# MVP-04A: a pre-food save must not carry a food field (the same anti-smuggling
	# rule cargo uses). A current save owes a well-formed one; values stay in
	# 0..100 and holders must be distinct, so a corrupt ledger is refused rather
	# than silently clamped into a plausible-looking colonist.
	var decoded_food: Dictionary = {}
	if payload_version < FOOD_SCHEMA_VERSION:
		if payload.has("food"):
			return _reject("schema_version %d must not carry food" % payload_version)
	else:
		if not (payload.get("food") is Dictionary):
			return _reject("food is not an object")
		var food_payload: Dictionary = payload.get("food") as Dictionary
		if not (food_payload.get("values") is Array):
			return _reject("food.values is not an array")
		var raw_food: Array = food_payload.get("values") as Array
		if raw_food.size() > MAX_FOOD_HOLDERS:
			return _reject("food.values count %d exceeds the limit" % raw_food.size())
		var seen_food: Dictionary = {}
		for i in raw_food.size():
			var row: Variant = raw_food[i]
			if not (row is Array):
				return _reject("food.values[%d] is not an array" % i)
			var entry: Array = row as Array
			if entry.size() != 2:
				return _reject("food.values[%d] must have two fields" % i)
			if not _valid_food_holder(entry[0]):
				return _reject("food.values[%d] has an invalid holder id" % i)
			var holder: String = str(entry[0])
			if seen_food.has(holder):
				return _reject("food.values repeats holder '%s'" % holder)
			seen_food[holder] = true
			if not _is_integral_number(entry[1]) and typeof(entry[1]) != TYPE_FLOAT:
				return _reject("food.values[%d] has a non-numeric value" % i)
			var value: float = float(entry[1])
			if not is_finite(value) or value < FoodConfigScript.MIN_FOOD \
					or value > FoodConfigScript.MAX_FOOD:
				return _reject("food.values[%d] is outside 0..100" % i)
			decoded_food[holder] = value

	# MVP-04B: identical contract, one generation later. A pre-energy save must
	# not carry the field (anti-smuggling, exactly like cargo and food), and a
	# current save owes a well-formed ledger whose values stay inside 0..100.
	var decoded_energy: Dictionary = {}
	if payload_version < ENERGY_SCHEMA_VERSION:
		if payload.has("energy"):
			return _reject("schema_version %d must not carry energy" % payload_version)
	else:
		if not (payload.get("energy") is Dictionary):
			return _reject("energy is not an object")
		var energy_payload: Dictionary = payload.get("energy") as Dictionary
		if not (energy_payload.get("values") is Array):
			return _reject("energy.values is not an array")
		var raw_energy: Array = energy_payload.get("values") as Array
		if raw_energy.size() > MAX_ENERGY_HOLDERS:
			return _reject("energy.values count %d exceeds the limit" % raw_energy.size())
		var seen_energy: Dictionary = {}
		for i in raw_energy.size():
			var row: Variant = raw_energy[i]
			if not (row is Array):
				return _reject("energy.values[%d] is not an array" % i)
			var entry: Array = row as Array
			if entry.size() != 2:
				return _reject("energy.values[%d] must have two fields" % i)
			if not _valid_holder_id(entry[0]):
				return _reject("energy.values[%d] has an invalid holder id" % i)
			var holder: String = str(entry[0])
			if seen_energy.has(holder):
				return _reject("energy.values repeats holder '%s'" % holder)
			seen_energy[holder] = true
			if not _is_integral_number(entry[1]) and typeof(entry[1]) != TYPE_FLOAT:
				return _reject("energy.values[%d] has a non-numeric value" % i)
			var value: float = float(entry[1])
			if not is_finite(value) or value < RestConfigScript.MIN_ENERGY \
					or value > RestConfigScript.MAX_ENERGY:
				return _reject("energy.values[%d] is outside 0..100" % i)
			decoded_energy[holder] = value

	# Schema 8 adds the persistent health ledger. Older saves start each current
	# colonist at full health when adopted; explicit v8 rows are strict.
	var decoded_health: Dictionary = {}
	if payload_version < HEALTH_SCHEMA_VERSION:
		if payload.has("health"):
			return _reject("schema_version %d must not carry health" % payload_version)
	else:
		if not (payload.get("health") is Dictionary):
			return _reject("health is not an object")
		var health_payload: Dictionary = payload.get("health") as Dictionary
		if not (health_payload.get("values") is Array):
			return _reject("health.values is not an array")
		var raw_health: Array = health_payload.get("values") as Array
		if raw_health.size() > MAX_HEALTH_HOLDERS:
			return _reject("health.values count %d exceeds the limit" % raw_health.size())
		var seen_health: Dictionary = {}
		for i in raw_health.size():
			var row: Variant = raw_health[i]
			if not (row is Array):
				return _reject("health.values[%d] is not an array" % i)
			var entry: Array = row as Array
			if entry.size() != 2 or not _valid_holder_id(entry[0]):
				return _reject("health.values[%d] has an invalid holder row" % i)
			var holder: String = str(entry[0])
			if seen_health.has(holder):
				return _reject("health.values repeats holder '%s'" % holder)
			seen_health[holder] = true
			if not _is_integral_number(entry[1]) and typeof(entry[1]) != TYPE_FLOAT:
				return _reject("health.values[%d] has a non-numeric value" % i)
			var value: float = float(entry[1])
			if not is_finite(value) or value < HealthConfigScript.MIN_HEALTH \
					or value > HealthConfigScript.MAX_HEALTH:
				return _reject("health.values[%d] is outside 0..100" % i)
			decoded_health[holder] = value

	# MVP-05A: storage is the newest child schema. A pre-v6 save must not carry
	# the field (anti-smuggling, same rule cargo/food/energy use), and migrates
	# by attaching an empty ledger to every existing storage building without
	# touching buildings, delivered, cargo, research, food or energy.
	var decoded_storage: Dictionary = {}
	if payload_version < STORAGE_SCHEMA_VERSION:
		if payload.has("storage"):
			return _reject("schema_version %d must not carry storage" % payload_version)
		for building_id in decoded.keys():
			var type_id: String = str((decoded[building_id] as Dictionary).get("type", ""))
			if BuildingTypesScript.is_storage_type(type_id):
				decoded_storage[str(building_id)] = {
					"building": str(building_id), "items": {}
				}
	else:
		if not (payload.get("storage") is Dictionary):
			return _reject("storage is not an object")
		var storage_payload: Dictionary = payload.get("storage") as Dictionary
		if not (storage_payload.get("entries") is Array):
			return _reject("storage.entries is not an array")
		var raw_entries: Array = storage_payload.get("entries") as Array
		if raw_entries.size() > MAX_BUILDINGS:
			return _reject("storage.entries count %d exceeds the limit" % raw_entries.size())
		var seen_storage_buildings: Dictionary = {}
		for i in raw_entries.size():
			var row: Variant = raw_entries[i]
			if not (row is Array):
				return _reject("storage.entries[%d] is not an array" % i)
			var entry: Array = row as Array
			if entry.size() != 2:
				return _reject("storage.entries[%d] must have two fields" % i)
			if not (entry[0] is String) or str(entry[0]) == "":
				return _reject("storage.entries[%d] has an invalid building id" % i)
			var building_id: String = str(entry[0])
			if not decoded.has(building_id):
				return _reject("storage names unknown building '%s'" % building_id)
			if seen_storage_buildings.has(building_id):
				return _reject("storage repeats building '%s'" % building_id)
			seen_storage_buildings[building_id] = true
			var building_record: Dictionary = decoded[building_id] as Dictionary
			var type_id: String = str(building_record.get("type", ""))
			if not BuildingTypesScript.is_storage_type(type_id):
				return _reject("building '%s' is not a storage type" % building_id)
			if not (entry[1] is Array):
				return _reject("storage['%s'].items is not an array" % building_id)
			var items: Dictionary = {}
			var stored_total: int = 0
			for j in (entry[1] as Array).size():
				var item_row: Variant = (entry[1] as Array)[j]
				if not (item_row is Array):
					return _reject("storage['%s'].items[%d] is not an array" % [building_id, j])
				var pair: Array = item_row as Array
				if pair.size() != 2:
					return _reject("storage['%s'].items[%d] must have two fields" % [building_id, j])
				var item_id: String = str(pair[0])
				if not ItemTypesScript.is_valid_id(item_id):
					return _reject("storage['%s'] has unknown item '%s'" % [building_id, item_id])
				# A globally valid item is not enough: the container's own accepted
				# set is authoritative. add_storage() refuses anything outside it and
				# can_remove_storage() would refuse to take it back, so a row like
				# that could never be retrieved by normal play and cannot have been
				# written by any API in this file. It is corruption, not a warning.
				if not BuildingTypesScript.storage_accepted_items(type_id).has(item_id):
					return _reject("storage['%s'] does not accept item '%s'" % [building_id, item_id])
				if items.has(item_id):
					return _reject("storage['%s'] repeats item '%s'" % [building_id, item_id])
				if not _is_integral_number(pair[1]):
					return _reject("storage['%s'] has a non-integer count of '%s'" % [building_id, item_id])
				var amount: int = int(pair[1])
				if amount < 1 or amount > BuildingTypesScript.storage_capacity(type_id):
					return _reject("storage['%s'] has an illegal count of '%s'" % [building_id, item_id])
				items[item_id] = amount
				stored_total += amount
			if stored_total > BuildingTypesScript.storage_capacity(type_id):
				return _reject("storage['%s'] exceeds its capacity" % building_id)
			if str(building_record.get("state", STATE_COMPLETE)) != STATE_COMPLETE \
					and stored_total > 0:
				return _reject("blueprint '%s' cannot hold storage items" % building_id)
			decoded_storage[building_id] = {"building": building_id, "items": items}
		# serialize() writes an explicit entry for every storage building, even
		# an empty one. A missing row is a truncated save, not "zero items".
		for building_id in decoded.keys():
			var type_id: String = str((decoded[building_id] as Dictionary).get("type", ""))
			if BuildingTypesScript.is_storage_type(type_id) \
					and not seen_storage_buildings.has(str(building_id)):
				return _reject("storage is missing building '%s'" % str(building_id))

	# MVP-05B: production is the newest child schema, and follows the exact rule
	# cargo/food/energy/storage already use. A pre-v7 payload must not carry the
	# field, and migrates by attaching a DISABLED order to every existing
	# production building -- an upgraded colony must never start producing on its
	# own. Nothing else (buildings, delivered, cargo, research, food, energy,
	# storage) is rewritten.
	var decoded_production: Dictionary = {}
	if payload_version < PRODUCTION_SCHEMA_VERSION:
		if payload.has("production"):
			return _reject("schema_version %d must not carry production" % payload_version)
		for building_id in decoded.keys():
			var type_id: String = str((decoded[building_id] as Dictionary).get("type", ""))
			if BuildingTypesScript.is_production_type(type_id):
				decoded_production[str(building_id)] = {
					"building": str(building_id), "enabled": false, "progress": 0.0
				}
	else:
		if not (payload.get("production") is Dictionary):
			return _reject("production is not an object")
		var production_payload: Dictionary = payload.get("production") as Dictionary
		if not (production_payload.get("entries") is Array):
			return _reject("production.entries is not an array")
		var raw_production: Array = production_payload.get("entries") as Array
		if raw_production.size() > MAX_BUILDINGS:
			return _reject("production.entries count %d exceeds the limit" % raw_production.size())
		var seen_production: Dictionary = {}
		for i in raw_production.size():
			var row: Variant = raw_production[i]
			if not (row is Array):
				return _reject("production.entries[%d] is not an array" % i)
			var entry: Array = row as Array
			if entry.size() != 2:
				return _reject("production.entries[%d] must have two fields" % i)
			if not (entry[0] is String) or str(entry[0]) == "":
				return _reject("production.entries[%d] has an invalid building id" % i)
			var building_id: String = str(entry[0])
			if not decoded.has(building_id):
				return _reject("production names unknown building '%s'" % building_id)
			if seen_production.has(building_id):
				return _reject("production repeats building '%s'" % building_id)
			seen_production[building_id] = true
			var building_record: Dictionary = decoded[building_id] as Dictionary
			var type_id: String = str(building_record.get("type", ""))
			if not BuildingTypesScript.is_production_type(type_id):
				return _reject("building '%s' is not a production type" % building_id)
			if not (entry[1] is Array):
				return _reject("production['%s'] is not an array" % building_id)
			var pair: Array = entry[1] as Array
			if pair.size() not in [2, 3, 4]:
				return _reject("malformed production order for " + building_id)
			var remaining := 0
			if pair.size() >= 3:
				if not _is_integral_number(pair[2]) or pair[2] < 1 or pair[2] > 4 \
						or building_record.get("state") != STATE_COMPLETE:
					return _reject("invalid production quantity for " + building_id)
				remaining = int(pair[2])
			# The order flag is a real boolean in the payload. Accepting 0/1 here
			# would let a hand-edited save switch production on with a value no
			# writer in this file ever produces.
			if typeof(pair[0]) != TYPE_BOOL:
				return _reject("production['%s'] has a non-boolean order flag" % building_id)
			var recipe := str(building_record.get("meal_reserve_recipe", BuildingTypesScript.production_recipe(type_id)))
			if building_record.has("meal_reserve_recipe") and remaining != 0:
				return _reject("meal reserve cannot have a finite batch: " + building_id)
			if pair.size() == 4:
				if not pair[3] is String or not RecipeTypesScript.is_alternate_for(pair[3], type_id) \
						or remaining <= 0 or bool(building_record.get("meal_reserve", false)):
					return _reject("invalid alternate recipe for " + building_id)
				recipe = pair[3]
			var required: float = RecipeTypesScript.seconds_of(recipe)
			if required <= 0.0:
				return _reject("production['%s'] has no usable recipe" % building_id)
			if not (typeof(pair[1]) == TYPE_INT or typeof(pair[1]) == TYPE_FLOAT):
				return _reject("production['%s'] has a non-numeric progress" % building_id)
			var progress: float = float(pair[1])
			if not is_finite(progress) or progress < 0.0 \
					or progress > required + PROGRESS_EPSILON:
				return _reject("production['%s'] has an invalid progress" % building_id)
			if bool(pair[0]) and str(building_record.get("state", STATE_COMPLETE)) != STATE_COMPLETE:
				return _reject("blueprint '%s' cannot have a running order" % building_id)
			decoded_production[building_id] = {"building": building_id,
				"enabled": bool(pair[0]), "progress": minf(progress, required), "remaining": remaining}
			if pair.size() == 4:
				(decoded_production[building_id] as Dictionary)["recipe"] = recipe
		# Same truncation rule as storage: every production building owns a row.
		for building_id in decoded.keys():
			var type_id: String = str((decoded[building_id] as Dictionary).get("type", ""))
			if BuildingTypesScript.is_production_type(type_id) \
					and not seen_production.has(str(building_id)):
				return _reject("production is missing building '%s'" % str(building_id))

	var decoded_population = preload("res://scripts/world/population_roster.gd").new()
	if not decoded_population.deserialize(payload.get("population", [])):
		return _reject(decoded_population.last_error)
	var decoded_threats = ThreatsScript.new()
	if payload_version >= THREAT_SCHEMA_VERSION:
		if not decoded_threats.deserialize(payload.get("frontier_threats"), decoded):
			return _reject("invalid frontier threat ledger")
	elif payload.has("frontier_threats"):
		return _reject("legacy save contains frontier threats")
	if out_of_order:
		var ids := decoded.keys()
		ids.sort_custom(func(a, b): return _id_number(str(a)) < _id_number(str(b)))
		var ordered := {}
		for id in ids:
			ordered[id] = decoded[id]
		decoded = ordered
	next_building_id = next_id
	next_cargo_id = decoded_next_cargo
	if not reserve_owner.is_empty():
		var order: Dictionary = decoded_production.get(reserve_owner, {})
		if not decoded_unlocked.has(ResearchTreeScript.TECH_STOCK_PLANNING) or order.is_empty() \
				or int(order.get("remaining", 0)) != 0 or order.has("recipe"):
			return _reject("output reserve requires researched ordinary production")
	_buildings = decoded
	_preferred_construction_site = ""
	var preferred: Variant = payload.get("preferred_construction_site", "")
	# A stale or malformed optional preference never invalidates the colony.
	if preferred is String:
		set_preferred_construction_site(preferred)
	_occupied = decoded_occupancy
	_floors = decoded_floors
	_roofs = decoded_roofs
	_unlocked = decoded_unlocked
	_progress = decoded_progress
	_cargo = decoded_cargo
	_food = decoded_food
	_energy = decoded_energy
	_health = decoded_health
	_population = decoded_population
	var seen_bed_owners: Dictionary = {}
	for bed in building_ids():
		var bed_record: Dictionary = _buildings[bed]
		if not bed_record.has("preferred_bed_owner"):
			continue
		var bed_owner := bed_preference_owner(str(bed))
		if bed_owner.is_empty() or seen_bed_owners.has(bed_owner):
			bed_record.erase("preferred_bed_owner")
		else:
			seen_bed_owners[bed_owner] = true
	_health_requires_complete_roster = payload_version >= HEALTH_SCHEMA_VERSION
	_storage = decoded_storage
	_production = decoded_production
	_underground = decoded_underground
	_threats = decoded_threats
	modified = false
	_room_benefit_cache.clear()
	building_changed.emit("", Vector2i.ZERO)
	footprint_changed.emit([], false)
	return true


## Reason for the most recent rejection; "" after a successful decode.
func _reject(message: String) -> bool:
	last_error = message
	return false


## --- Helpers ---------------------------------------------------------------

func _unlocked_from_payload(payload: Dictionary, tech_id: String) -> bool:
	var research: Variant = payload.get("research")
	if not (research is Dictionary):
		return false
	var unlocked: Variant = (research as Dictionary).get("unlocked")
	if not (unlocked is Array):
		return false
	return (unlocked as Array).has(tech_id)


## Called only after a successful placement gate or accepted demolition.
## Observers always see a complete record/index pair, never a partial edit.
func _set_footprint(building_id: String, occupied: bool) -> void:
	var record: Dictionary = _buildings[building_id]
	var origin := Vector2i(record.x, record.y)
	var cells := BuildingTypesScript.footprint_cells(record.type, origin)
	var layer := _occupied
	if record.type == BuildingTypesScript.TYPE_WOOD_FLOOR:
		layer = _floors
	elif BuildingTypesScript.is_roof(str(record.type)):
		layer = _roofs
	var uncovered := []
	for tile in cells:
		if occupied:
			layer[tile] = building_id
		else:
			layer.erase(tile)
			if not _occupied.has(tile) and not _floors.has(tile) and not _roofs.has(tile):
				uncovered.append(tile)
	if not occupied:
		_buildings.erase(building_id)
	if record.get("state", "") == STATE_COMPLETE:
		_invalidate_room_benefits(str(record.type), building_id)
	building_changed.emit(building_id, origin)
	if occupied or not uncovered.is_empty():
		footprint_changed.emit(cells if occupied else uncovered, occupied)


## Parses "building:12" -> 12. Returns -1 for anything else, including
## "building:", "building:0", "building:01" and "building:12x".
func _id_number(building_id: String) -> int:
	if not building_id.begins_with(ID_PREFIX):
		return -1
	var suffix: String = building_id.substr(ID_PREFIX.length())
	if suffix == "" or not suffix.is_valid_int():
		return -1
	if suffix.begins_with("0"):
		return -1
	var number: int = int(suffix)
	return number if number >= 1 else -1


## Parses "cargo:12" -> 12, with the same strictness as building ids.
func _cargo_number(cargo_id: String) -> int:
	if not cargo_id.begins_with(CARGO_ID_PREFIX):
		return -1
	var suffix: String = cargo_id.substr(CARGO_ID_PREFIX.length())
	if suffix == "" or not suffix.is_valid_int():
		return -1
	if suffix.begins_with("0"):
		return -1
	var number: int = int(suffix)
	return number if number >= 1 else -1


func _is_coord(value: int) -> bool:
	return value >= COORD_MIN and value <= COORD_MAX


func _is_coord_variant(value: Variant) -> bool:
	if not _is_integral_number(value):
		return false
	var number: int = int(value)
	return _is_coord(number)


## JSON has a single number type, so `2` comes back as `2.0`. Accept an int or an
## exactly integral finite float; reject 2.5, "2", NAN and INF.
func _is_integral_number(value: Variant) -> bool:
	var t: int = typeof(value)
	if t == TYPE_INT:
		return true
	if t == TYPE_FLOAT:
		var f: float = float(value)
		return is_finite(f) and f == floor(f)
	return false


func _is_nonneg_integral(value: Variant) -> bool:
	if not _is_integral_number(value):
		return false
	return float(value) >= 0.0
