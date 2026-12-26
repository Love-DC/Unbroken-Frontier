class_name TreeView
extends "res://scripts/world/foliage_layer.gd"

## Issue #34-A tree overlay. ONE TileMapLayer draws all trees from ChunkData;
## the painted material shares the fallback atlas indices and needs no per-tree nodes.
##
## Only VISIBLE tiles are painted. Trees are not part of the persisted fog
## memory yet, so showing a remembered tree would invent information the save
## does not actually hold.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const TreeTypesScript = preload("res://scripts/world/tree_types.gd")

const TILE: int = 16
const KIND_NONE: int = 0
const KIND_MATURE: int = TreeTypesScript.VISUAL_MATURE
const KIND_STUMP: int = TreeTypesScript.VISUAL_STUMP
const KIND_SEEDLING: int = TreeTypesScript.VISUAL_SEEDLING
const KIND_YOUNG: int = TreeTypesScript.VISUAL_YOUNG
const ATLAS_COLUMNS: int = 5

@export var painted_trees := false

var _fog_state: Object = null
var _active_data: Dictionary = {}
var _drawn: Dictionary[Vector2i, int] = {}
var _set_ops: int = 0
var _erased_ops: int = 0


func _ready() -> void:
	_build_tileset()


func set_fog_state(state: Object) -> void:
	_fog_state = state


