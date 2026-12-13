class_name UndergroundGeology
extends RefCounted

## Versioned deterministic underground deposits, independent of chunk residency.
const VERSION: int = 1
const REGION_SIZE: int = 64
const CELL_RESERVE: int = 12
const MAX_ATTEMPTS: int = 128
const COORD_MIN: int = -2147483648
const COORD_MAX: int = 2147483647
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")
const ChunkGeneratorScript = preload("res://scripts/world/chunk_generator.gd")

static func deposit_id(seed: int, scanner_id: String, index: int) -> String:
	return "underground:%d:%d:%s:%d" % [VERSION, seed, scanner_id, index]

static func ore_at(seed: int, tile: Vector2i) -> int:
	var rx: int = floori(float(tile.x) / REGION_SIZE)
	var ry: int = floori(float(tile.y) / REGION_SIZE)
	var region_hash: int = _sample("%d:%d:%d:%d" % [VERSION, seed, rx, ry])
	return SurfaceOreScript.ORE_IRON if region_hash % 2 == 0 else SurfaceOreScript.ORE_COPPER

## A scan tries nearby, separated 2x2 patches. As discoveries accumulate,
## the search region grows instead of forcing the player to move the scanner.
## attempt is a deterministic collision retry, not another discovery event.
static func candidate(seed: int, scanner_id: String, index: int, origin: Vector2i, attempt: int) -> Dictionary:
	if index < 0 or attempt < 0 or attempt >= MAX_ATTEMPTS or scanner_id.is_empty():
		return {}
	var id: String = deposit_id(seed, scanner_id, index)
	var radius: int = 6 + floori(sqrt(float(index + 1))) * 3 + floori(float(attempt) / 16.0) * 4
	var hx: int = _sample(id + ":x:" + str(attempt))
	var hy: int = _sample(id + ":y:" + str(attempt))
	var x: int = int(origin.x) + 2 * (posmod(hx, 2 * radius + 1) - radius)
	var y: int = int(origin.y) + 2 * (posmod(hy, 2 * radius + 1) - radius)
	if x < COORD_MIN or y < COORD_MIN or x >= COORD_MAX or y >= COORD_MAX:
		return {}
	# Avoid ocean-only discoveries that cannot be reached by a land drill.
	var cells: Array = []
	for dy in range(2):
		for dx in range(2):
			if ChunkGeneratorScript.tile_id_at_world(x + dx, y + dy, seed) == ChunkGeneratorScript.TERRAIN_OCEAN:
				return {}
			cells.append({"x": x + dx, "y": y + dy, "initial": CELL_RESERVE, "remaining": CELL_RESERVE})
	return {"id": id, "version": VERSION, "seed": seed, "scanner_id": scanner_id,
		"index": index, "ore_id": ore_at(seed, Vector2i(x, y)), "cells": cells}


static func _sample(key: String) -> int:
	return key.sha256_text().substr(0, 8).hex_to_int()
