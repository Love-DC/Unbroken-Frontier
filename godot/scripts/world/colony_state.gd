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
const ResearchTreeScript = preload("res://scripts/world/research_tree.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")

## Sub-schema of the colony payload. Root WorldSave stays at version 4; this
## counter only tracks the colony object itself.
##   1 -> buildings + research + empty deposit ledger (MVP-02C-A).
##   2 -> adds the colonist cargo ledger (Issue #30). A version 1 payload loads
##        as "nobody carries anything" rather than being rejected.
const SCHEMA_VERSION: int = 2
const LEGACY_SCHEMA_VERSION: int = 1
const ID_PREFIX: String = "building:"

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
## cell key -> building id, rebuilt on every mutation; never serialized.
var _occupied: Dictionary = {}
var _unlocked: Dictionary = {}
var _progress: Dictionary = {}
## holder colonist stable id -> {cargo_id, item_type_id, count}. One active
## stack per colonist, keyed by stable id (never a node id or array index).
var _cargo: Dictionary = {}


func _init() -> void:
	_clear()


func _clear() -> void:
	next_building_id = 1
	next_cargo_id = 1
	_buildings = {}
	_occupied = {}
	_unlocked = {}
	_progress = {}
	_cargo = {}
	modified = false
	for tech_id in ResearchTreeScript.all_ids():
		_progress[str(tech_id)] = 0.0


## --- Buildings -------------------------------------------------------------

func building_count() -> int:
	return _buildings.size()


## Numeric order, so HUD text and serialized arrays never follow hash order.
func building_ids() -> Array:
	var ids: Array = _buildings.keys()
	ids.sort_custom(func(a, b): return _id_number(str(a)) < _id_number(str(b)))
	return ids


func has_building(building_id: String) -> bool:
	return _buildings.has(building_id)


## Returns a copy so callers cannot mutate the registry by accident.
func get_building(building_id: String) -> Dictionary:
	if not _buildings.has(building_id):
		return {}
	return (_buildings[building_id] as Dictionary).duplicate()


func building_at_tile(tile: Vector2i) -> Dictionary:
	var id: String = str(_occupied.get(_cell_key(tile), ""))
	if id == "":
		return {}
	return get_building(id)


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


## Placement gate. Kept separate from place_building() so a UI can preview
## validity without touching state.
func can_place(type_id: String, origin: Vector2i) -> Dictionary:
	if BuildingTypesScript.is_reserved(type_id):
		return {"ok": false, "error": "building type '%s' is reserved for a later MVP-02C stage" % type_id}
	if not BuildingTypesScript.is_placeable(type_id):
		return {"ok": false, "error": "unknown building type '%s'" % type_id}
	if _buildings.size() >= MAX_BUILDINGS:
		return {"ok": false, "error": "building limit reached (%d)" % MAX_BUILDINGS}
	var required_tech: String = BuildingTypesScript.required_tech(type_id)
	if required_tech != "" and not is_unlocked(required_tech):
		return {"ok": false, "error": "building type '%s' requires research '%s'" % [type_id, required_tech]}
	for cell in BuildingTypesScript.footprint_cells(type_id, origin):
		var tile: Vector2i = cell
		if not _is_coord(tile.x) or not _is_coord(tile.y):
			return {"ok": false, "error": "footprint leaves the int32 coordinate range"}
		var occupied_by: String = str(_occupied.get(_cell_key(tile), ""))
		if occupied_by != "":
			return {"ok": false, "error": "footprint overlaps building '%s' at (%d,%d)" % [occupied_by, tile.x, tile.y]}
	return {"ok": true, "error": ""}


## Instant, free placement (prototype rule, see spec §3.1). Returns the new
## stable id so callers never guess it.
func place_building(type_id: String, origin: Vector2i) -> Dictionary:
	var gate: Dictionary = can_place(type_id, origin)
	if not bool(gate.get("ok", false)):
		return {"ok": false, "id": "", "error": str(gate.get("error", "placement rejected"))}
	if next_building_id > MAX_NEXT_ID:
		return {"ok": false, "id": "", "error": "building id counter exhausted"}
	var building_id: String = "%s%d" % [ID_PREFIX, next_building_id]
	var record: Dictionary = {
		"id": building_id,
		"type": type_id,
		"x": origin.x,
		"y": origin.y,
	}
	_buildings[building_id] = record
	next_building_id += 1
	_rebuild_occupancy()
	modified = true
	return {"ok": true, "id": building_id, "error": ""}


## Demolition. Research progress and the deposit ledger are deliberately
## untouched: losing a bench must never roll back what was already discovered.
func remove_building(building_id: String) -> bool:
	if not _buildings.has(building_id):
		return false
	_buildings.erase(building_id)
	_rebuild_occupancy()
	modified = true
	return true


