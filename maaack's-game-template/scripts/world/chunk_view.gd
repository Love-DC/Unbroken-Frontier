class_name ChunkView
extends TileMapLayer

## One shared TileMapLayer renders every active chunk.
## All set_cell/erase_cell calls happen on the main thread.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")

const TERRAIN_COLORS: Array[Color] = [
	Color(0.10, 0.30, 0.55), # ocean
	Color(0.85, 0.78, 0.45), # beach
	Color(0.25, 0.60, 0.25), # grass
	Color(0.10, 0.40, 0.18), # forest
	Color(0.50, 0.50, 0.52), # stone
	Color(0.92, 0.94, 0.98), # snow
]

var _applied_ops: int = 0
var _erased_ops: int = 0

func _ready() -> void:
	_build_placeholder_tileset()

func _build_placeholder_tileset() -> void:
	var tile_size: int = CoordsScript.TILE_SIZE
	var img := Image.create(tile_size * TERRAIN_COLORS.size(), tile_size, false, Image.FORMAT_RGBA8)
	for i in TERRAIN_COLORS.size():
		img.fill_rect(Rect2i(i * tile_size, 0, tile_size, tile_size), TERRAIN_COLORS[i])
	var tex := ImageTexture.create_from_image(img)
	var source := TileSetAtlasSource.new()
	source.texture = tex
	for i in TERRAIN_COLORS.size():
		source.create_tile(Vector2i(i, 0))
	var ts := TileSet.new()
	ts.add_source(source, 0)
	tile_set = ts

func apply_chunk(data: Object) -> int:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var size: int = CoordsScript.CHUNK_SIZE
	var ops: int = 0
	for ly in size:
		for lx in size:
			var terrain: int = data.get_tile(Vector2i(lx, ly))
			if terrain < 0 or terrain >= TERRAIN_COLORS.size():
				continue
			set_cell(Vector2i(origin.x + lx, origin.y + ly), 0, Vector2i(terrain, 0), 0)
			ops += 1
	_applied_ops += ops
	return ops

func erase_chunk(data: Object) -> int:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var size: int = CoordsScript.CHUNK_SIZE
	var ops: int = 0
	for ly in size:
		for lx in size:
			erase_cell(Vector2i(origin.x + lx, origin.y + ly))
			ops += 1
	_erased_ops += ops
	return ops

func ops_since_start() -> Dictionary:
	return {"applied": _applied_ops, "erased": _erased_ops}
