class_name Walkability
extends RefCounted

## SDD-09 shared blocking query. One place decides whether an absolute world
## tile can be entered; colonists, work systems and future monsters must not
## duplicate terrain/building/dynamic rules.
##
## Data priority for terrain (highest first):
##   1. active ChunkStreamer data (live authority, includes unsaved edits);
##   2. modified runtime chunks (active/cache/queued ops, staged by the streamer);
##   3. the current WorldSave session's in-memory modified chunks;
##   4. deterministic base terrain generated on demand for that chunk.
## Lookups never ask the streamer to load a chunk into the view.

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const GeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const BoundsScript = preload("res://scripts/world/world_chunk_bounds.gd")

const REASON_WALKABLE: String = "walkable"
const REASON_OCEAN: String = "ocean"
const REASON_BUILDING: String = "building"
const REASON_DYNAMIC: String = "dynamic"
const REASON_UNAVAILABLE: String = "data_unavailable"
const REASON_WORLD_BOUNDARY: String = "world_boundary"
const REASON_INVALID: String = "invalid"

const COORD_MIN: int = -2147483648
const COORD_MAX: int = 2147483647

var world_seed: int = ChunkCoordsScript.SEED
var generation: int = 0
var last_error: String = ""

var _streamer: Object = null
var _session: Object = null
var _colony: Object = null
## Optional test/provider override: must implement terrain_id_at(world_tile).
var _terrain_provider: Object = null
var _world_bounds: BoundsScript.Finite = null

var _dynamic_blocked: Dictionary = {}
var _active_cache: Dictionary = {}
var _modified_cache: Dictionary = {}
var _modified_cache_ready: bool = false
var _base_cache: Dictionary = {}
var _query_open: bool = false


func configure(streamer: Object, session: Object, colony_state: Object, seed: int = ChunkCoordsScript.SEED) -> void:
	var changed: bool = (_streamer != streamer or _session != session or _colony != colony_state or world_seed != seed)
	_streamer = streamer
	_session = session
	_colony = colony_state
	world_seed = seed
	if changed:
		invalidate()


func set_terrain_provider(provider: Object) -> void:
	if _terrain_provider != provider:
		_terrain_provider = provider
		invalidate()


## Session integration must bind this before gameplay, never mid-query. Null is
## the existing unbounded policy; no production caller enables it yet.
func set_world_bounds(bounds: BoundsScript.Finite) -> void:
	if _world_bounds != bounds:
		_world_bounds = bounds
		invalidate()


## Write/read/erase must all go through `_dynamic_key()`; a different key format
## silently stores blocks that `check()` can never find.
func set_dynamic_blocked(tile: Vector2i, blocked: bool) -> void:
	if not _valid_tile(tile):
		last_error = "dynamic block tile outside int32 range"
		return
	var key: String = _dynamic_key(tile)
	if blocked:
		_dynamic_blocked[key] = true
	else:
		_dynamic_blocked.erase(key)
	generation += 1


func clear_dynamic_blocks() -> void:
	_dynamic_blocked.clear()
	generation += 1


func begin_query() -> void:
	_query_open = true
	_active_cache.clear()
	_modified_cache.clear()
	_modified_cache_ready = false
	# Base chunks are pure functions of seed + coordinate. Clearing per query
	# keeps the navigation cache bounded even after very long paths.
	_base_cache.clear()


func end_query() -> void:
	_query_open = false
	_active_cache.clear()
	_modified_cache.clear()
	_modified_cache_ready = false
	_base_cache.clear()


## Read-only observability for tests and diagnostics. `open` must be false
## whenever no path search is running, otherwise standalone `check()` calls stop
## rebuilding their bounded cache and can serve a stale snapshot.
func query_is_open() -> bool:
	return _query_open


func dynamic_block_count() -> int:
	return _dynamic_blocked.size()


func query_stats() -> Dictionary:
	return {
		"open": _query_open,
		"active": _active_cache.size(),
		"modified": _modified_cache.size(),
		"base": _base_cache.size(),
		"dynamic": _dynamic_blocked.size(),
	}


func invalidate() -> void:
	generation += 1
	_active_cache.clear()
	_modified_cache.clear()
	_modified_cache_ready = false
	_base_cache.clear()