## Every placed building that can be worked at, in stable id order.
func buildings_of_type(type_id: String) -> Array:
	var result: Array = []
	for building_id in building_ids():
		if str((_buildings[building_id] as Dictionary).get("type", "")) == type_id:
			result.append(str(building_id))
	return result


## The bench whose interaction cell is `tile`, or "" when no building matches.
func building_working_at(tile: Vector2i) -> String:
	for building_id in building_ids():
		if building_interact_tile(str(building_id)) == tile:
			return str(building_id)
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
func available_research() -> Array:
	var result: Array = []
	for tech_id in ResearchTreeScript.all_ids():
		if can_research(str(tech_id)):
			result.append(str(tech_id))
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


## --- Underground ledger (reserved for 02C-C) --------------------------------

func deposit_count() -> int:
	return 0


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


## --- Serialization ---------------------------------------------------------

## Deterministic payload: buildings by numeric id, research ids sorted. Two
## colonies in the same logical state must produce byte-identical JSON.
func serialize() -> Dictionary:
	var building_list: Array = []
	for building_id in building_ids():
		var record: Dictionary = _buildings[building_id] as Dictionary
		building_list.append({
			"id": str(record.get("id", building_id)),
			"type": str(record.get("type", "")),
			"x": int(record.get("x", 0)),
			"y": int(record.get("y", 0)),
		})
	var progress: Dictionary = {}
	var tech_ids: Array = ResearchTreeScript.all_ids()
	for tech_id in tech_ids:
		progress[str(tech_id)] = progress_of(str(tech_id))
	var held: Array = []
	for holder in cargo_holder_ids():
		var record: Dictionary = _cargo[holder] as Dictionary
		held.append({
			"cargo_id": str(record.get("cargo_id", "")),
			"holder_id": holder,
			"item_type_id": str(record.get("item_type_id", "")),
			"count": int(record.get("count", 0)),
		})
	return {
		"schema_version": SCHEMA_VERSION,
		"next_building_id": next_building_id,
		"buildings": building_list,
		"research": {
			"unlocked": unlocked_ids(),
			"progress": progress,
		},
		# Always present from 02C-A on: the field is part of the v3 contract even
		# while this stage cannot produce any deposit.
		"underground_deposits": [],
		# Schema 2 (Issue #30). Written even when empty, so "nobody carries
		# anything" is an explicit statement rather than a missing field.
		"cargo": {
			"next_cargo_id": next_cargo_id,
			"held": held,
		},
	}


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
	var schema: int = int(payload.get("schema_version"))
	if schema < LEGACY_SCHEMA_VERSION or schema > SCHEMA_VERSION:
		return _reject("unsupported schema_version %d (supported: %d..%d)" % [schema, LEGACY_SCHEMA_VERSION, SCHEMA_VERSION])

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
	var max_seen_id: int = 0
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
			var key: String = _cell_key(tile)
			if decoded_occupancy.has(key):
				return _reject("building '%s' footprint overlaps '%s' at (%d,%d)" % [building_id, str(decoded_occupancy[key]), tile.x, tile.y])
			decoded_occupancy[key] = building_id
		decoded[building_id] = {"id": building_id, "type": type_id, "x": origin.x, "y": origin.y}
		max_seen_id = maxi(max_seen_id, number)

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

	# serialize() always writes every known node, so a missing key is not "0 seconds",
	# it is a truncated save. Defaulting it to 0.0 would silently drop research.
	for tech_id in ResearchTreeScript.all_ids():
		var required_id: String = str(tech_id)
		if not raw_progress.has(required_id):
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
	if not (payload.get("underground_deposits") as Array).is_empty():
		return _reject("underground_deposits must stay empty until MVP-02C-C")

	# Schema 1 predates cargo. Adding the field there would let a hand-edited old
	# save smuggle in items that no schema-1 build could have produced, so it is
	# treated as corruption; the migration is "empty ledger", not "whatever the
	# file claims".
	var decoded_cargo: Dictionary = {}
	var decoded_next_cargo: int = 1
	if schema < 2:
		if payload.has("cargo"):
			return _reject("schema_version 1 must not carry cargo")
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

	next_building_id = next_id
	next_cargo_id = decoded_next_cargo
	_buildings = decoded
	_occupied = decoded_occupancy
	_unlocked = decoded_unlocked
	_progress = decoded_progress
	_cargo = decoded_cargo
	modified = false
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


func _rebuild_occupancy() -> void:
	_occupied = {}
	for building_id in building_ids():
		var record: Dictionary = _buildings[building_id] as Dictionary
		var type_id: String = str(record.get("type", ""))
		var origin := Vector2i(int(record.get("x", 0)), int(record.get("y", 0)))
		for cell in BuildingTypesScript.footprint_cells(type_id, origin):
			_occupied[_cell_key(cell)] = str(building_id)


func _cell_key(tile: Vector2i) -> String:
	return "%d,%d" % [tile.x, tile.y]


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
