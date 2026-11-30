class_name ExplorationState
extends RefCounted

## Persistent per-world-tile exploration memory.
## Independent from chunk data, streaming, and rendering.
## Key is a world-tile coordinate string ("x,y"), so negative coordinates work.

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")

const UNEXPLORED: int = 0
const EXPLORED: int = 1
const VISIBLE: int = 2

const STATE_VERSION: int = 1

# key "x,y" -> {"terrain": int} -- only explored tiles, remembers last seen terrain
var _cells: Dictionary = {}
# key "x,y" -> true -- current visible set, recomputed every frame, not persisted
var _visible: Dictionary = {}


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


func clear_visible() -> void:
	_visible.clear()


## Remember a tile as explored and mark it currently visible.
## terrain < 0 keeps any previously remembered value.
func mark_visible(tile: Vector2i, terrain: int) -> void:
	var k: String = key(tile)
	_visible[k] = true
	if terrain >= 0:
		_cells[k] = {"terrain": terrain}
	elif not _cells.has(k):
		_cells[k] = {"terrain": -1}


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


func has_visible_key(k: String) -> bool:
	return _visible.has(k)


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
		arr.append([t.x, t.y, get_remembered_terrain(t)])
	return {"version": STATE_VERSION, "cells": arr}


## Missing / empty data is treated as "no exploration recorded" for legacy saves.
func deserialize(data: Dictionary) -> bool:
	_visible.clear()
	_cells.clear()
	if data.is_empty():
		return true
	var version: int = int(data.get("version", 0))
	if version > STATE_VERSION:
		return false
	for item in (data.get("cells", []) as Array):
		if item is Array and (item as Array).size() >= 3:
			var tile := Vector2i(int(item[0]), int(item[1]))
			_cells[key(tile)] = {"terrain": int(item[2])}
	return true
