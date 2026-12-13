class_name PlantView
extends TileMapLayer

## Issue #21 plant overlay.
##
## A dedicated TileMapLayer above the ore layer, with its own atlas, so terrain
## indices (0..5 + fog) and ore indices never move. MVP-04A appends berry render
## kinds after the original vegetation ones. It draws the plant layer and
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
## The explored memory is NOT stored here: it lives in %ExplorationState, which is
## persisted with the save and swapped with the save slot. This view only reads
## it, so a cold start shows the same dimmed plants the player last saw, and two
## slots that share a coordinate can never borrow each other's plant memory.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const TypesScript = preload("res://scripts/world/plant_types.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")

const TILE: int = 16

## Two plant species (Issue #21 + MVP-04A): each has a young and a mature
## placeholder sprite, plus the corrupted ground marker that must never carry a
## plant. Existing indices 0..3 are unchanged so old view assertions keep their
## meaning; the berry kinds are appended after them.
const KIND_NONE: int = 0
const KIND_VEGETATION_YOUNG: int = 1
const KIND_VEGETATION_MATURE: int = 2
const KIND_CORRUPTED: int = 3
const KIND_BERRY_YOUNG: int = 4
const KIND_BERRY_MATURE: int = 5
const KIND_COUNT: int = 6
## Dim atlases start after the last normal kind, so "corrupted" can never be read
## back as "dim vegetation" (the two ranges must not overlap).
const DIM_OFFSET: int = KIND_COUNT
const ATLAS_COLUMNS: int = DIM_OFFSET + KIND_COUNT

const DIM_FACTOR: float = 0.34
const CORRUPT_COLOR := Color(0.30, 0.10, 0.28)
## Placeholder berry highlight. Final art is explicitly out of MVP-04A's scope.
const BERRY_COLOR := Color(0.72, 0.16, 0.24)
## A one pixel silhouette around the sprite. Without it a plant of the same hue
## as the ground it stands on is invisible at play zoom.
const OUTLINE_COLOR := Color(0.09, 0.14, 0.08)

@export var painted_plants := false

var _fog_state: Object = null
var _active_data: Dictionary = {}
## world tile key -> atlas index currently painted (only non-empty entries).
var _drawn: Dictionary = {}
var _set_ops: int = 0
var _erased_ops: int = 0
## Current building footprints. Vegetation is visually covered by a blueprint or
## building, but the underlying ecology is not mutated by this render layer.
var _occupancy_source: Object = null
var _occupancy_signature: String = ""
var _occupied_cells: Dictionary = {}


func _ready() -> void:
	_build_tileset()


func set_fog_state(state: Object) -> void:
	_fog_state = state


## Keep the vegetation overlay aligned with the colony's current building
## footprints. Called by the controller alongside BuildingView's colony sync.
## A blueprint masks foliage immediately; removing an unfinished blueprint
## restores the vegetation that was underneath it.
func set_occupancy_source(source: Object) -> void:
	var next_cells: Dictionary = {}
	var parts: Array[String] = []
	if source != null and source.has_method("building_ids") and source.has_method("get_building"):
		var ids: Array = source.call("building_ids")
		for id_v in ids:
			var building_id: String = str(id_v)
			var record: Dictionary = source.call("get_building", building_id)
			if record.is_empty():
				continue
			var type_id: String = str(record.get("type", ""))
			if not BuildingTypesScript.is_placeable(type_id):
				continue
			var origin := Vector2i(int(record.get("x", 0)), int(record.get("y", 0)))
			parts.append("%s:%s:%d,%d" % [building_id, type_id, origin.x, origin.y])
			for tile_v in BuildingTypesScript.footprint_cells(type_id, origin):
				next_cells[tile_v] = true
	parts.sort()
	var next_signature: String = "|".join(parts)
	var changed: bool = next_signature != _occupancy_signature \
		or next_cells.size() != _occupied_cells.size()
	_occupancy_source = source
	if not changed:
		return
	var dirty: Dictionary = {}
	for tile_v in _occupied_cells.keys():
		dirty[tile_v] = true
	for tile_v in next_cells.keys():
		dirty[tile_v] = true
	_occupied_cells = next_cells
	_occupancy_signature = next_signature
	if not dirty.is_empty():
		refresh_tiles(dirty.keys())


