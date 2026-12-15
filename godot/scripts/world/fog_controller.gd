class_name FogController
extends RefCounted

## Computes circular vision (union of colonists) and writes fog states to the
## shared ChunkView tilemap. No extra framework; pure world-tile logic.

const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")

const DEFAULT_VISION_RADIUS: int = 8

var vision_radius: int = DEFAULT_VISION_RADIUS
var state: ExplorationState = ExplorationState.new()
var _view: Object = null
var _resource_view: Object = null
## Issue #21 plant overlay. It has its own memory rule (last observation only),
## so it is a separate view rather than a second responsibility of the ore layer.
var _plant_view: Object = null
## Issue #34-A tree overlay. Fog is the only thing that can tell the layer
## "this cell just became visible"; without it a tree was painted only when the
## whole chunk was re-applied, so walking into an already-resident forest showed
## bare ground.
var _tree_view: Object = null
## Issue #82 fauna overlay. Same rule again: an EXPLORED cell may only be drawn
## from the last observation, so the fog controller is the single place allowed
## to read the live herd -- and only inside the vision radius.
var _fauna_view: Object = null
var _colonists: Array = []
var _terrain_provider: Object = null
var _last_visible: Dictionary = {}
var _revealed_tiles: int = 0
## Colonist tile signature from the last recompute. `refresh_visible(false)`
## is the per-frame call: while every colonist stays on the same tile the
## visible union cannot change, so the expensive 200-tile-per-colonist sweep
## is skipped. Explicit callers keep the default force=true behaviour.
var _last_centers: Array[Vector2i] = []
var _skipped_refreshes: int = 0
## Optional presentation mode: when false every resident chunk is revealed and
## kept visible, so the world behaves like a classic no-fog colony game. The
## persisted exploration state still only records what was actually seen, so
## toggling fog back on never invents remembered tiles.
var enabled: bool = true
var _nofog_seen_chunks: Dictionary = {}


func configure(view: Object, terrain_provider: Object) -> void:
	_view = view
	_terrain_provider = terrain_provider


func set_enabled(value: bool) -> void:
	if enabled == value:
		return
	enabled = value
	_last_centers.clear()
	if not enabled:
		_nofog_seen_chunks.clear()
		refresh_visible(true)
	else:
		# Leaving no-fog: every tile that was only visible because fog was
		# disabled must fall back to its true state. Repaint from the persisted
		# exploration memory, then recompute the live vision union.
		state.clear_visible()
		_last_visible.clear()
		refresh_all_visible_cells()
		refresh_visible(true)


func fog_enabled() -> bool:
	return enabled


## MVP-02B overlay. Kept separate from the terrain view so the terrain atlas
## indices never move.
func set_resource_view(view: Object) -> void:
	_resource_view = view


func set_plant_view(view: Object) -> void:
	_plant_view = view


func set_tree_view(view: Object) -> void:
	_tree_view = view


func set_fauna_view(view: Object) -> void:
	_fauna_view = view


func set_circle_radius(radius: int) -> void:
	vision_radius = maxi(1, radius)


func set_colonists(list: Array) -> void:
	_colonists = list


func _terrain_at(tile: Vector2i) -> int:
	if _terrain_provider == null or not _terrain_provider.has_method("get_terrain_at"):
		return -1
	return int(_terrain_provider.call("get_terrain_at", tile))


## Live resource snapshot, or null when the chunk is not active. Only called
## while computing the VISIBLE set, which is the only place where reading the
## real ore is allowed.
func _ore_at(tile: Vector2i) -> Variant:
	if _terrain_provider == null or not _terrain_provider.has_method("get_surface_ore_at"):
		return null
	var info: Dictionary = _terrain_provider.call("get_surface_ore_at", tile)
	if not bool(info.get("available", false)):
		return null
	return info