func _build_tileset() -> void:
	var img := Image.create(TILE * ATLAS_COLUMNS, TILE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	_paint_tree(img, TILE, true)
	_paint_tree(img, TILE * KIND_STUMP, false)
	# Both fallback silhouettes and the painted shader use the same stage
	# indices. Scale around the root rather than moving the tree's cell.
	_paint_scaled_tree(img, KIND_SEEDLING, 6)
	_paint_scaled_tree(img, KIND_YOUNG, 11)
	var tex := ImageTexture.create_from_image(img)
	var source := TileSetAtlasSource.new()
	source.texture = tex
	if painted_trees:
		source.use_texture_padding = false
		var paint := ShaderMaterial.new()
		paint.shader = preload("res://assets/art/trees/woodland.gdshader")
		paint.set_shader_parameter("woodland", preload("res://assets/art/trees/woodland.png"))
		material = paint
	for i in ATLAS_COLUMNS:
		source.create_tile(Vector2i(i, 0))
	var ts := TileSet.new()
	ts.add_source(source, 0)
	tile_set = ts


func _paint_tree(img: Image, ox: int, mature: bool) -> void:
	var trunk := Color(0.38, 0.24, 0.12)
	var leaf := Color(0.16, 0.42, 0.21)
	var edge := Color(0.07, 0.16, 0.08)
	if mature:
		for y in range(4, 14):
			for x in range(7, 10):
				img.set_pixel(ox + x, y, trunk)
		for y in range(1, 9):
			for x in range(2, 14):
				var dx: float = float(x - 8) / 1.25
				var dy: float = float(y - 5) / 1.05
				if dx * dx + dy * dy > 25.0:
					continue
				var c: Color = edge if dx * dx + dy * dy > 20.0 else leaf
				if x < 7 and y < 5:
					c = c.lightened(0.16)
				img.set_pixel(ox + x, y, c)
	else:
		for y in range(10, 14):
			for x in range(6, 10):
				img.set_pixel(ox + x, y, trunk)
		for y in range(8, 11):
			for x in range(5, 11):
				img.set_pixel(ox + x, y, trunk.lightened(0.14))


func _paint_scaled_tree(img: Image, kind: int, size: int) -> void:
	var scaled := img.get_region(Rect2i(TILE * KIND_MATURE, 0, TILE, TILE))
	scaled.resize(size, size, Image.INTERPOLATE_NEAREST)
	var offset := Vector2i(kind * TILE + roundi((TILE - size) * 0.5),
		14 - roundi(14.0 * size / TILE))
	img.blit_rect(scaled, Rect2i(0, 0, size, size), offset)


func _desired_kind(world_tile: Vector2i) -> int:
	if _occupied_cells.has(world_tile):
		return -1
	if _fog_state == null or int(_fog_state.call("get_state", world_tile)) != 2:
		return -1
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var data_v: Variant = _active_data.get(CoordsScript.chunk_key(chunk), null)
	if data_v == null:
		return -1
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	if int((data_v as Object).call("get_tree_id", local)) == TreeTypesScript.TREE_NONE:
		return -1
	return TreeTypesScript.visual_stage(int((data_v as Object).call("get_tree_growth", local)))


func _paint(world_tile: Vector2i, kind: int) -> void:
	# Use the TileMap cell itself as the key; hidden cells are the hot path.
	if kind < 0:
		if _drawn.erase(world_tile):
			erase_cell(world_tile)
			_erased_ops += 1
		return
	if int(_drawn.get(world_tile, -1)) == kind:
		return
	set_cell(world_tile, 0, Vector2i(kind, 0), 0)
	_drawn[world_tile] = kind
	_set_ops += 1


func apply_chunk(data: Object) -> int:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var before: int = _set_ops + _erased_ops
	_active_data[str(data.key)] = data
	var size: int = CoordsScript.CHUNK_SIZE
	if data is ChunkDataScript:
		var ids: PackedInt64Array = data.tree_id
		var growth: PackedByteArray = data.tree_growth
		if ids.size() == size * size and growth.size() == ids.size():
			for y in size:
				for x in size:
					var i: int = y * size + x
					var tile := origin + Vector2i(x, y)
					# Empty tree slots have no visual under any fog rule. The
					# paint helper still removes a previously drawn tree here.
					var kind := -1
					if ids[i] != TreeTypesScript.TREE_NONE and not _occupied_cells.has(tile) \
							and _fog_state != null and int(_fog_state.call("get_state", tile)) == 2:
						kind = TreeTypesScript.visual_stage(growth[i])
					_paint(tile, kind)
			return (_set_ops + _erased_ops) - before
	# Keep the accessor path for lightweight preview/test chunk providers.
	for ly in size:
		for lx in size:
			var world_tile := Vector2i(origin.x + lx, origin.y + ly)
			_paint(world_tile, _desired_kind(world_tile))
	return (_set_ops + _erased_ops) - before


func erase_chunk(data: Object) -> void:
	_active_data.erase(str(data.key))
	# A fully hidden chunk often has nothing drawn. Consult the painted cells
	# rather than probing every cell in the chunk when the layer is sparse.
	# Keep the local scan for a busy view, where it is cheaper to stay bounded
	# to this chunk. Compare real chunk coordinates, including negative edges.
	if _drawn.size() < (CoordsScript.CHUNK_SIZE * CoordsScript.CHUNK_SIZE) / 4:
		var coord: Vector2i = data.coord
		for tile: Vector2i in _drawn.keys():
			if CoordsScript.world_to_chunk(tile) == coord:
				_paint(tile, -1)
		return
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	for ly in CoordsScript.CHUNK_SIZE:
		for lx in CoordsScript.CHUNK_SIZE:
			var world_tile := Vector2i(origin.x + lx, origin.y + ly)
			_paint(world_tile, -1)


func refresh_tile(world_tile: Vector2i) -> void:
	_paint(world_tile, _desired_kind(world_tile))


## Repaint only the cells whose fog state changed (called by FogController).
##
## Without this, a tree that came into sight was only painted if the whole chunk
## happened to be re-applied afterwards: walking into an already-resident forest
## left the ground bare, which is the "chop a tree I cannot see" bug.
func refresh_tiles(tiles: Array) -> int:
	var before: int = _set_ops + _erased_ops
	for tile_v in tiles:
		_paint(tile_v, _desired_kind(tile_v))
	return (_set_ops + _erased_ops) - before


func reset_view() -> void:
	for tile: Vector2i in _drawn:
		erase_cell(tile)
		_erased_ops += 1
	_drawn.clear()
	_active_data.clear()


func rendered_tree_kind(world_tile: Vector2i) -> int:
	return int(_drawn.get(world_tile, -1))


func ops_since_start() -> Dictionary:
	return {"set": _set_ops, "erased": _erased_ops}