func _build_tileset() -> void:
	var img := Image.create(TILE * ATLAS_COLUMNS, TILE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for kind in range(1, KIND_COUNT):
		_draw_kind(img, kind, false, kind)
		_draw_kind(img, kind, true, kind + DIM_OFFSET)
	var tex := ImageTexture.create_from_image(img)
	var source := TileSetAtlasSource.new()
	source.texture = tex
	if painted_plants:
		# Unpadded UVs encode the public plant kind, including fog memory.
		# Keep the original tile size and atlas indices for picking and inspection.
		source.use_texture_padding = false
		var paint := ShaderMaterial.new()
		paint.shader = preload("res://assets/art/plants/painted_plants.gdshader")
		paint.set_shader_parameter("plants", preload("res://assets/art/plants/frontier_plants.png"))
		paint.set_shader_parameter("dim_factor", DIM_FACTOR)
		material = paint
	for i in ATLAS_COLUMNS:
		source.create_tile(Vector2i(i, 0))
	var ts := TileSet.new()
	ts.add_source(source, 0)
	tile_set = ts


func _draw_kind(img: Image, kind: int, dim: bool, column: int) -> void:
	var ox: int = column * TILE
	match kind:
		KIND_VEGETATION_YOUNG:
			_paint_vegetation(img, ox, TypesScript.color_for(TypesScript.WILD), dim, 3, 12)
		KIND_VEGETATION_MATURE:
			_paint_vegetation(img, ox, TypesScript.color_for(TypesScript.WILD), dim, 6, 10)
		KIND_CORRUPTED:
			_paint_corrupted(img, ox, dim)
		KIND_BERRY_YOUNG:
			_paint_vegetation(img, ox, TypesScript.color_for(TypesScript.BERRY_BUSH), dim, 3, 12)
		KIND_BERRY_MATURE:
			_paint_vegetation(img, ox, TypesScript.color_for(TypesScript.BERRY_BUSH), dim, 6, 10)
			_paint_berries(img, ox, dim)


func _apply_dim(c: Color, dim: bool) -> Color:
	if not dim:
		return c
	return Color(c.r * DIM_FACTOR, c.g * DIM_FACTOR, c.b * DIM_FACTOR, 1.0)


## Generic wild vegetation: a rounded clump of leaves sitting on the ground line,
## so a young patch is a small sprout and a mature one a full bush.
func _paint_vegetation(img: Image, ox: int, color: Color, dim: bool, radius: int, base_y: int) -> void:
	var body: Color = _apply_dim(color, dim)
	var edge: Color = _apply_dim(color.darkened(0.4), dim)
	var outline: Color = _apply_dim(OUTLINE_COLOR, dim)
	var highlight: Color = _apply_dim(color.lightened(0.18), dim)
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
			elif d > float(radius) - 1.2:
				img.set_pixel(ox + x, y, edge)
			elif dx < -0.5 and dy < -0.5:
				img.set_pixel(ox + x, y, highlight)
			else:
				img.set_pixel(ox + x, y, body)


## A few bright dots on a mature berry shrub: enough to tell it apart from
## generic vegetation at play zoom without pretending this is final art.
func _paint_berries(img: Image, ox: int, dim: bool) -> void:
	var body: Color = _apply_dim(BERRY_COLOR, dim)
	var edge: Color = _apply_dim(OUTLINE_COLOR, dim)
	for point in [Vector2i(5, 9), Vector2i(9, 8), Vector2i(7, 6)]:
		img.set_pixel(ox + point.x, point.y, edge)
		img.set_pixel(ox + point.x - 1, point.y, body)
		img.set_pixel(ox + point.x + 1, point.y, body)
		img.set_pixel(ox + point.x, point.y - 1, body)
		img.set_pixel(ox + point.x, point.y + 1, body)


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
	elif species == TypesScript.BERRY_BUSH:
		kind = KIND_BERRY_MATURE if mature else KIND_BERRY_YOUNG
	elif species != TypesScript.NONE:
		kind = KIND_VEGETATION_MATURE if mature else KIND_VEGETATION_YOUNG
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
	if state == 1: # EXPLORED: last observation, from the persisted fog memory
		if not _fog_state.has_method("get_remembered_plant"):
			return -1
		var mem: Dictionary = _fog_state.call("get_remembered_plant", world_tile)
		if not bool(mem.get("known", false)):
			return -1
		var remembered_corruption: bool = bool(mem.get("corrupted", false))
		if _occupied_cells.has(world_tile) and not remembered_corruption:
			return -1
		return _atlas_for(int(mem.get("species", 0)), bool(mem.get("mature", false)),
			remembered_corruption, true)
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
	if _occupied_cells.has(world_tile) and not corrupted:
		species = TypesScript.NONE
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


## Drop every cell this layer painted, and forget which chunks it was drawing
## from. Called when a different save slot is adopted: after a rebind the
## streamer holds new ChunkData objects and re-queues them, so keeping the old
## table would let a VISIBLE tile be painted from the previous world's chunk until
## the queued apply runs. Forgetting is safe -- the layer simply draws nothing
## until apply_chunk() registers the chunk again.
func reset_view() -> int:
	var before: int = _set_ops + _erased_ops
	for k in _drawn.keys():
		var parts: PackedStringArray = str(k).split(",")
		if parts.size() == 2:
			erase_cell(Vector2i(int(parts[0]), int(parts[1])))
	_erased_ops += _drawn.size()
	_drawn.clear()
	_active_data.clear()
	return (_set_ops + _erased_ops) - before


## True once this layer has been handed the chunk's live data. Tests use it to
## wait for "the chunk is actually drawn from", which is later than "the chunk is
## in the streamer's active set".
func has_chunk(coord: Vector2i) -> bool:
	return _active_data.has(CoordsScript.chunk_key(coord))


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
		KIND_VEGETATION_YOUNG:
			return prefix + "vegetation_young"
		KIND_VEGETATION_MATURE:
			return prefix + "vegetation_mature"
		KIND_BERRY_YOUNG:
			return prefix + "berry_young"
		KIND_BERRY_MATURE:
			return prefix + "berry_mature"
		KIND_CORRUPTED:
			return prefix + "corrupted"
	return "none"


## Number of cells this layer currently paints (any kind).
func painted_cells() -> int:
	return _drawn.size()


func ops_since_start() -> Dictionary:
	return {"plant_set": _set_ops, "plant_erased": _erased_ops, "plant_drawn_cells": _drawn.size()}
