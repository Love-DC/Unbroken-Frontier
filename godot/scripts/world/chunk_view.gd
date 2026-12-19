class_name ChunkView
extends TileMapLayer

## One shared TileMapLayer renders every active chunk.
## All set_cell/erase_cell calls happen on the main thread.
## When a fog state is injected, terrain is shown only for visible tiles;
## explored-but-hidden tiles use a dimmed atlas and unexplored tiles use pure
## black. No real terrain information is ever written for unexplored cells.
##
## Issue #33: the palette atlas is gone. Tiles now come from the real
## preproduction atlas (16x16 px, 4 columns x 13 rows):
##   row 0-5  : ocean, beach, grass, forest, stone, snow -- 4 visual variants each
##   row 6    : unexplored black
##   row 7-12 : the same six terrains, dimmed for explored-but-hidden memory
## The variant is picked from the *absolute* world coordinate, so a chunk that is
## unloaded and reloaded repaints the identical sprite. Terrain ids, world
## coordinates, chunk generation and save data are untouched.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")

const TERRAIN_ATLAS_PATH: String = "res://assets/art/terrain/terrain_atlas_16x16.png"
const TERRAIN_ATLAS: Texture2D = preload("res://assets/art/terrain/terrain_atlas_16x16.png")

const TERRAIN_COUNT: int = 6
## Visual variants per terrain row in the real atlas.
const ATLAS_COLUMNS: int = 4
const ATLAS_ROWS: int = 13
## Row 6 is solid black and has no variants; rows 7..12 mirror rows 0..5 dimmed.
const UNEXPLORED_ROW: int = 6
const DIM_ROW_OFFSET: int = 7

## Legacy flat ids from the one-row palette atlas. The row index equals the old
## id for every terrain, the fog row and the dim rows, so `rendered_atlas()`
## keeps returning the same numbers the existing drivers assert on.
const UNEXPLORED_ATLAS: int = UNEXPLORED_ROW
const DIM_OFFSET: int = DIM_ROW_OFFSET

## Kept for reference only; nothing paints with these colours any more.
const TERRAIN_COLORS: Array[Color] = [
	Color(0.10, 0.30, 0.55), # ocean
	Color(0.85, 0.78, 0.45), # beach
	Color(0.25, 0.60, 0.25), # grass
	Color(0.10, 0.40, 0.18), # forest
	Color(0.50, 0.50, 0.52), # stone
	Color(0.92, 0.94, 0.98), # snow
]

@export var painted_ground := false
var _paint: Node2D

var _applied_ops: int = 0
var _erased_ops: int = 0
var _refreshed_ops: int = 0
var _fog_state: Object = null
var _active_data: Dictionary = {}


func _ready() -> void:
	# 1:1 pixel art: sample the nearest texel, never smear neighbouring tiles.
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_build_tileset()
	if painted_ground:
		_paint = preload("res://scripts/world/painted_ground.gd").new()
		add_child(_paint)


func set_fog_state(state: Object) -> void:
	_fog_state = state


## Deterministic variant for a world cell. Pure function of the absolute
## coordinate: no RNG, no chunk index, no frame counter, so unloading and
## reloading a chunk (or walking into negative coordinates) can never shuffle
## which sprite a cell uses.
##
## The coordinate is folded into one 32-bit word and run through a Murmur3-style
## finaliser. A plain `x * A ^ y * B` mix is not enough here: it leaves the low
## two bits correlated with the chunk offset, so neighbouring chunks would repeat
## the same variant pattern.
static func variant_for(world_tile: Vector2i) -> int:
	var seed: int = ((world_tile.x & 0xFFFF) << 16) | (world_tile.y & 0xFFFF)
	return _mix32(seed) % ATLAS_COLUMNS


static func _mix32(value: int) -> int:
	var h: int = value & 0xFFFFFFFF
	h = (h ^ (h >> 16)) & 0xFFFFFFFF
	h = (h * 0x85EBCA6B) & 0xFFFFFFFF
	h = (h ^ (h >> 13)) & 0xFFFFFFFF
	h = (h * 0xC2B2AE35) & 0xFFFFFFFF
	h = (h ^ (h >> 16)) & 0xFFFFFFFF
	return h


func _build_tileset() -> void:
	var tile_size: int = CoordsScript.TILE_SIZE
	var source := TileSetAtlasSource.new()
	source.texture = TERRAIN_ATLAS
	source.texture_region_size = Vector2i(tile_size, tile_size)
	# Every (variant, row) pair is a real tile, including the black fog row, so
	# set_cell() never depends on a tile existing by accident.
	for row in ATLAS_ROWS:
		for col in ATLAS_COLUMNS:
			source.create_tile(Vector2i(col, row))
	var ts := TileSet.new()
	ts.tile_size = Vector2i(tile_size, tile_size)
	ts.add_source(source, 0)
	tile_set = ts


## Compatibility alias: older callers still ask for the placeholder builder.
func _build_placeholder_tileset() -> void:
	_build_tileset()


