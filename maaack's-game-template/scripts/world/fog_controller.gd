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
var _colonists: Array = []
var _terrain_provider: Object = null
var _last_visible: Dictionary = {}
var _revealed_tiles: int = 0


func configure(view: Object, terrain_provider: Object) -> void:
	_view = view
	_terrain_provider = terrain_provider


func set_circle_radius(radius: int) -> void:
	vision_radius = maxi(1, radius)


func set_colonists(list: Array) -> void:
	_colonists = list


func _terrain_at(tile: Vector2i) -> int:
	if _terrain_provider == null or not _terrain_provider.has_method("get_terrain_at"):
		return -1
	return int(_terrain_provider.call("get_terrain_at", tile))


## Recompute current visible union from all colonist world tiles.
func refresh_visible() -> Array:
	state.clear_visible()
	var now: Dictionary = {}
	var r2: int = vision_radius * vision_radius
	for colonist in _colonists:
		var pos: Vector2 = colonist.global_position
		var center: Vector2i = ExplorationScript.world_pos_to_tile(pos)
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
				state.mark_visible(tile, terrain)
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
	return dirty + extra


func refresh_all_visible_cells() -> void:
	if _view != null and _view.has_method("refresh_tiles"):
		_view.call("refresh_tiles", state.explored_keys().map(func(k): return ExplorationScript.tile_from_key(str(k))))


func stats() -> Dictionary:
	return {
		"vision_radius": vision_radius,
		"explored_tiles": state.cell_count(),
		"visible_tiles": state.visible_count(),
		"total_newly_revealed": _revealed_tiles,
		"colonists": _colonists.size(),
	}
