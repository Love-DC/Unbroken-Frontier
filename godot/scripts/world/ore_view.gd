class_name OreView
extends TileMapLayer

## MVP-02B surface resource overlay.
##
## A dedicated TileMapLayer above the terrain layer. It owns its own tileset, so
## it cannot shift the terrain atlas indices 0..5 / unexplored 6 / dim 7..12.
##
## Visibility follows the same three fog states as the terrain view:
##   UNEXPLORED -> nothing drawn, so ore cannot leak through the overlay;
##   VISIBLE    -> live values from the active ChunkData (nothing when the chunk
##                 is not active yet, instead of showing stale data as current);
##   EXPLORED   -> only the remembered values stored in ExplorationState, drawn
##                 dimmed. This layer never reads ChunkData for a hidden tile.
##
## Ore and ground piles have independent identities, so a depleted cell keeps
## showing its pile after the vein disappears.

const ChunkDataModel = preload("res://scripts/world/chunk_data.gd")
const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")

const TILE: int = 16

const KIND_NONE: int = 0
const KIND_IRON_VEIN: int = 1
const KIND_COPPER_VEIN: int = 2
const KIND_IRON_PILE: int = 3
const KIND_COPPER_PILE: int = 4
const KIND_IRON_BOTH: int = 5
const KIND_COPPER_BOTH: int = 6
const KIND_COUNT: int = 7
const DIM_OFFSET: int = 7

const IRON_COLOR := Color(0.72, 0.76, 0.82)
const COPPER_COLOR := Color(0.88, 0.52, 0.26)
const IRON_PILE_COLOR := Color(0.52, 0.55, 0.60)
const COPPER_PILE_COLOR := Color(0.66, 0.36, 0.18)
const DIM_FACTOR: float = 0.34

@export var painted_ore := false
const COLUMNS := KIND_COUNT * 2

var _fog_state: Object = null
var _active_data: Dictionary = {}
## world tile key -> atlas index currently painted (only non-empty entries).
var _drawn: Dictionary[Vector2i, int] = {}
var _set_ops: int = 0
var _erased_ops: int = 0


func _ready() -> void:
	_build_tileset()


func set_fog_state(state: Object) -> void:
	_fog_state = state


