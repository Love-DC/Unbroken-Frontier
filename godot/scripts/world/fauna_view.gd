class_name FaunaView
extends TileMapLayer

## Issue #82 wild fauna overlay.
##
## A dedicated TileMapLayer above the plant/tree layers with its own atlas, so no
## existing index moves. It draws the ONE thing the player may know about animals
## per tile: whether an individual is standing there, and roughly what it is.
##
## Visibility follows the same three fog states as every other layer, and the rule
## matters more here than anywhere else because a herd MOVES:
##   UNEXPLORED -> nothing is drawn at all;
##   VISIBLE    -> the live individual from the active ChunkData;
##   EXPLORED   -> the last *observed* individual, dimmed. This layer never reads a
##                 hidden chunk, so a wandering animal cannot leak its current
##                 position through the fog.
##
## The explored memory is NOT stored here: it lives in %ExplorationState and is
## persisted with the save, so a cold start shows what the player last saw and two
## slots sharing a coordinate can never borrow each other's observations.
##
## There is deliberately no Node per animal. One animal is one record inside its
## owning ChunkData; this layer is a projection of those records.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const FaunaTypesScript = preload("res://scripts/world/fauna_types.gd")
const FaunaEcologyScript = preload("res://scripts/world/fauna_ecology.gd")

const TILE: int = 16

const KIND_NONE: int = 0
const KIND_YOUNG: int = 1
const KIND_FEMALE: int = 2
const KIND_MALE: int = 3
const KIND_COUNT: int = 4
## Dim atlases start after the last normal kind so "dim male" can never be read
## back as "live young".
const DIM_OFFSET: int = KIND_COUNT
const ATLAS_COLUMNS: int = DIM_OFFSET + KIND_COUNT

const DIM_FACTOR: float = 0.34
## One pixel silhouette: an animal must stay readable on grass, forest floor and
## snow without pretending this is final art.
const OUTLINE_COLOR := Color(0.10, 0.10, 0.10)

var _fog_state: Object = null
var _active_data: Dictionary = {}
## world tile key -> atlas index currently painted (only non-empty entries).
var _drawn: Dictionary = {}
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
	var body: Color = FaunaTypesScript.color_for(FaunaTypesScript.HERBIVORE)
	if kind == KIND_MALE:
		body = FaunaTypesScript.color_for(FaunaTypesScript.HERBIVORE, FaunaTypesScript.SEX_MALE)
	elif kind == KIND_YOUNG:
		body = FaunaTypesScript.color_for(FaunaTypesScript.HERBIVORE,
			FaunaTypesScript.SEX_FEMALE, true)
	_paint_animal(img, ox, body, dim, kind != KIND_YOUNG)


func _apply_dim(c: Color, dim: bool) -> Color:
	if not dim:
		return c
	return Color(c.r * DIM_FACTOR, c.g * DIM_FACTOR, c.b * DIM_FACTOR, 1.0)


## A tiny quadruped silhouette: torso, head with ears, muzzle, tail and four
## legs, drawn as an outline-first shape. Placeholder art on purpose -- the
## acceptance criterion is "a moving animal is visible and a hidden one is not" --
## but it still has to read as a creature on green ground, not as a log.
func _paint_animal(img: Image, ox: int, color: Color, dim: bool, adult: bool) -> void:
	var body: Color = _apply_dim(color, dim)
	var edge: Color = _apply_dim(color.darkened(0.32), dim)
	var outline: Color = _apply_dim(OUTLINE_COLOR, dim)
	var highlight: Color = _apply_dim(color.lightened(0.22), dim)
	var bw: int = 9 if adult else 7
	var bh: int = 5 if adult else 4
	var bx: int = 3
	var by: int = 6
	var shape: Dictionary = {}
	for y in range(by, by + bh):
		for x in range(bx, bx + bw):
			shape[Vector2i(x, y)] = true
	# Head block, one row above the back so the neck reads.
	for y in range(by - 1, by + 2):
		for x in range(bx + bw, bx + bw + 3):
			shape[Vector2i(x, y)] = true
	shape[Vector2i(bx + bw, by - 2)] = true          # ear
	shape[Vector2i(bx - 1, by)] = true               # tail
	shape[Vector2i(bx - 2, by - 1)] = true
	var leg_top: int = by + bh
	for leg_x in [bx + 1, bx + 3, bx + bw - 3, bx + bw - 1]:
		shape[Vector2i(leg_x, leg_top)] = true
		shape[Vector2i(leg_x, leg_top + 1)] = true
	# Outline first: every empty neighbour of a filled cell becomes a dark rim, so
	# the animal keeps an edge against grass, forest floor and snow alike.
	for cell_v in shape.keys():
		var cell: Vector2i = cell_v
		for dy in [-1, 0, 1]:
			for dx in [-1, 0, 1]:
				var neighbour := Vector2i(cell.x + dx, cell.y + dy)
				if not shape.has(neighbour):
					_put(img, ox, neighbour.x, neighbour.y, outline)
	for cell_v in shape.keys():
		var cell: Vector2i = cell_v
		_put(img, ox, cell.x, cell.y, body)
	# Back highlight and a shaded muzzle end.
	for x in range(bx + 1, bx + bw - 1):
		_put(img, ox, x, by, highlight)
	for y in range(by - 1, by + 2):
		_put(img, ox, bx + bw + 2, y, edge)
	_put(img, ox, bx + bw - 1, by - 1, edge)