## Atlas coordinates (variant_x, row_y) for a cell, or (-1, -1) when the terrain
## id is out of range and the cell must stay empty.
func _atlas_cell(world_tile: Vector2i, terrain: int) -> Vector2i:
	if terrain < 0 or terrain >= TERRAIN_COUNT:
		return Vector2i(-1, -1)
	var st: int = int(_fog_state.call("get_state", world_tile)) if _fog_state != null else 2
	# An unexplored tile always uses the same black atlas cell. Skip the
	# coordinate hash entirely, including all 1024 tiles of an unseen chunk.
	if st == 0:
		return Vector2i(0, UNEXPLORED_ROW)
	var variant: int = variant_for(world_tile)
	if st == 1: # EXPLORED, currently hidden -- dimmed remembered terrain
		var remembered: int = int(_fog_state.call("get_remembered_terrain", world_tile))
		if remembered < 0 or remembered >= TERRAIN_COUNT:
			remembered = terrain
		return Vector2i(variant, DIM_ROW_OFFSET + remembered)
	return Vector2i(variant, terrain)


## Legacy shape of the old single-row atlas: the flat id equals the row index.
func _atlas_for(world_tile: Vector2i, terrain: int) -> int:
	var cell: Vector2i = _atlas_cell(world_tile, terrain)
	return cell.y if cell.x >= 0 else -1


func _set_world_tile(world_tile: Vector2i, terrain: int) -> int:
	var cell: Vector2i = _atlas_cell(world_tile, terrain)
	if cell.x < 0:
		erase_cell(world_tile)
	else:
		set_cell(world_tile, 0, cell, 0)
	return cell.y


func apply_chunk(data: Object) -> int:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var size: int = CoordsScript.CHUNK_SIZE
	var ops: int = 0
	var mask := PackedByteArray()
	var known := 0
	var stride := size + 2
	# Ordinary fog can prove there is no visible or remembered cell in this
	# chunk. Providers, previews and mixed chunks keep per-tile authority.
	var wholly_unexplored: bool = _fog_state != null \
		and _fog_state.has_method("can_skip_unobserved_chunk") \
		and bool(_fog_state.call("can_skip_unobserved_chunk", data.coord))
	if _paint != null:
		mask.resize(stride * stride)
	for ly in size:
		for lx in size:
			var world_tile := Vector2i(origin.x + lx, origin.y + ly)
			var terrain: int = data.get_tile(Vector2i(lx, ly))
			var row: int
			if wholly_unexplored and terrain >= 0 and terrain < TERRAIN_COUNT:
				row = UNEXPLORED_ROW
				set_cell(world_tile, 0, Vector2i(0, row), 0)
			else:
				row = _set_world_tile(world_tile, terrain)
			if _paint != null and row >= 0 and row != UNEXPLORED_ROW:
				mask[(ly + 1) * stride + lx + 1] = row + 1
				known += 1
			ops += 1
	if _paint != null:
		_paint.replace_chunk(data.coord, mask, known)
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
	var whole := count == total
	for i in count:
		var idx: int = next_index + i
		var tile := Vector2i(origin.x + idx % size, origin.y + int(idx / size))
		erase_cell(tile)
		if _paint != null and not whole:
			_paint.write(tile, -1)
	if _paint != null and whole:
		_paint.replace_chunk(state.coord, PackedByteArray(), 0)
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


## A session change discards pending erases as well as pending paints. Clear
## the rendered layer itself, not just the streamer's current resident set.
func reset_view() -> void:
	_erased_ops += get_used_cells().size()
	clear()
	_active_data.clear()
	if _paint != null:
		_paint.reset_view()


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
		var row := _set_world_tile(tile, (data_v as Object).get_tile(local))
		if _paint != null:
			_paint.write(tile, row)
		ops += 1
	_refreshed_ops += ops
	return ops


func ops_since_start() -> Dictionary:
	return {"applied": _applied_ops, "erased": _erased_ops, "refreshed": _refreshed_ops}


## Read-only inspection of what is actually painted in the TileMap.
## Used by regression tests to distinguish normal / dim / black tiles.
## The returned value is the legacy flat id, which is the atlas *row*: 0-5 for
## terrain, 6 for unexplored and 7-12 for dimmed memory.
func rendered_atlas(world_tile: Vector2i) -> int:
	var coords: Vector2i = get_cell_atlas_coords(world_tile)
	if coords.x < 0 or coords.y < 0:
		return -1
	return coords.y


## Raw atlas cell (variant_x, row_y), or (-1, -1) for an empty cell.
func rendered_atlas_coords(world_tile: Vector2i) -> Vector2i:
	var coords: Vector2i = get_cell_atlas_coords(world_tile)
	if coords.x < 0 or coords.y < 0:
		return Vector2i(-1, -1)
	return coords


func rendered_variant(world_tile: Vector2i) -> int:
	return rendered_atlas_coords(world_tile).x


## True when the layer paints real preproduction art instead of palette colours.
func uses_real_art() -> bool:
	if tile_set == null or tile_set.get_source_count() == 0:
		return false
	var source := tile_set.get_source(0) as TileSetAtlasSource
	if source == null or source.texture == null:
		return false
	return source.texture.resource_path == TERRAIN_ATLAS_PATH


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
