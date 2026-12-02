class_name ExplorationState
extends RefCounted

## Persistent per-world-tile exploration memory.
## Independent from chunk data, streaming, and rendering.
## Key is a world-tile coordinate string ("x,y"), so negative coordinates work.
##
## MVP-02B state version 2 adds four resource-memory fields. They are refreshed
## ONLY while the tile is VISIBLE (FogController passes the live values from the
## active ChunkData). EXPLORED tiles keep the last observed values and are never
## refreshed from a hidden chunk, so a dim marker cannot leak current data.

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")

const UNEXPLORED: int = 0
const EXPLORED: int = 1
const VISIBLE: int = 2

## 1 = MVP-01/02A triples [x, y, terrain]; 2 = seven-field records.
const STATE_VERSION: int = 2
const LEGACY_STATE_VERSION: int = 1

const TERRAIN_COUNT: int = 6

# key "x,y" -> {"terrain", "ore_id", "ore_remaining", "ground_id", "ground_count"}
var _cells: Dictionary = {}
# key "x,y" -> true -- current visible set, recomputed every frame, not persisted
var _visible: Dictionary = {}
# key "x,y" -> true -- remembered cells whose last observation still holds ore.
# Derived from `_cells` on every write; never serialized separately. It exists
# so the work scheduler can enumerate remembered ore without scanning every
# explored cell, and it is memory-only on purpose: the authoritative memory is
# still the persisted cell record.
var _ore_tiles: Dictionary = {}


static func key(tile: Vector2i) -> String:
	return "%d,%d" % [tile.x, tile.y]


static func tile_from_key(k: String) -> Vector2i:
	var parts: PackedStringArray = k.split(",")
	if parts.size() != 2:
		return Vector2i.ZERO
	return Vector2i(int(parts[0]), int(parts[1]))


static func world_pos_to_tile(pos: Vector2) -> Vector2i:
	return Vector2i(
		int(floor(pos.x / float(ChunkCoordsScript.TILE_SIZE))),
		int(floor(pos.y / float(ChunkCoordsScript.TILE_SIZE)))
	)


static func tile_center_world(tile: Vector2i) -> Vector2:
	var s: float = float(ChunkCoordsScript.TILE_SIZE)
	return Vector2(float(tile.x) * s + s * 0.5, float(tile.y) * s + s * 0.5)


func _empty_cell() -> Dictionary:
	return {"terrain": -1, "ore_id": 0, "ore_remaining": 0, "ground_id": 0, "ground_count": 0}


func clear_visible() -> void:
	_visible.clear()


## Remember a tile as explored and mark it currently visible.
## `terrain < 0` keeps any previously remembered value.
## `ore` is the live resource snapshot ({"ore_id","remaining","ground_id",
## "ground_count"}); null keeps the previous memory. FogController passes it only
## while the tile is inside the vision radius, which is exactly the "VISIBLE
## only" rule for refreshing resource memory.
func mark_visible(tile: Vector2i, terrain: int, ore: Variant = null) -> void:
	var k: String = key(tile)
	_visible[k] = true
	var cell: Dictionary = (_cells.get(k, _empty_cell()) as Dictionary).duplicate()
	if terrain >= 0:
		cell["terrain"] = terrain
	if ore is Dictionary and not (ore as Dictionary).is_empty():
		var info: Dictionary = ore as Dictionary
		cell["ore_id"] = int(info.get("ore_id", 0))
		cell["ore_remaining"] = int(info.get("remaining", 0))
		cell["ground_id"] = int(info.get("ground_id", 0))
		cell["ground_count"] = int(info.get("ground_count", 0))
		if int(cell["ore_id"]) > 0:
			_ore_tiles[k] = true
		else:
			_ore_tiles.erase(k)
	_cells[k] = cell


func is_visible(tile: Vector2i) -> bool:
	return _visible.has(key(tile))


func is_explored(tile: Vector2i) -> bool:
	return _cells.has(key(tile))


func get_state(tile: Vector2i) -> int:
	var k: String = key(tile)
	if _visible.has(k):
		return VISIBLE
	if _cells.has(k):
		return EXPLORED
	return UNEXPLORED


func get_remembered_terrain(tile: Vector2i) -> int:
	var cell: Variant = _cells.get(key(tile), null)
	if cell == null:
		return -1
	return int((cell as Dictionary).get("terrain", -1))


## Last observed surface resources. All zeros when nothing was ever observed.
func get_remembered_ore(tile: Vector2i) -> Dictionary:
	var cell: Variant = _cells.get(key(tile), null)
	if cell == null:
		return {"ore_id": 0, "ore_remaining": 0, "ground_id": 0, "ground_count": 0}
	var d: Dictionary = cell as Dictionary
	return {
		"ore_id": int(d.get("ore_id", 0)),
		"ore_remaining": int(d.get("ore_remaining", 0)),
		"ground_id": int(d.get("ground_id", 0)),
		"ground_count": int(d.get("ground_count", 0)),
	}