## Single query result. `available=false` means the caller must not treat the
## tile as passable; A* turns that into a distinct failure status.
func check(tile: Vector2i, for_wildlife: bool = false) -> Dictionary:
	var base := {
		"tile": tile,
		"walkable": false,
		"available": false,
		"reason": REASON_INVALID,
		"terrain": -1,
		"cost": 0.0,
	}
	if not _valid_tile(tile):
		return base

	# Outside is known impassable, not unloaded data. This must run before any
	# terrain/session lookup or A* aborts a valid path merely for probing an edge.
	if _world_bounds != null and not _world_bounds.contains_tile(tile):
		base["reason"] = REASON_WORLD_BOUNDARY
		base["available"] = true
		return base

	if bool(_dynamic_blocked.get(_dynamic_key(tile), false)):
		base["reason"] = REASON_DYNAMIC
		base["available"] = true
		return base

	# Path searches bracket themselves with begin/end_query(). A lone runtime
	# check (path following, UI preview) also gets a bounded one-shot cache.
	var standalone: bool = not _query_open
	if standalone:
		begin_query()

	var terrain: int = _terrain_id_at(tile)
	var blocked_by_building: bool = false
	if for_wildlife and _colony != null and _colony.has_method("blocks_wildlife_movement_at"):
		blocked_by_building = bool(_colony.call("blocks_wildlife_movement_at", tile))
	elif _colony != null and _colony.has_method("blocks_movement_at"):
		# Only finished buildings block; blueprints reserve the site without
		# stopping creatures or the residents delivering its materials.
		blocked_by_building = bool(_colony.call("blocks_movement_at", tile))
	elif _colony != null and _colony.has_method("building_at_tile"):
		# Fallback for a colony implementation that predates the lifecycle.
		blocked_by_building = not (_colony.call("building_at_tile", tile) as Dictionary).is_empty()

	if terrain < 0:
		base["reason"] = REASON_UNAVAILABLE
	elif terrain == GeneratorScript.TERRAIN_OCEAN:
		base["reason"] = REASON_OCEAN
		base["terrain"] = terrain
		base["available"] = true
	elif blocked_by_building:
		base["reason"] = REASON_BUILDING
		base["terrain"] = terrain
		base["available"] = true
	else:
		# Current scope: every non-ocean terrain has the same unit cost. Complex
		# terrain costs belong to a later SDD and are deliberately not invented.
		base["walkable"] = true
		base["available"] = true
		base["reason"] = REASON_WALKABLE
		base["terrain"] = terrain
		base["cost"] = 1.0

	if not terrain_is_available(base):
		base["available"] = false
	if standalone:
		end_query()
	return base


func terrain_is_available(result: Dictionary) -> bool:
	return str(result.get("reason", "")) != REASON_UNAVAILABLE


func is_walkable(tile: Vector2i) -> bool:
	return bool(check(tile).get("walkable", false))


func is_walkable_for_wildlife(tile: Vector2i) -> bool:
	return bool(check(tile, true).get("walkable", false))


func _valid_tile(tile: Vector2i) -> bool:
	return tile.x >= COORD_MIN and tile.x <= COORD_MAX and tile.y >= COORD_MIN and tile.y <= COORD_MAX


func _dynamic_key(tile: Vector2i) -> String:
	return "%d,%d" % [tile.x, tile.y]


func _terrain_id_at(tile: Vector2i) -> int:
	if _terrain_provider != null and _terrain_provider.has_method("terrain_id_at"):
		return int(_terrain_provider.call("terrain_id_at", tile))

	var chunk: Vector2i = ChunkCoordsScript.world_to_chunk(tile)
	var key: String = ChunkCoordsScript.chunk_key(chunk)
	var local: Vector2i = ChunkCoordsScript.world_to_local_tile(tile)

	# 1) Live active chunk (fast path and newest unsaved state).
	if _streamer != null and _streamer.has_method("get_active_chunk"):
		var active: Object = _streamer.call("get_active_chunk", chunk)
		if active != null and active.has_method("get_tile"):
			return int(active.call("get_tile", local))

	# 2) Modified runtime chunks, including cached and queued ones.
	if not _modified_cache_ready:
		_modified_cache_ready = true
		if _streamer != null and _streamer.has_method("collect_modified_chunks"):
			for item in _streamer.call("collect_modified_chunks"):
				var data: Object = item as Object
				if data != null:
					_modified_cache[str(data.get("key"))] = data
	if _modified_cache.has(key):
		return int((_modified_cache[key] as Object).call("get_tile", local))

	# 3) Modified chunks already staged into this save slot but not live.
	if _session != null and _session.has_method("has_modified_chunk") and bool(_session.call("has_modified_chunk", key)):
		var staged: Object = _session.call("load_modified_chunk", key)
		if staged != null and staged.has_method("get_tile"):
			return int(staged.call("get_tile", local))

	# 4) Deterministic base terrain. Generate one pure ChunkData per touched
	# chunk, never through the streamer, so the view is unaffected.
	if not _base_cache.has(key):
		_base_cache[key] = GeneratorScript.generate(chunk, world_seed)
	return int((_base_cache[key] as Object).call("get_tile", local))