func _build_tileset() -> void:
	var columns := COLUMNS
	var img := Image.create(TILE * columns, TILE * (2 if painted_ore else 1), false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for kind in KIND_COUNT:
		_draw_kind(img, kind, false, kind)
		_draw_kind(img, kind, true, kind + DIM_OFFSET)
	var tex := ImageTexture.create_from_image(img)
	var source := TileSetAtlasSource.new()
	source.texture = tex
	if painted_ore:
		# Second row means the loose pile differs from the vein. Preserve
		# existing atlas columns for inspection, dim memory and saved games.
		source.use_texture_padding = false
		var paint := ShaderMaterial.new()
		paint.shader = preload("res://assets/art/ore/painted_ore.gdshader")
		paint.set_shader_parameter("ore", preload("res://assets/art/ore/frontier_ore.png"))
		paint.set_shader_parameter("dim_factor", DIM_FACTOR)
		material = paint
	for i in columns:
		source.create_tile(Vector2i(i, 0))
		if painted_ore and i % KIND_COUNT >= KIND_IRON_BOTH:
			source.create_tile(Vector2i(i, 1))
	var ts := TileSet.new()
	ts.add_source(source, 0)
	tile_set = ts


func _draw_kind(img: Image, kind: int, dim: bool, column: int) -> void:
	if kind == KIND_NONE:
		return
	var draws_vein: bool = kind == KIND_IRON_VEIN or kind == KIND_COPPER_VEIN \
		or kind == KIND_IRON_BOTH or kind == KIND_COPPER_BOTH
	var draws_pile: bool = kind == KIND_IRON_PILE or kind == KIND_COPPER_PILE \
		or kind == KIND_IRON_BOTH or kind == KIND_COPPER_BOTH
	var is_copper: bool = kind == KIND_COPPER_VEIN or kind == KIND_COPPER_PILE \
		or kind == KIND_COPPER_BOTH
	if draws_vein:
		var color: Color = COPPER_COLOR if is_copper else IRON_COLOR
		_paint_diamond(img, column * TILE, 0, color, dim, 6)
	if draws_pile:
		var pile_color: Color = COPPER_PILE_COLOR if is_copper else IRON_PILE_COLOR
		_paint_pile(img, column * TILE, 0, pile_color, dim)


func _apply_dim(c: Color, dim: bool) -> Color:
	if not dim:
		return c
	return Color(c.r * DIM_FACTOR, c.g * DIM_FACTOR, c.b * DIM_FACTOR, 1.0)


func _paint_diamond(img: Image, ox: int, oy: int, color: Color, dim: bool, radius: int) -> void:
	var body: Color = _apply_dim(color, dim)
	var edge: Color = _apply_dim(color.darkened(0.45), dim)
	for y in TILE:
		for x in TILE:
			var d: int = absi(x - 7) + absi(y - 7)
			if d > radius:
				continue
			img.set_pixel(ox + x, oy + y, edge if d >= radius - 1 else body)


func _paint_pile(img: Image, ox: int, oy: int, color: Color, dim: bool) -> void:
	var body: Color = _apply_dim(color, dim)
	var edge: Color = _apply_dim(color.darkened(0.45), dim)
	for y in range(9, 14):
		for x in range(9, 14):
			if x == 9 or y == 13 or x == 13:
				img.set_pixel(ox + x, oy + y, edge)
			else:
				img.set_pixel(ox + x, oy + y, body)
	for y in range(7, 9):
		for x in range(10, 13):
			img.set_pixel(ox + x, oy + y, body)


func _atlas_for(ore_id: int, remaining: int, ground_id: int, ground_count: int, dim: bool) -> int:
	var has_vein: bool = ore_id != SurfaceOreScript.ORE_NONE and remaining > 0
	var has_pile: bool = ground_id != SurfaceOreScript.ORE_NONE and ground_count > 0
	var kind: int = KIND_NONE
	if has_vein and has_pile:
		kind = KIND_IRON_BOTH if ore_id == SurfaceOreScript.ORE_IRON else KIND_COPPER_BOTH
	elif has_vein:
		kind = KIND_IRON_VEIN if ore_id == SurfaceOreScript.ORE_IRON else KIND_COPPER_VEIN
	elif has_pile:
		kind = KIND_IRON_PILE if ground_id == SurfaceOreScript.ORE_IRON else KIND_COPPER_PILE
	if kind == KIND_NONE:
		return -1
	var mixed := painted_ore and has_vein and has_pile and ore_id != ground_id
	return kind + (DIM_OFFSET if dim else 0) + (COLUMNS if mixed else 0)


## Desired atlas for one world tile, or -1 for "nothing".
func _desired_atlas(world_tile: Vector2i) -> int:
	if _fog_state == null:
		return -1
	var state: int = int(_fog_state.call("get_state", world_tile))
	if state == 0: # UNEXPLORED: never draw
		return -1
	if state == 1: # EXPLORED: memory only
		return _remembered_atlas(world_tile)
	# VISIBLE: live data only. A not-yet-active chunk draws nothing rather than
	# presenting a remembered value as the current truth.
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var data_v: Variant = _active_data.get(CoordsScript.chunk_key(chunk), null)
	if data_v == null:
		return -1
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var data: Object = data_v as Object
	var ore_id: int = int(data.call("get_surface_ore_id", local))
	var ground_id: int = int(data.call("get_ground_ore_id", local))
	# An absent resource ID cannot affect the atlas regardless of its count.
	var remaining: int = int(data.call("get_surface_ore_remaining", local)) if ore_id != SurfaceOreScript.ORE_NONE else 0
	var ground_count: int = int(data.call("get_ground_ore_count", local)) if ground_id != SurfaceOreScript.ORE_NONE else 0
	return _atlas_for(ore_id, remaining, ground_id, ground_count, false)


func _remembered_atlas(world_tile: Vector2i) -> int:
	var mem: Dictionary = _fog_state.call("get_remembered_ore", world_tile)
	return _atlas_for(int(mem.get("ore_id", 0)), int(mem.get("ore_remaining", 0)),
		int(mem.get("ground_id", 0)), int(mem.get("ground_count", 0)), true)


func _paint(world_tile: Vector2i, atlas: int) -> void:
	# Use the TileMap cell itself as the key; hidden cells are the hot path.
	if atlas < 0:
		if _drawn.erase(world_tile):
			erase_cell(world_tile)
			_erased_ops += 1
		return
	if int(_drawn.get(world_tile, -1)) == atlas:
		return
	set_cell(world_tile, 0, Vector2i(atlas % COLUMNS, atlas / COLUMNS), 0)
	_drawn[world_tile] = atlas
	_set_ops += 1


func apply_chunk(data: Object) -> int:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var size: int = CoordsScript.CHUNK_SIZE
	_active_data[str(data.key)] = data
	var before: int = _set_ops + _erased_ops
	if _fog_state == null or (_fog_state.has_method("can_skip_unobserved_chunk") \
			and bool(_fog_state.call("can_skip_unobserved_chunk", data.coord))):
		# No ore or piles are visible or remembered here. Preserve the actual
		# old-paint erase on a reapply (e.g. exploration replaced on load).
		if not _drawn.is_empty():
			for y in size:
				for x in size:
					_paint(origin + Vector2i(x, y), -1)
		return (_set_ops + _erased_ops) - before
	if data is ChunkDataModel:
		var veins: PackedByteArray = data.surface_ore_ids
		var remaining: PackedByteArray = data.surface_ore_remaining
		# Exactly the same compatibility projection as the public ore
		# getters; authoritative ground stacks still own inventory.
		var piles: PackedByteArray = data.ground_ore_ids
		var counts: PackedByteArray = data.ground_ore_counts
		var cells := size * size
		if veins.size() == cells and remaining.size() == cells and piles.size() == cells and counts.size() == cells:
			for y in size:
				for x in size:
					var world_tile := origin + Vector2i(x, y)
					var state: int = int(_fog_state.call("get_state", world_tile))
					var atlas := -1
					if state == 1:
						atlas = _remembered_atlas(world_tile)
					elif state != 0:
						var i: int = y * size + x
						if veins[i] != SurfaceOreScript.ORE_NONE or piles[i] != SurfaceOreScript.ORE_NONE:
							atlas = _atlas_for(veins[i], remaining[i], piles[i], counts[i], false)
					_paint(world_tile, atlas)
			return (_set_ops + _erased_ops) - before
	# Preserve the accessor path for lightweight custom preview/probe data.
	for ly in size:
		for lx in size:
			var world_tile := Vector2i(origin.x + lx, origin.y + ly)
			_paint(world_tile, _desired_atlas(world_tile))
	return (_set_ops + _erased_ops) - before


## Repaint only the cells whose fog state changed (called by FogController).
func refresh_tiles(tiles: Array) -> int:
	var before: int = _set_ops + _erased_ops
	for tile_v in tiles:
		_paint(tile_v, _desired_atlas(tile_v))
	return (_set_ops + _erased_ops) - before


## Repaint one tile after its ChunkData changed underneath (mining).
func refresh_tile(world_tile: Vector2i) -> void:
	_paint(world_tile, _desired_atlas(world_tile))


## Remove every cell this layer painted for the chunk.
func erase_chunk(data: Object) -> int:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var size: int = CoordsScript.CHUNK_SIZE
	_active_data.erase(str(data.key))
	var before: int = _set_ops + _erased_ops
	for ly in size:
		for lx in size:
			_paint(Vector2i(origin.x + lx, origin.y + ly), -1)
	return (_set_ops + _erased_ops) - before


## Drop remembered piles as well as live ore before a different slot paints.
func reset_view() -> void:
	_erased_ops += _drawn.size()
	clear()
	_drawn.clear()
	_active_data.clear()


## Read-only inspection used by regression tests: what is actually painted.
func rendered_ore_atlas(world_tile: Vector2i) -> int:
	var coords: Vector2i = get_cell_atlas_coords(world_tile)
	if coords.x < 0 or coords.y < 0:
		return -1
	return coords.x


func ore_kind(atlas: int) -> String:
	if atlas < 0:
		return "none"
	var dim: bool = atlas >= DIM_OFFSET
	var kind: int = atlas - DIM_OFFSET if dim else atlas
	var prefix: String = "dim_" if dim else ""
	match kind:
		KIND_IRON_VEIN:
			return prefix + "iron_vein"
		KIND_COPPER_VEIN:
			return prefix + "copper_vein"
		KIND_IRON_PILE:
			return prefix + "iron_pile"
		KIND_COPPER_PILE:
			return prefix + "copper_pile"
		KIND_IRON_BOTH:
			return prefix + "iron_both"
		KIND_COPPER_BOTH:
			return prefix + "copper_both"
	return "none"


func ops_since_start() -> Dictionary:
	return {"ore_set": _set_ops, "ore_erased": _erased_ops, "drawn_cells": _drawn.size()}
