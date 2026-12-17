extends RefCounted
## Optional, slot-local tile placement plan. This does not move actors or touch
## disk: the session owner applies the completed plan as one unit and owns pins.
const Coords = preload("res://scripts/world/chunk_coords.gd")
const FORMAT_VERSION := 1
const COORD_MIN := -2147483648
const COORD_MAX := 2147483647
const ADJACENT := [Vector2i.ZERO, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP,
	Vector2i(-1, 1), Vector2i(1, 1), Vector2i(-1, -1), Vector2i(1, -1)]

var _slot: String
var _generation: int
var _status: String = "legacy"
var _ids: Array = []
var _destinations: Dictionary = {}
var _homes: Dictionary = {}
var _positions: Dictionary = {}
var _claimed: Dictionary = {}
var _fallback: Array = []
var _allows_tile: Callable

## Runtime roster is the authority. A valid section with bad individual records
## still lets other actors restore; an invalid envelope is entirely ignored.
static func encode(slot: String, locations: Dictionary) -> Dictionary:
	var rows: Dictionary = {}
	for id: String in locations:
		if locations[id] is Vector2i:
			var tile: Vector2i = locations[id]
			rows[id] = [tile.x, tile.y]
	return {"version": FORMAT_VERSION, "slot": slot, "tiles": rows}


## Canonicalize JSON's numeric representation and ignore invalid actor hints.
## Storage can compare the read-back value without accepting truncated floats.
static func normalize(slot: String, section: Variant) -> Variant:
	if not (section is Dictionary) or section.get("version") != FORMAT_VERSION \
			or section.get("slot") != slot or not (section.get("tiles") is Dictionary):
		return null
	var rows: Dictionary = {}
	for id: Variant in section.tiles:
		var tile: Variant = _decode_tile(section.tiles[id])
		if id is String and tile is Vector2i:
			rows[id] = tile
	return encode(slot, rows)


func begin(slot: String, generation: int, section: Variant, defaults: Dictionary,
		allows_tile: Callable) -> void:
	_slot = slot
	_generation = generation
	_homes = defaults.duplicate()
	_ids = defaults.keys()
	_ids.sort()
	_allows_tile = allows_tile
	_destinations.clear()
	_positions.clear()
	_claimed.clear()
	_fallback.clear()
	if section == null:
		_status = "legacy"
		return
	if not (section is Dictionary) or section.get("version") != FORMAT_VERSION 			or section.get("slot") != slot or not (section.get("tiles") is Dictionary):
		_status = "ignored"
		return
	_status = "waiting"
	var rows: Dictionary = section.tiles
	for id: String in _ids:
		var value: Variant = _decode_tile(rows.get(id))
		if value is Vector2i and _allows_tile.call(value):
			_destinations[id] = value
		else:
			_fallback.append(id)


## Before starting or ticking simulation, pin these chunks and let the active
## provider stream them. On completion these are the landing chunks, not a
## lasting substitute for normal standing-actor pins.
func requested_chunks() -> Array:
	var unique: Dictionary = {}
	if _status in ["legacy", "ignored", "failed", "applied"]:
		return []
	for chosen: Vector2i in _positions.values():
		unique[Coords.world_to_chunk(chosen)] = true
	for id: String in _ids:
		if _positions.has(id):
			continue
		if _destinations.has(id):
			unique[Coords.world_to_chunk(_destinations[id])] = true
		else:
			for tile: Vector2i in _fallback_tiles(id):
				unique[Coords.world_to_chunk(tile)] = true
	return unique.keys()


## A token must be unique per *adoption*, even when reloading the same slot.
## Forced fallback only abandons unready saved positions, never checks a
## location against nonresident terrain. Ready results still need acknowledge.
func poll(slot: String, generation: int, chunk_ready: Callable,
		is_walkable: Callable, force_fallback: bool = false) -> Dictionary:
	if slot != _slot or generation != _generation:
		return {"status": "stale"}
	if _status not in ["waiting", "ready"]:
		return {"status": _status}
	# Readiness and collision are live facts. Never carry partial placement
	# decisions across frames while other candidate chunks are still streaming.
	_status = "waiting"
	_positions.clear()
	_claimed.clear()
	# Resolve preferred destinations before homes; a fallback never displaces
	# another valid saved position.
	for id: String in _ids:
		if _positions.has(id) or not _destinations.has(id):
			continue
		var tile: Vector2i = _destinations[id]
		if not chunk_ready.call(Coords.world_to_chunk(tile)):
			if not force_fallback:
				return {"status": "waiting"}
		elif _allows_tile.call(tile) and is_walkable.call(tile):
			# Several colonists can legally stand on the same tile (e.g. rally).
			_record(id, tile)
			continue
		_destinations.erase(id)
		_fallback.append(id)
	for id: String in _ids:
		if _positions.has(id):
			continue
		var waiting := false
		for tile: Vector2i in _fallback_tiles(id):
			if not chunk_ready.call(Coords.world_to_chunk(tile)):
				waiting = true
				break
			if _landable(tile, is_walkable):
				_record(id, tile)
				break
		if waiting:
			return {"status": "waiting"}
		if not _positions.has(id):
			_status = "failed"
			return {"status": _status}
	_status = "ready"
	return {"status": _status, "tiles": _positions.duplicate(), "fallback": _fallback.duplicate()}


func acknowledge(slot: String, generation: int) -> bool:
	if slot != _slot or generation != _generation or _status != "ready":
		return false
	_status = "applied"
	return true


func _record(id: String, tile: Vector2i) -> void:
	_positions[id] = tile
	_claimed[tile] = true


func _landable(tile: Vector2i, is_walkable: Callable) -> bool:
	return not _claimed.has(tile) and _allows_tile.call(tile) and is_walkable.call(tile)


func _fallback_tiles(id: String) -> Array:
	var result: Array = []
	var origin: Vector2i = _homes[id]
	for offset: Vector2i in ADJACENT:
		# Do not wrap a Vector2i coordinate at the representation limits.
		var x: int = int(origin.x) + int(offset.x)
		var y: int = int(origin.y) + int(offset.y)
		if _valid_component(x) and _valid_component(y):
			var tile := Vector2i(x, y)
			if _allows_tile.call(tile):
				result.append(tile)
	return result


static func _decode_tile(value: Variant) -> Variant:
	if not (value is Array) or value.size() != 2 			or not _valid_component(value[0]) or not _valid_component(value[1]):
		return null
	return Vector2i(int(value[0]), int(value[1]))


static func _valid_component(value: Variant) -> bool:
	# JSON numbers may decode as exact doubles. Reject fractions, non-finite
	# numbers, booleans and values outside Vector2i representation.
	return (value is float or value is int) and is_finite(float(value)) 		and value >= COORD_MIN and value <= COORD_MAX and float(value) == floor(float(value))
