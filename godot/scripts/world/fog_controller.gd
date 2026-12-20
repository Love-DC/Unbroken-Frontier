class_name FogController
extends RefCounted

## Computes circular vision (union of colonists) and writes fog states to the
## shared ChunkView tilemap. No extra framework; pure world-tile logic.

const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")

const DEFAULT_VISION_RADIUS: int = 8
signal visible_tiles_changed

var vision_radius: int = DEFAULT_VISION_RADIUS
var _shape := "circle"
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
var _reads_fog_cell: bool = false
var _last_visible: Dictionary[Vector2i, bool] = {}
var _revealed_tiles: int = 0


func configure(view: Object, terrain_provider: Object, visibility_provider: Object = null) -> void:
	_view = view
	_terrain_provider = terrain_provider
	_reads_fog_cell = terrain_provider != null and terrain_provider.has_method("read_visible_fog_cell")
	state.bind_visibility_provider(visibility_provider)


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
	_shape = "circle"


func bind_rule(rule: Dictionary, default_radius: int, provider: Object) -> void:
	set_circle_radius(int(rule.get("radius", default_radius)))
	_shape = rule.get("shape", "circle")
	state.bind_visibility_provider(provider)


## Session setup binds the same bounds that navigation and streaming own.
func set_world_bounds(bounds: Object) -> void:
	state.set_world_bounds(bounds)


func _in_range(dx: int, dy: int, radius_squared: int) -> bool:
	match _shape:
		"diamond":
			return absi(dx) + absi(dy) <= vision_radius
		"square":
			return true # The caller already iterates the bounding box.
	return dx * dx + dy * dy <= radius_squared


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
func refresh_visible() -> Array:
	state.clear_visible()
	# Refresh-scoped only: a move, harvest or slot switch must be seen next time.
	var herds := {}
	var now: Dictionary[Vector2i, bool] = {}
	var r2: int = vision_radius * vision_radius
	for colonist in _colonists:
		var pos: Vector2 = colonist.global_position
		var center: Vector2i = ExplorationScript.world_pos_to_tile(pos)
		for dx in range(-vision_radius, vision_radius + 1):
			for dy in range(-vision_radius, vision_radius + 1):
				if not _in_range(dx, dy, r2):
					continue
				var tile := Vector2i(center.x + dx, center.y + dy)
				if now.has(tile):
					continue
				# A radius crossing unloaded space must not create empty open-world memories.
				if not state.can_observe(tile):
					continue
				var was_explored: bool = state.has_observation(tile)
				# Read live data only after the observation/visibility gate, and
				# leave prior memories intact where the active chunk is absent.
				if _reads_fog_cell:
					var sample: Array = _terrain_provider.call("read_visible_fog_cell", tile, herds)
					if sample.is_empty():
						state.mark_visible(tile, -1)
					else:
						state.mark_visible(tile, sample[0], sample[1], sample[2], sample[3])
				else:
					state.mark_visible(tile, _terrain_at(tile), _ore_at(tile), _plant_code_at(tile),
						_fauna_code_at(tile))
				if not was_explored:
					_revealed_tiles += 1
				now[tile] = true

	var dirty: Array = []
	for tile: Vector2i in now:
		if not _last_visible.has(tile):
			dirty.append(tile)
	for tile: Vector2i in _last_visible:
		if not now.has(tile):
			dirty.append(tile)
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
	if not dirty.is_empty():
		visible_tiles_changed.emit()
	return dirty


## Called after exploration state is deserialized (e.g. world save load).
## The old visible cache no longer describes what is painted in the TileMap:
## drop it, recompute from current colonist positions, and repaint BOTH the
## newly visible cells (normal terrain) and cells that used to be visible
## (dimmed remembered terrain). Without this, a restored VISIBLE tile can stay
## painted with the dim atlas even though its logic state is correct.
func refresh_after_exploration_restore() -> Array:
	var stale := _last_visible.duplicate()
	_last_visible.clear()
	var dirty: Array = refresh_visible()
	var painted: Dictionary[Vector2i, bool] = {}
	for tile: Vector2i in dirty:
		painted[tile] = true
	var extra: Array = []
	for tile: Vector2i in stale:
		if not painted.has(tile):
			extra.append(tile)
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
		"colonists": _colonists.size(),
	}
