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

const REASON_WALKABLE: String = "walkable"
const REASON_OCEAN: String = "ocean"
const REASON_BUILDING: String = "building"
const REASON_DYNAMIC: String = "dynamic"
const REASON_UNAVAILABLE: String = "data_unavailable"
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

var _dynamic_blocked: Dictionary = {}
var _active_cache: Dictionary = {}
var _modified_cache: Dictionary = {}
var _modified_cache_ready: bool = false
var _base_cache: Dictionary = {}
var _query_open: bool = false
## Persistent per-tile walkability result cache for the hot path search loop.
## Keyed by packed tile coordinate; cleared whenever `generation` advances
## (configure/invalidate/dynamic block edits), so it can never outlive a world
## change. Bounded so a very long path cannot grow it without limit.
const NAV_CACHE_LIMIT: int = 16384
var _nav_cache: Dictionary = {}
var _nav_cache_generation: int = -1
## Per-query chunk lookups: packed chunk coordinate -> ChunkData (or false when
## no data exists). Cleared with the other per-query caches so active/modified
## chunk changes between searches are always observed.
var _query_chunk_data: Dictionary = {}
## Per-generation finished-building blocked map. Only used when the colony
## exposes blocked_movement_cells(); test doubles that only implement
## building_at_tile() keep the per-tile query path.
var _blocked_tiles: Dictionary = {}
var _blocked_tiles_generation: int = -1
var _blocked_tiles_supported: bool = false
## Base terrain chunks are pure functions of seed + coordinate. The A* loop
## visits thousands of tiles across the same handful of chunks; keeping a
## bounded cache across queries removes repeated generate() calls without
## exposing anything beyond what navigation already reads.
const BASE_CACHE_CHUNK_LIMIT: int = 96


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
	# Each search sees a fresh snapshot: a test or gameplay change between two
	# searches (dynamic terrain provider, modified chunks) must never be hidden
	# by the previous search's per-tile cache.
	_nav_cache.clear()
	_nav_cache_generation = generation
	_query_chunk_data.clear()
	_blocked_tiles_supported = false
	if _colony != null and _colony.has_method("blocked_movement_cells"):
		_blocked_tiles_supported = true
		if _blocked_tiles_generation != generation:
			_blocked_tiles.clear()
			for cell in _colony.blocked_movement_cells():
				_blocked_tiles[_pack_tile(cell as Vector2i)] = true
			_blocked_tiles_generation = generation


func end_query() -> void:
	_query_open = false
	_active_cache.clear()
	_modified_cache.clear()
	_modified_cache_ready = false
	_query_chunk_data.clear()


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
	_nav_cache.clear()
	_nav_cache_generation = -1


## Single query result. `available=false` means the caller must not treat the
## tile as passable; A* turns that into a distinct failure status.
func check(tile: Vector2i) -> Dictionary:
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
	if _colony != null and _colony.has_method("blocks_movement_at"):
		# MVP-03-A: only a FINISHED building blocks. A blueprint owns its cells and
		# refuses overlaps, but it has to stay walkable -- otherwise no colonist
		# could ever reach the site to deliver materials to it or to build it.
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


## Fast scalar form of check() for the A* inner loop.
## Returns -1 when dynamic data is unavailable, 0 when the tile cannot be
## entered (ocean / finished building / dynamic block), 1 when walkable.
## The result is cached per generation; callers must treat it as read-only.
func nav_state(tile: Vector2i) -> int:
	if not _valid_tile(tile):
		return -1
	if _nav_cache_generation != generation:
		_nav_cache.clear()
		_nav_cache_generation = generation
	var key: int = (tile.x << 32) | (tile.y & 0xffffffff)
	if _nav_cache.has(key):
		return int(_nav_cache[key])
	var state: int = _nav_state_uncached(tile)
	if _nav_cache.size() >= NAV_CACHE_LIMIT:
		_nav_cache.clear()
	_nav_cache[key] = state
	return state


func _pack_tile(tile: Vector2i) -> int:
	return (tile.x << 32) | (tile.y & 0xffffffff)