func has_visible_key(k: String) -> bool:
	return _visible.has(k)


## Remembered ore cells, ordered by (y, x). This is a *memory* index: it only
## answers "what did this colony last observe here", never "what is there now".
## Callers must re-validate against the live world before acting.
func remembered_ore_tiles() -> Array:
	var keys: Array = _ore_tiles.keys()
	keys.sort_custom(func(a, b) -> bool:
		var ta: Vector2i = tile_from_key(str(a))
		var tb: Vector2i = tile_from_key(str(b))
		if ta.y != tb.y:
			return ta.y < tb.y
		return ta.x < tb.x)
	var tiles: Array = []
	for k in keys:
		tiles.append(tile_from_key(str(k)))
	return tiles


func remembered_ore_count() -> int:
	return _ore_tiles.size()


func cell_count() -> int:
	return _cells.size()


func visible_count() -> int:
	return _visible.size()


func visible_keys() -> Array:
	return _visible.keys()


func explored_keys() -> Array:
	return _cells.keys()


func serialize() -> Dictionary:
	var keys: Array = _cells.keys()
	keys.sort()
	var arr: Array = []
	for k in keys:
		var t: Vector2i = tile_from_key(str(k))
		var cell: Dictionary = _cells[k]
		arr.append([
			t.x, t.y, int(cell.get("terrain", -1)),
			int(cell.get("ore_id", 0)), int(cell.get("ore_remaining", 0)),
			int(cell.get("ground_id", 0)), int(cell.get("ground_count", 0)),
		])
	return {"version": STATE_VERSION, "cells": arr}


static func _is_exact_int32(v: Variant) -> bool:
	var t: int = typeof(v)
	if t == TYPE_INT:
		return int(v) >= -2147483648 and int(v) <= 2147483647
	if t == TYPE_FLOAT:
		var f: float = float(v)
		if not is_finite(f) or f != floor(f):
			return false
		return f >= -2147483648.0 and f <= 2147483647.0
	return false


## JSON has a single number type, so `2` and `2.0` both arrive as floats. An
## integer-valued field therefore accepts an int or a float that is exactly
## integral and inside the int32 range; `1.5`, `"2"` and `NAN` stay rejected
## instead of being truncated into a plausible-looking value.
static func _is_int(v: Variant) -> bool:
	var t: int = typeof(v)
	if t == TYPE_INT:
		return true
	if t == TYPE_FLOAT:
		var f: float = float(v)
		if not is_finite(f) or f != floor(f):
			return false
		return f >= -2147483648.0 and f <= 2147483647.0
	return false


static func _valid_terrain(v: Variant) -> bool:
	if not _is_int(v):
		return false
	var t: int = int(v)
	return t == -1 or (t >= 0 and t < TERRAIN_COUNT)


## Strict, whole-payload decode. Every record is validated into a temporary
## dictionary first; `_cells` and `_visible` are replaced only when the entire
## payload is valid. A rejected payload must not clear existing exploration.
##
## Empty dictionary == "no exploration recorded" (legacy save).
func deserialize(data: Dictionary) -> bool:
	if data.is_empty():
		_cells = {}
		_visible.clear()
		_ore_tiles.clear()
		return true
	if not _is_int(data.get("version", null)):
		return false
	var version: int = int(data.get("version"))
	if version < LEGACY_STATE_VERSION or version > STATE_VERSION:
		return false
	var cells_v: Variant = data.get("cells", null)
	if not (cells_v is Array):
		return false
	var expected_fields: int = 3 if version == LEGACY_STATE_VERSION else 7
	var decoded: Dictionary = {}
	for item in (cells_v as Array):
		if not (item is Array):
			return false
		var rec: Array = item as Array
		if rec.size() != expected_fields:
			return false
		if not (_is_exact_int32(rec[0]) and _is_exact_int32(rec[1])):
			return false
		if not _valid_terrain(rec[2]):
			return false
		var tile := Vector2i(int(rec[0]), int(rec[1]))
		var k: String = key(tile)
		if decoded.has(k):
			return false
		var cell: Dictionary = {
			"terrain": int(rec[2]), "ore_id": 0, "ore_remaining": 0,
			"ground_id": 0, "ground_count": 0,
		}
		if version == STATE_VERSION:
			for i in range(3, 7):
				if not _is_int(rec[i]):
					return false
			var cell_error: String = SurfaceOreScript.validate_cell(
				int(rec[3]), int(rec[4]), int(rec[5]), int(rec[6])
			)
			if cell_error != "":
				return false
			cell["ore_id"] = int(rec[3])
			cell["ore_remaining"] = int(rec[4])
			cell["ground_id"] = int(rec[5])
			cell["ground_count"] = int(rec[6])
		decoded[k] = cell
	_cells = decoded
	_visible.clear()
	_ore_tiles.clear()
	for k in _cells.keys():
		if int((_cells[k] as Dictionary).get("ore_id", 0)) > 0:
			_ore_tiles[k] = true
	return true