## Live plant observation for the tile, encoded as one integer, or -1 when the
## chunk is not active. Same contract as _ore_at(): the value is only read while
## the tile is inside the vision radius, and "not loaded" keeps the previous
## memory instead of overwriting it with "nothing".
func _plant_code_at(tile: Vector2i) -> int:
	if _terrain_provider == null or not _terrain_provider.has_method("plant_memory_code"):
		return -1
	return int(_terrain_provider.call("plant_memory_code", tile))


## Live animal observation for the tile, encoded as one integer, or -1 when the
## chunk is not active. Third instance of the same contract: read only while the
## tile is inside the vision radius, and "not loaded" keeps the previous memory.
func _fauna_code_at(tile: Vector2i) -> int:
	if _terrain_provider == null or not _terrain_provider.has_method("fauna_memory_code"):
		return -1
	return int(_terrain_provider.call("fauna_memory_code", tile))


## Recompute current visible union from all colonist world tiles.
## `force=false` returns immediately when no colonist changed tile since the
## last sweep; the controller also forces a periodic sweep so live plants, ore
## and herds inside the vision radius still refresh their remembered view.
func refresh_visible(force: bool = true) -> Array:
	if not enabled:
		return _refresh_nofog()
	var centers: Array[Vector2i] = []
	centers.resize(_colonists.size())
	for i in _colonists.size():
		var p: Vector2 = (_colonists[i] as Node2D).global_position
		centers[i] = Vector2i(int(floor(p.x / 16.0)), int(floor(p.y / 16.0)))
	if not force and centers == _last_centers:
		_skipped_refreshes += 1
		return []
	_last_centers = centers
	state.clear_visible()
	var now: Dictionary = {}
	var r2: int = vision_radius * vision_radius
	for center in centers:
		for dx in range(-vision_radius, vision_radius + 1):
			for dy in range(-vision_radius, vision_radius + 1):
				if dx * dx + dy * dy > r2:
					continue
				var tile := Vector2i(center.x + dx, center.y + dy)
				var k: String = ExplorationScript.key(tile)
				if now.has(k):
					continue
				var was_explored: bool = state.is_explored(tile)
				var terrain: int = _terrain_at(tile)
				# The tile is inside the vision radius right now, so refreshing
				# both the resource and the plant memory from the active chunk is
				# allowed. Plant memory is persisted with the exploration state.
				state.mark_visible(tile, terrain, _ore_at(tile), _plant_code_at(tile),
					_fauna_code_at(tile))
				if not was_explored:
					_revealed_tiles += 1
				now[k] = true

	var dirty: Array = []
	for k in now.keys():
		if not _last_visible.has(k):
			dirty.append(ExplorationScript.tile_from_key(str(k)))
	for k in _last_visible.keys():
		if not now.has(k):
			dirty.append(ExplorationScript.tile_from_key(str(k)))
	_last_visible = now

	if _view != null and _view.has_method("refresh_tiles"):
		_view.call("refresh_tiles", dirty)
	if _resource_view != null and _resource_view.has_method("refresh_tiles"):
		_resource_view.call("refresh_tiles", dirty)
	if _plant_view != null and _plant_view.has_method("refresh_tiles"):
		_plant_view.call("refresh_tiles", dirty)
	if _tree_view != null and _tree_view.has_method("refresh_tiles"):
		_tree_view.call("refresh_tiles", dirty)
	if _fauna_view != null and _fauna_view.has_method("refresh_tiles"):
		# A herd moves, so a cell that just went out of sight owes a repaint even
		# though its remembered code did not change: the live animal is replaced
		# by the standing memory.
		_fauna_view.call("refresh_tiles", dirty)
	return dirty


