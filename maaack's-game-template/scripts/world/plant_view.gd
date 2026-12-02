class_name PlantView
extends TileMapLayer

## Issue #21 plant overlay.
##
## A dedicated TileMapLayer above the ore layer, with its own atlas, so terrain
## indices (0..5 + fog) and ore indices never move. It draws the plant layer and
## the corruption marker, because "corrupted ground has no plants" is only
## readable to the player if both are visible at once.
##
## Visibility follows the same three fog states as the other layers:
##   UNEXPLORED -> nothing is drawn at all;
##   VISIBLE    -> live values from the active ChunkData;
##   EXPLORED   -> the last *observed* values, dimmed. This layer never reads a
##                 hidden chunk, so a plant cannot leak through the fog after the
##                 colonist walks away.
##
## The explored memory is view-local on purpose: it is a record of what the player
## was last shown, not a second copy of world state, and it is never written from
## a chunk that is not currently visible. Persisting it belongs with the fog
## memory channel (SDD-05), which this slice does not touch.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const TypesScript = preload("res://scripts/world/plant_types.gd")

const TILE: int = 16

const KIND_NONE: int = 0
const KIND_GRASS_YOUNG: int = 1
const KIND_GRASS_MATURE: int = 2
const KIND_SHRUB_YOUNG: int = 3
const KIND_SHRUB_MATURE: int = 4
const KIND_TREE_YOUNG: int = 5
const KIND_TREE_MATURE: int = 6
const KIND_CORRUPTED: int = 7
const KIND_COUNT: int = 8
## Dim atlases start after the last normal kind. Using KIND_COUNT (not
## KIND_CORRUPTED) keeps "corrupted" distinguishable from "dim grass": the two
## ranges must not overlap, or a normal atlas would be read back as "none".
const DIM_OFFSET: int = KIND_COUNT
const ATLAS_COLUMNS: int = DIM_OFFSET + KIND_COUNT

const DIM_FACTOR: float = 0.34
const CORRUPT_COLOR := Color(0.30, 0.10, 0.28)
## A one pixel silhouette around shrub and tree sprites. Without it a plant of
## the same hue as the ground it stands on is invisible at play zoom.
const OUTLINE_COLOR := Color(0.09, 0.14, 0.08)

var _fog_state: Object = null
var _active_data: Dictionary = {}
## world tile key -> atlas index currently painted (only non-empty entries).
var _drawn: Dictionary = {}
## world tile key -> {"species", "mature", "corrupt"} as last observed while the
## tile was VISIBLE. Read-only for EXPLORED tiles.
var _memory: Dictionary = {}
var _set_ops: int = 0
var _erased_ops: int = 0


func _ready() -> void:
	_build_tileset()


func set_fog_state(state: Object) -> void:
	_fog_state = state