func _nav_state_uncached(tile: Vector2i) -> int:
	if not _dynamic_blocked.is_empty() and bool(_dynamic_blocked.get(_dynamic_key(tile), false)):
		return 0
	var terrain: int = _terrain_id_at(tile)
	if terrain < 0:
		return -1
	if terrain == GeneratorScript.TERRAIN_OCEAN:
		return 0
	if _colony != null:
		if _blocked_tiles_supported:
			if _blocked_tiles.has(_pack_tile(tile)):
				return 0
		elif _colony.has_method("blocks_movement_at"):
			if bool(_colony.blocks_movement_at(tile)):
				return 0
		elif _colony.has_method("building_at_tile"):
			if not (_colony.building_at_tile(tile) as Dictionary).is_empty():
				return 0
	return 1


func terrain_is_available(result: Dictionary) -> bool:
	return str(result.get("reason", "")) != REASON_UNAVAILABLE


func is_walkable(tile: Vector2i) -> bool:
	return bool(check(tile).get("walkable", false))


func _valid_tile(tile: Vector2i) -> bool:
	return tile.x >= COORD_MIN and tile.x <= COORD_MAX and tile.y >= COORD_MIN and tile.y <= COORD_MAX


func _dynamic_key(tile: Vector2i) -> String:
	return "%d,%d" % [tile.x, tile.y]


func _terrain_id_at(tile: Vector2i) -> int:
	if _terrain_provider != null and _terrain_provider.has_method("terrain_id_at"):
		return int(_terrain_provider.terrain_id_at(tile))
	# Power-of-two chunk math, inlined: the A* loop touches this per new tile and
	# the old string keys + float floor divisions were a large share of a search.
	var cx: int = tile.x >> 5
	var cy: int = tile.y >> 5
	var chunk_id: int = (cx << 32) | (cy & 0xffffffff)
	var data: Variant = _query_chunk_data.get(chunk_id)
	if data == null:
		data = _resolve_chunk_data(Vector2i(cx, cy))
		_query_chunk_data[chunk_id] = data
	if not (data is Object):
		return -1
	var tiles_v: Variant = (data as Object).get("tiles")
	if tiles_v is PackedByteArray:
		return int((tiles_v as PackedByteArray)[((tile.y & 31) << 5) | (tile.x & 31)])
	return int((data as Object).call("get_tile", Vector2i(tile.x & 31, tile.y & 31)))


## Resolve one chunk's live/modified/staged/base data. Returns a ChunkData-like
## object or false when no source can answer for that chunk.
func _resolve_chunk_data(chunk: Vector2i) -> Variant:
	var key: String = "%d,%d" % [chunk.x, chunk.y]
	# 1) Live active chunk (fast path and newest unsaved state).
	if _streamer != null and _streamer.has_method("get_active_chunk"):
		var active: Object = _streamer.get_active_chunk(chunk)
		if active != null:
			return active
	# 2) Modified runtime chunks, including cached and queued ones.
	if not _modified_cache_ready:
		_modified_cache_ready = true
		if _streamer != null and _streamer.has_method("collect_modified_chunks"):
			for item in _streamer.collect_modified_chunks():
				var data: Object = item as Object
				if data != null:
					_modified_cache[str(data.get("key"))] = data
	if _modified_cache.has(key):
		return _modified_cache[key]
	# 3) Modified chunks already staged into this save slot but not live.
	if _session != null and _session.has_method("has_modified_chunk") and bool(_session.has_modified_chunk(key)):
		var staged: Object = _session.load_modified_chunk(key)
		if staged != null:
			return staged
	# 4) Deterministic base terrain. Generate one pure ChunkData per touched
	# chunk, never through the streamer, so the view is unaffected.
	if not _base_cache.has(key):
		if _base_cache.size() >= BASE_CACHE_CHUNK_LIMIT:
			_base_cache.clear()
		_base_cache[key] = GeneratorScript.generate(chunk, world_seed)
	return _base_cache[key]