## No-fog mode: reveal every tile of each resident chunk once. Newly streamed
## chunks are picked up on the next call; already revealed chunks cost one
## dictionary check each.
func _refresh_nofog() -> Array:
	if _terrain_provider == null or not _terrain_provider.has_method("active_chunks_snapshot"):
		return []
	var dirty: Array = []
	for data_v in _terrain_provider.call("active_chunks_snapshot"):
		var data: Object = data_v as Object
		if data == null:
			continue
		var key: String = str(data.get("key"))
		if _nofog_seen_chunks.has(key):
			continue
		_nofog_seen_chunks[key] = true
		var coord: Vector2i = data.get("coord") as Vector2i
		var origin: Vector2i = coord * ChunkCoordsScript.CHUNK_SIZE
		for ly in ChunkCoordsScript.CHUNK_SIZE:
			for lx in ChunkCoordsScript.CHUNK_SIZE:
				var tile := Vector2i(origin.x + lx, origin.y + ly)
				var was_explored: bool = state.is_explored(tile)
				state.mark_visible(tile, _terrain_at(tile), _ore_at(tile), _plant_code_at(tile),
					_fauna_code_at(tile))
				if not was_explored:
					_revealed_tiles += 1
				dirty.append(tile)
	if dirty.is_empty():
		return dirty
	for view_v in [_view, _resource_view, _plant_view, _tree_view, _fauna_view]:
		if view_v != null and view_v.has_method("refresh_tiles"):
			view_v.call("refresh_tiles", dirty)
	return dirty


## Called after exploration state is deserialized (e.g. world save load).
## The old visible cache no longer describes what is painted in the TileMap:
## drop it, recompute from current colonist positions, and repaint BOTH the
## newly visible cells (normal terrain) and cells that used to be visible
## (dimmed remembered terrain). Without this, a restored VISIBLE tile can stay
## painted with the dim atlas even though its logic state is correct.
func refresh_after_exploration_restore() -> Array:
	var stale: Dictionary = _last_visible.duplicate()
	_last_visible.clear()
	var dirty: Array = refresh_visible()
	var painted: Dictionary = {}
	for tile in dirty:
		painted[ExplorationScript.key(tile)] = true
	var extra: Array = []
	for k in stale.keys():
		if not painted.has(str(k)):
			extra.append(ExplorationScript.tile_from_key(str(k)))
	if not extra.is_empty() and _view != null and _view.has_method("refresh_tiles"):
		_view.call("refresh_tiles", extra)
	if not extra.is_empty() and _resource_view != null and _resource_view.has_method("refresh_tiles"):
		_resource_view.call("refresh_tiles", extra)
	if not extra.is_empty() and _plant_view != null and _plant_view.has_method("refresh_tiles"):
		_plant_view.call("refresh_tiles", extra)
	if not extra.is_empty() and _tree_view != null and _tree_view.has_method("refresh_tiles"):
		_tree_view.call("refresh_tiles", extra)
	if not extra.is_empty() and _fauna_view != null and _fauna_view.has_method("refresh_tiles"):
		_fauna_view.call("refresh_tiles", extra)
	return dirty + extra


func refresh_all_visible_cells() -> void:
	if _view != null and _view.has_method("refresh_tiles"):
		_view.call("refresh_tiles", state.explored_keys().map(func(k): return ExplorationScript.tile_from_key(str(k))))
	if _resource_view != null and _resource_view.has_method("refresh_tiles"):
		_resource_view.call("refresh_tiles", state.explored_keys().map(func(k): return ExplorationScript.tile_from_key(str(k))))
	if _plant_view != null and _plant_view.has_method("refresh_tiles"):
		_plant_view.call("refresh_tiles", state.explored_keys().map(func(k): return ExplorationScript.tile_from_key(str(k))))
	if _tree_view != null and _tree_view.has_method("refresh_tiles"):
		_tree_view.call("refresh_tiles", state.explored_keys().map(func(k): return ExplorationScript.tile_from_key(str(k))))
	if _fauna_view != null and _fauna_view.has_method("refresh_all"):
		_fauna_view.call("refresh_all")


func stats() -> Dictionary:
	return {
		"vision_radius": vision_radius,
		"explored_tiles": state.cell_count(),
		"visible_tiles": state.visible_count(),
		"total_newly_revealed": _revealed_tiles,
		"skipped_refreshes": _skipped_refreshes,
		"enabled": enabled,
		"colonists": _colonists.size(),
	}