func _build_tileset() -> void:
	var img := Image.create(TILE * ATLAS_COLUMNS, TILE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for kind in range(1, KIND_COUNT):
		_draw_kind(img, kind, false, kind)
		_draw_kind(img, kind, true, kind + DIM_OFFSET)
	var tex := ImageTexture.create_from_image(img)
	var source := TileSetAtlasSource.new()
	source.texture = tex
	for i in ATLAS_COLUMNS:
		source.create_tile(Vector2i(i, 0))
	var ts := TileSet.new()
	ts.add_source(source, 0)
	tile_set = ts


func _draw_kind(img: Image, kind: int, dim: bool, column: int) -> void:
	var ox: int = column * TILE
	match kind:
		KIND_GRASS_YOUNG:
			_paint_blades(img, ox, TypesScript.color_for(TypesScript.GRASS), dim, 2, 4)
		KIND_GRASS_MATURE:
			_paint_blades(img, ox, TypesScript.color_for(TypesScript.GRASS), dim, 4, 7)
		KIND_SHRUB_YOUNG:
			_paint_blob(img, ox, TypesScript.color_for(TypesScript.SHRUB), dim, 3, 11)
		KIND_SHRUB_MATURE:
			_paint_blob(img, ox, TypesScript.color_for(TypesScript.SHRUB), dim, 5, 10)
		KIND_TREE_YOUNG:
			_paint_tree(img, ox, TypesScript.color_for(TypesScript.TREE), dim, 3)
		KIND_TREE_MATURE:
			_paint_tree(img, ox, TypesScript.color_for(TypesScript.TREE), dim, 6)
		KIND_CORRUPTED:
			_paint_corrupted(img, ox, dim)


func _apply_dim(c: Color, dim: bool) -> Color:
	if not dim:
		return c
	return Color(c.r * DIM_FACTOR, c.g * DIM_FACTOR, c.b * DIM_FACTOR, 1.0)


## Grass: vertical blades rising from the bottom edge, so a young patch is a
## couple of short shoots and a mature one a full tuft.
func _paint_blades(img: Image, ox: int, color: Color, dim: bool, count: int, height: int) -> void:
	var body: Color = _apply_dim(color, dim)
	var edge: Color = _apply_dim(color.darkened(0.35), dim)
	var xs: Array[int] = [4, 8, 12, 6, 10, 2, 14]
	for i in count:
		var x: int = xs[i % xs.size()]
		var top: int = 15 - height - (i % 3)
		for y in range(top, 16):
			img.set_pixel(ox + x, y, edge if y == top else body)


## Shrub: a dome sitting on the ground line.
func _paint_blob(img: Image, ox: int, color: Color, dim: bool, radius: int, base_y: int) -> void:
	var body: Color = _apply_dim(color, dim)
	var edge: Color = _apply_dim(color.darkened(0.4), dim)
	var outline: Color = _apply_dim(OUTLINE_COLOR, dim)
	for y in range(base_y - radius - 1, base_y + 2):
		for x in range(7 - radius, 9 + radius):
			if x < 0 or x >= TILE or y < 0 or y >= TILE:
				continue
			var dx: float = float(x - 8)
			var dy: float = float(y - base_y) / 1.35
			var d: float = sqrt(dx * dx + dy * dy)
			if d > float(radius) + 1.0:
				continue
			if d > float(radius):
				img.set_pixel(ox + x, y, outline)
			else:
				img.set_pixel(ox + x, y, edge if d > float(radius) - 1.2 else body)


## Tree: trunk plus a canopy disc above it.
func _paint_tree(img: Image, ox: int, color: Color, dim: bool, radius: int) -> void:
	var trunk: Color = _apply_dim(Color(0.34, 0.24, 0.16), dim)
	var trunk_edge: Color = _apply_dim(Color(0.16, 0.11, 0.07), dim)
	var canopy: Color = _apply_dim(color, dim)
	var edge: Color = _apply_dim(color.darkened(0.4), dim)
	var outline: Color = _apply_dim(OUTLINE_COLOR, dim)
	for y in range(11, 16):
		img.set_pixel(ox + 6, y, trunk_edge)
		img.set_pixel(ox + 7, y, trunk)
		img.set_pixel(ox + 8, y, trunk)
		img.set_pixel(ox + 9, y, trunk_edge)
	var cy: int = 9
	for y in range(cy - radius - 1, cy + radius + 2):
		for x in range(6 - radius, 10 + radius):
			if x < 0 or x >= TILE or y < 0 or y >= TILE:
				continue
			var dx: float = float(x - 7.5)
			var dy: float = float(y - cy) * 1.15
			var d: float = sqrt(dx * dx + dy * dy)
			if d > float(radius) + 1.0:
				continue
			if d > float(radius):
				img.set_pixel(ox + x, y, outline)
			else:
				img.set_pixel(ox + x, y, edge if d > float(radius) - 1.4 else canopy)


## Corrupted ground: dark speckled earth. Drawn under nothing -- a corrupted cell
## has no plant sprite, which is exactly the rule.
func _paint_corrupted(img: Image, ox: int, dim: bool) -> void:
	var base: Color = _apply_dim(CORRUPT_COLOR, dim)
	var speck: Color = _apply_dim(CORRUPT_COLOR.lightened(0.22), dim)
	for y in TILE:
		for x in TILE:
			if y < 4:
				continue
			var checker: bool = ((x / 3) + (y / 3)) % 2 == 0
			if not checker:
				continue
			if (x + y) % 5 == 0:
				continue
			img.set_pixel(ox + x, y, speck if (x + y) % 2 == 0 else base)


func _atlas_for(species: int, mature: bool, corrupted: bool, dim: bool) -> int:
	var kind: int = KIND_NONE
	if corrupted:
		kind = KIND_CORRUPTED
	elif species != TypesScript.NONE:
		match species:
			TypesScript.GRASS:
				kind = KIND_GRASS_MATURE if mature else KIND_GRASS_YOUNG
			TypesScript.SHRUB:
				kind = KIND_SHRUB_MATURE if mature else KIND_SHRUB_YOUNG
			TypesScript.TREE:
				kind = KIND_TREE_MATURE if mature else KIND_TREE_YOUNG
	if kind == KIND_NONE:
		return -1
	return kind + (DIM_OFFSET if dim else 0)


## Desired atlas for one world tile, or -1 for "nothing".
func _desired_atlas(world_tile: Vector2i) -> int:
	if _fog_state == null:
		return -1
	var state: int = int(_fog_state.call("get_state", world_tile))
	if state == 0: # UNEXPLORED: never draw
		return -1
	var tile_key: String = CoordsScript.chunk_key(world_tile)
	if state == 1: # EXPLORED: last observation only
		var remembered: Variant = _memory.get(tile_key, null)
		if remembered == null:
			return -1
		var mem: Dictionary = remembered as Dictionary
		return _atlas_for(int(mem.get("species", 0)), bool(mem.get("mature", false)),
			bool(mem.get("corrupt", false)), true)
	# VISIBLE: live data only. A chunk that is not active draws nothing rather
	# than presenting a remembered value as the current truth.
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var data_v: Variant = _active_data.get(CoordsScript.chunk_key(chunk), null)
	if data_v == null:
		return -1
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var species: int = int((data_v as Object).call("get_plant_type", local))
	var corrupted: bool = bool((data_v as Object).call("is_corrupted", local))
	var mature: bool = bool((data_v as Object).call("is_plant_mature", local))
	_memory[tile_key] = {"species": species, "mature": mature, "corrupt": corrupted}
	return _atlas_for(species, mature, corrupted, false)


func _paint(world_tile: Vector2i, atlas: int) -> void:
	var k: String = CoordsScript.chunk_key(world_tile)
	if atlas < 0:
		if _drawn.has(k):
			erase_cell(world_tile)
			_drawn.erase(k)
			_erased_ops += 1
		return
	if int(_drawn.get(k, -1)) == atlas:
		return
	set_cell(world_tile, 0, Vector2i(atlas, 0), 0)
	_drawn[k] = atlas
	_set_ops += 1


func apply_chunk(data: Object) -> int:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var size: int = CoordsScript.CHUNK_SIZE
	_active_data[str(data.key)] = data
	var before: int = _set_ops + _erased_ops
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


## Repaint one tile after its ChunkData changed underneath (harvest, uproot,
## corruption, a seedling becoming mature).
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


## Read-only inspection used by regression tests: what is actually painted.
func rendered_plant_atlas(world_tile: Vector2i) -> int:
	var coords: Vector2i = get_cell_atlas_coords(world_tile)
	if coords.x < 0 or coords.y < 0:
		return -1
	return coords.x


func plant_kind(atlas: int) -> String:
	if atlas < 0:
		return "none"
	var dim: bool = atlas >= DIM_OFFSET
	var kind: int = atlas - DIM_OFFSET if dim else atlas
	var prefix: String = "dim_" if dim else ""
	match kind:
		KIND_GRASS_YOUNG:
			return prefix + "grass_young"
		KIND_GRASS_MATURE:
			return prefix + "grass_mature"
		KIND_SHRUB_YOUNG:
			return prefix + "shrub_young"
		KIND_SHRUB_MATURE:
			return prefix + "shrub_mature"
		KIND_TREE_YOUNG:
			return prefix + "tree_young"
		KIND_TREE_MATURE:
			return prefix + "tree_mature"
		KIND_CORRUPTED:
			return prefix + "corrupted"
	return "none"


func memory_count() -> int:
	return _memory.size()


func ops_since_start() -> Dictionary:
	return {"plant_set": _set_ops, "plant_erased": _erased_ops, "plant_drawn_cells": _drawn.size()}
