class_name ChunkView
extends TileMapLayer

## One shared TileMapLayer renders every active chunk.
## All set_cell/erase_cell calls happen on the main thread.
## When a fog state is injected, terrain is shown only for visible tiles;
## explored-but-hidden tiles use a dimmed atlas and unexplored tiles use pure
## black. No real terrain information is ever written for unexplored cells.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")

const TERRAIN_COLORS: Array[Color] = [
	Color(0.10, 0.30, 0.55), # ocean
	Color(0.85, 0.78, 0.45), # beach
	Color(0.25, 0.60, 0.25), # grass
	Color(0.10, 0.40, 0.18), # forest
	Color(0.50, 0.50, 0.52), # stone
	Color(0.92, 0.94, 0.98), # snow
]

const TERRAIN_COUNT: int = 6
const UNEXPLORED_ATLAS: int = 6
const DIM_OFFSET: int = 7
const DIM_FACTOR: float = 0.34

var _applied_ops: int = 0
var _erased_ops: int = 0
var _refreshed_ops: int = 0
var _fog_state: Object = null
var _active_data: Dictionary = {}


func _ready() -> void:
	_build_placeholder_tileset()


func set_fog_state(state: Object) -> void:
	_fog_state = state


func _build_placeholder_tileset() -> void:
	var tile_size: int = CoordsScript.TILE_SIZE
	var columns: int = DIM_OFFSET + TERRAIN_COUNT
	var img := Image.create(tile_size * columns, tile_size, false, Image.FORMAT_RGBA8)
	for i in TERRAIN_COLORS.size():
		img.fill_rect(Rect2i(i * tile_size, 0, tile_size, tile_size), TERRAIN_COLORS[i])
	img.fill_rect(Rect2i(UNEXPLORED_ATLAS * tile_size, 0, tile_size, tile_size), Color(0, 0, 0, 1))
	for i in TERRAIN_COLORS.size():
		var dim: Color = TERRAIN_COLORS[i] * DIM_FACTOR
		dim.a = 1.0
		img.fill_rect(Rect2i((DIM_OFFSET + i) * tile_size, 0, tile_size, tile_size), dim)
	var tex := ImageTexture.create_from_image(img)
	var source := TileSetAtlasSource.new()
	source.texture = tex
	for i in columns:
		source.create_tile(Vector2i(i, 0))
	var ts := TileSet.new()
	ts.add_source(source, 0)
	tile_set = ts


func _atlas_for(world_tile: Vector2i, terrain: int) -> int:
	if terrain < 0 or terrain >= TERRAIN_COLORS.size():
		return -1
	if _fog_state == null:
		return terrain
	var st: int = int(_fog_state.call("get_state", world_tile))
	match st:
		0: # UNEXPLORED -- never reveal real terrain
			return UNEXPLORED_ATLAS
		1: # EXPLORED, currently hidden -- dimmed remembered terrain
			var remembered: int = int(_fog_state.call("get_remembered_terrain", world_tile))
			if remembered < 0 or remembered >= TERRAIN_COLORS.size():
				remembered = terrain
			return DIM_OFFSET + remembered
		_: # VISIBLE
			return terrain


func _set_world_tile(world_tile: Vector2i, terrain: int) -> void:
	var atlas: int = _atlas_for(world_tile, terrain)
	if atlas < 0:
		erase_cell(world_tile)
	else:
		set_cell(world_tile, 0, Vector2i(atlas, 0), 0)


func apply_chunk(data: Object) -> int:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var size: int = CoordsScript.CHUNK_SIZE
	var ops: int = 0
	for ly in size:
		for lx in size:
			var world_tile := Vector2i(origin.x + lx, origin.y + ly)
			var terrain: int = data.get_tile(Vector2i(lx, ly))
			_set_world_tile(world_tile, terrain)
			ops += 1
	_active_data[str(data.key)] = data
	_applied_ops += ops
	return ops


## Build the erase cursor for one chunk. The returned Dictionary is mutable:
## ChunkStreamer passes the remaining per-frame budget and the cursor advances
## by that many cells. With the full 1024 budget a whole chunk is erased in a
## single call; nothing in the current scheduler stops half-way.
func begin_erase(data: Object) -> Dictionary:
	return {
		"key": str(data.key),
		"coord": data.coord,
		"origin": CoordsScript.chunk_to_world_origin(data.coord),
		"next": 0,
		"total": CoordsScript.CHUNK_SIZE * CoordsScript.CHUNK_SIZE,
	}


## Erase up to `budget` cells starting at the cursor in `state`.
## Returns the number of TileMap operations actually performed.
func erase_chunk_partial(state: Dictionary, budget: int) -> int:
	var total: int = int(state["total"])
	var next_index: int = int(state["next"])
	var count: int = mini(maxi(budget, 0), total - next_index)
	if count <= 0:
		return 0
	var origin: Vector2i = state["origin"]
	var size: int = CoordsScript.CHUNK_SIZE
	for i in count:
		var idx: int = next_index + i
		erase_cell(Vector2i(origin.x + idx % size, origin.y + int(idx / size)))
	state["next"] = next_index + count
	_erased_ops += count
	if int(state["next"]) >= total:
		_active_data.erase(str(state["key"]))
	return count


## One-shot erase kept for compatibility; ChunkStreamer calls begin_erase() and
## erase_chunk_partial() instead.
func erase_chunk(data: Object) -> int:
	var state: Dictionary = begin_erase(data)
	return erase_chunk_partial(state, int(state["total"]))


## Incrementally re-render the given world tiles from cached chunk data.
func refresh_tiles(tiles: Array) -> int:
	if _fog_state == null:
		return 0
	var ops: int = 0
	for tile_v in tiles:
		var tile: Vector2i = tile_v
		var chunk: Vector2i = CoordsScript.world_to_chunk(tile)
		var data_v: Variant = _active_data.get(CoordsScript.chunk_key(chunk), null)
		if data_v == null:
			continue
		var local: Vector2i = CoordsScript.world_to_local_tile(tile)
		_set_world_tile(tile, (data_v as Object).get_tile(local))
		ops += 1
	_refreshed_ops += ops
	return ops


func ops_since_start() -> Dictionary:
	return {"applied": _applied_ops, "erased": _erased_ops, "refreshed": _refreshed_ops}


## Read-only inspection of what is actually painted in the TileMap.
## Used by regression tests to distinguish normal / dim / black tiles.
func rendered_atlas(world_tile: Vector2i) -> int:
	var coords: Vector2i = get_cell_atlas_coords(world_tile)
	if coords.x < 0 or coords.y < 0:
		return -1
	return coords.x


func atlas_kind(atlas: int) -> String:
	if atlas < 0:
		return "none"
	if atlas == UNEXPLORED_ATLAS:
		return "unexplored"
	if atlas >= DIM_OFFSET and atlas < DIM_OFFSET + TERRAIN_COUNT:
		return "dim"
	if atlas >= 0 and atlas < TERRAIN_COUNT:
		return "normal"
	return "unknown"