func _put(img: Image, ox: int, x: int, y: int, color: Color) -> void:
	if x < 0 or x >= TILE or y < 0 or y >= TILE:
		return
	img.set_pixel(ox + x, y, color)


func _atlas_for(species: int, mature: bool, male: bool, dim: bool) -> int:
	if species == FaunaTypesScript.NONE:
		return -1
	var kind: int = KIND_MALE if male else KIND_FEMALE
	if not mature:
		kind = KIND_YOUNG
	return kind + (DIM_OFFSET if dim else 0)


## Desired atlas for one world tile, or -1 for "nothing".
func _desired_atlas(world_tile: Vector2i) -> int:
	if _fog_state == null:
		return -1
	var state: int = int(_fog_state.call("get_state", world_tile))
	if state == 0: # UNEXPLORED: never draw
		return -1
	if state == 1: # EXPLORED: last observation, from the persisted fog memory
		if not _fog_state.has_method("get_remembered_fauna"):
			return -1
		var mem: Dictionary = _fog_state.call("get_remembered_fauna", world_tile)
		if not bool(mem.get("known", false)):
			return -1
		return _atlas_for(int(mem.get("species", 0)), bool(mem.get("mature", false)),
			bool(mem.get("male", false)), true)
	# VISIBLE: live data only. A chunk that is not active draws nothing rather
	# than presenting a remembered animal as the current truth.
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var data_v: Variant = _active_data.get(CoordsScript.chunk_key(chunk), null)
	if data_v == null:
		return -1
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var animal: Dictionary = FaunaEcologyScript.animal_at(data_v as Object, world_tile)
	if animal.is_empty():
		return -1
	return _atlas_for(int(animal.get("species", 0)),
		FaunaEcologyScript.is_mature(animal),
		int(animal.get("sex", 0)) == FaunaTypesScript.SEX_MALE, false)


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


## Repaint one tile after its ChunkData changed underneath (an animal moved in,
## walked away, was born or died).
func refresh_tile(world_tile: Vector2i) -> void:
	_paint(world_tile, _desired_atlas(world_tile))


## Repaint every cell this layer knows about. Used after an exploration restore,
## where the set of explored cells itself may have changed.
func refresh_all() -> int:
	var before: int = _set_ops + _erased_ops
	for k in _drawn.keys():
		if _fog_state == null or not _fog_state.has_method("get_state"):
			continue
		_paint(_tile_from_key(str(k)), _desired_atlas(_tile_from_key(str(k))))
	return (_set_ops + _erased_ops) - before


static func _tile_from_key(k: String) -> Vector2i:
	var parts: PackedStringArray = k.split(",")
	if parts.size() != 2:
		return Vector2i.ZERO
	return Vector2i(int(parts[0]), int(parts[1]))


func erase_chunk(data: Object) -> int:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var size: int = CoordsScript.CHUNK_SIZE
	_active_data.erase(str(data.key))
	var before: int = _set_ops + _erased_ops
	for ly in size:
		for lx in size:
			_paint(Vector2i(origin.x + lx, origin.y + ly), -1)
	return (_set_ops + _erased_ops) - before


## Drop every cell this layer painted, and forget which chunks it was drawing
## from. Called when a different save slot is adopted.
func reset_view() -> int:
	var before: int = _set_ops + _erased_ops
	for k in _drawn.keys():
		erase_cell(_tile_from_key(str(k)))
	_erased_ops += _drawn.size()
	_drawn.clear()
	_active_data.clear()
	return (_set_ops + _erased_ops) - before


func has_chunk(coord: Vector2i) -> bool:
	return _active_data.has(CoordsScript.chunk_key(coord))


## Read-only inspection used by regression tests: what is actually painted.
func rendered_fauna_atlas(world_tile: Vector2i) -> int:
	var coords: Vector2i = get_cell_atlas_coords(world_tile)
	if coords.x < 0 or coords.y < 0:
		return -1
	return coords.x


func fauna_kind(atlas: int) -> String:
	if atlas < 0:
		return "none"
	var dim: bool = atlas >= DIM_OFFSET
	var kind: int = atlas - DIM_OFFSET if dim else atlas
	var prefix: String = "dim_" if dim else ""
	match kind:
		KIND_YOUNG:
			return prefix + "young"
		KIND_FEMALE:
			return prefix + "female"
		KIND_MALE:
			return prefix + "male"
	return "none"


func painted_cells() -> int:
	return _drawn.size()


func ops_since_start() -> Dictionary:
	return {"fauna_set": _set_ops, "fauna_erased": _erased_ops, "fauna_drawn_cells": _drawn.size()}
