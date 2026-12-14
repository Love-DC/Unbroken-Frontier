extends Node2D

## Building view: reads ColonyState and paints the placed buildings.
##
## Issue #33 replaced the coloured rectangles with the real preproduction
## sprites. The node still owns no gameplay state: it never mutates the colony,
## never decides whether a building may be placed and has no idea what a building
## does. It only answers "what does this record look like on screen".
##
## Sprites are authored at 4x tile resolution (64 px for a 1x1 asset) and drawn
## at exactly `footprint * TILE_SIZE`, so the world grid stays 16 px. Every
## sprite is painted first and the interaction-cell outline afterwards: the
## outline must stay readable on top of the texture, never underneath it.
##
## The live colony notifies only on structural changes. Each occupied 8x8
## block retains its own draw commands until a relevant edit or slot switch.

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")

const TILE_SIZE: int = 16

## Types with a live building implementation may paint. The texture is preloaded
## so a missing or moved PNG fails loudly at parse time instead of rendering an
## empty hole at runtime.
const RESEARCH_BENCH_TEXTURE: Texture2D = preload("res://assets/art/buildings/research_bench.png")

## MVP-03-A wired the two structural pieces into the table: they are placeable
## now, so the view must paint them instead of reporting candidate art.
const WOOD_WALL_TEXTURE: Texture2D = preload("res://assets/art/buildings/wood_wall.png")
const WOOD_DOOR_TEXTURE: Texture2D = preload("res://assets/art/buildings/wood_door.png")

const TEXTURES: Dictionary = {
	"research_bench": RESEARCH_BENCH_TEXTURE,
	"wood_wall": WOOD_WALL_TEXTURE,
	"wood_door": WOOD_DOOR_TEXTURE,
}

## Imported and registered art that still has no building type, so painting it
## would fake a building that cannot be placed. Kept listed so a later slice can
## enable one by adding the type to BuildingTypes, not by re-importing art.
const REGISTERED_NOT_PAINTED: Dictionary = {
	"campfire": "res://assets/art/buildings/campfire.png",
	"small_cabin": "res://assets/art/buildings/small_cabin.png",
	"stone_furnace": "res://assets/art/buildings/stone_furnace.png",
	"workshop": "res://assets/art/buildings/workshop.png",
	"wood_floor": "res://assets/art/buildings/wood_floor.png",
}

const STATION_COLOR := Color(0.35, 0.85, 0.95)
const MISSING_ART_COLOR := Color(0.55, 0.38, 0.22)
## A blueprint must read as "not built yet" from a single glance: the sprite is
## there but washed out, and the outline is dashed instead of solid.
const BLUEPRINT_TINT := Color(1.0, 1.0, 1.0, 0.58)
const BLUEPRINT_COLOR := Color(0.95, 0.85, 0.35)
const BLUEPRINT_DASH: float = 4.0

var _colony: Object = null
var _signature: String = ""
## An origin owns the entire sprite, including any overhang into the next batch.
## Godot culls each retained canvas independently. Station overlays are siblings
## in front of all sprite batches, even when the station crosses a seam.
const SIDE := 8

class Batch extends Node2D:
	var records := {}
	var markers: Node2D
	var origins: Array = []
	var paths: Array = []
	var blueprints := 0
	var sprites := 0


## Only ids and join information persist outside the viewport. The one-batch
## margin includes sprites and station outlines extending past their origin.
var _region_ids := {}
var _window := Rect2i()
var _stream := false
var _batches := {}
var _timber := {}
var draw_calls := 0

## Only test probes aggregate these. No census on the normal frame path.
var drawn_buildings: int:
	get:
		var count := 0
		for batch in _batches.values():
			count += batch.origins.size()
		return count

var drawn_sprite_buildings: int:
	get:
		var count := 0
		for batch in _batches.values():
			count += batch.sprites
		return count

var drawn_blueprints: int:
	get:
		var count := 0
		for batch in _batches.values():
			count += batch.blueprints
		return count

var drawn_origins: Array:
	get:
		var result := []
		for batch in _batches.values():
			result.append_array(batch.origins)
		return result

var drawn_texture_paths: Array:
	get:
		var result := []
		for batch in _batches.values():
			result.append_array(batch.paths)
		return result


func _ready() -> void:
	process_priority = 100
	if _stream:
		_follow_camera()
	# 4x art downscaled to the 16 px grid: keep mipmaps so a zoomed-out colony does
	# not shimmer, but sample nearest so the pixels stay hard-edged.
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS


func set_colony(colony: Object) -> void:
	if colony == _colony:
		return
	if _colony != null and _colony.has_signal("building_changed"):
		_colony.disconnect("building_changed", _on_change)
	_colony = colony
	var live := colony != null and colony.has_signal("building_changed")
	if live:
		colony.connect("building_changed", _on_change)
	_stream = live
	set_process(colony != null)
	_signature = "" if live else _colony_signature()
	_rebuild()


func _process(_delta: float) -> void:
	# Preview sources without events retain snapshot compatibility.
	if _stream:
		_follow_camera()
		return
	if _colony == null:
		return
	var next := _colony_signature()
	if next != _signature:
		_signature = next
		_rebuild()


func _discard(batch: Batch) -> void:
	batch.hide()
	batch.queue_free()
	if batch.markers != null:
		batch.markers.hide()
		batch.markers.queue_free()


func _rebuild() -> void:
	for batch in _batches.values():
		_discard(batch)
	_batches.clear()
	_region_ids.clear()
	_timber.clear()
	_window = _camera_window() if _stream and is_inside_tree() else Rect2i()
	if _colony == null:
		return
	for id in _colony.building_ids():
		var record: Dictionary = _colony.get_building(id)
		if not record.is_empty():
			_index_change(id, Vector2i(record.x, record.y), record, true)


func _on_change(id: String, origin: Vector2i) -> void:
	if id.is_empty():
		_rebuild()
	else:
		_index_change(id, origin, _colony.get_building(id))


func _key(tile: Vector2i) -> Vector2i:
	return Vector2i(floori(float(tile.x) / SIDE), floori(float(tile.y) / SIDE))


func _camera_window() -> Rect2i:
	var bounds := get_global_transform_with_canvas().affine_inverse() * get_viewport_rect()
	var first := Vector2i((bounds.position / (TILE_SIZE * SIDE)).floor())
	var end := Vector2i((bounds.end / (TILE_SIZE * SIDE)).ceil())
	return Rect2i(first, end - first).grow(1)


func _follow_camera() -> void:
	var next := _camera_window()
	if next == _window:
		return
	_window = next
	for key in _batches.keys():
		if not next.has_point(key):
			_discard(_batches[key])
			_batches.erase(key)
	# Bound work by the smaller of occupied regions and viewport area.
	if _region_ids.size() < next.get_area():
		for key in _region_ids:
			if next.has_point(key):
				_enter_region(key)
	else:
		for y in range(next.position.y, next.end.y):
			for x in range(next.position.x, next.end.x):
				_enter_region(Vector2i(x, y))


func _enter_region(key: Vector2i) -> void:
	if _batches.has(key) or not _region_ids.has(key):
		return
	for id in _region_ids[key]:
		var record: Dictionary = _colony.get_building(id)
		_update(id, Vector2i(record.x, record.y), record)


func _index_change(id: String, origin: Vector2i, record: Dictionary, rebuilding := false) -> void:
	var key := _key(origin)
	if _stream:
		if record.is_empty():
			if _region_ids.has(key):
				_region_ids[key].erase(id)
				if _region_ids[key].is_empty():
					_region_ids.erase(key)
		else:
			if not _region_ids.has(key):
				_region_ids[key] = []
			if rebuilding or not _region_ids[key].has(id):
				_region_ids[key].append(id)
	var complete: bool = record.get("state", "") == "complete"
	var type_id := str(record.get("type", ""))
	var joins := complete and type_id in ["wood_wall", "wood_door"]
	if joins != _timber.has(origin):
		if joins:
			_timber[origin] = true
		else:
			_timber.erase(origin)
		# A fresh batch already has its first draw pending.
		if not rebuilding:
			for offset in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var neighbour: Vector2i = origin + offset
				var other := _key(neighbour)
				if other != key and _timber.has(neighbour) and _batches.has(other):
					_batches[other].queue_redraw()
	if not _stream or _window.has_point(key):
		_update(id, origin, record)


func _update(id: String, origin: Vector2i, record: Dictionary) -> void:
	var key := _key(origin)
	var batch: Batch = _batches.get(key)
	if batch == null:
		if record.is_empty():
			return
		batch = Batch.new()
		batch.show_behind_parent = true
		batch.draw.connect(_paint_batch.bind(batch))
		add_child(batch)
		_batches[key] = batch
	if record.is_empty():
		batch.records.erase(id)
		if batch.records.is_empty():
			_batches.erase(key)
			_discard(batch)
			return
	else:
		var complete: bool = record.get("state", "") == "complete"
		var type_id := str(record.get("type", ""))
		batch.records[id] = {"type": type_id, "origin": origin, "complete": complete}
		if complete and batch.markers == null and BuildingTypesScript.category(type_id) == BuildingTypesScript.CATEGORY_FUNCTION:
			batch.markers = Node2D.new()
			batch.markers.draw.connect(_paint_markers.bind(batch))
			add_child(batch.markers)
	batch.queue_redraw()
	if batch.markers != null:
		batch.markers.queue_redraw()


func redraw_all() -> void:
	for batch in _batches.values():
		batch.queue_redraw()
		if batch.markers != null:
			batch.markers.queue_redraw()


## Structural snapshot for tests and non-signalling preview sources.
func signature() -> String:
	return _colony_signature()


func _colony_signature() -> String:
	if _colony == null:
		return "none"
	# Type and origin belong in the signature: a reloaded slot can rewrite where a
	# building stands without changing its id or the counter.
	# The lifecycle state belongs there too: a blueprint that finishes construction
	# keeps its id and origin, so without it the view would keep painting the
	# washed-out blueprint forever.
	var parts: Array = []
	for building_id in _colony.call("building_ids"):
		var record: Dictionary = _colony.call("get_building", str(building_id))
		if record.is_empty():
			continue
		parts.append("%s:%s:%d,%d:%s" % [
			str(building_id),
			str(record.get("type", "")),
			int(record.get("x", 0)),
			int(record.get("y", 0)),
			str(record.get("state", "")),
		])
	return "%d|%d|%s" % [int(_colony.get_instance_id()), int(_colony.get("next_building_id")), "|".join(parts)]


## Texture used for a type, or null when the type has no art wired yet.
func texture_for(type_id: String) -> Texture2D:
	return TEXTURES.get(type_id, null) as Texture2D


func has_texture(type_id: String) -> bool:
	return TEXTURES.has(type_id) and TEXTURES[type_id] != null


## Path of the sprite a type paints, "" when it paints none.
func texture_path_for(type_id: String) -> String:
	var tex: Texture2D = texture_for(type_id)
	return tex.resource_path if tex != null else ""


## Types that are imported but intentionally not paintable yet.
func registered_not_painted() -> Array:
	var ids: Array = REGISTERED_NOT_PAINTED.keys()
	ids.sort()
	return ids


## Screen rect a building occupies, in world pixels. Same maths the painter uses,
## exposed so a test can compare it with the footprint and the interaction cell.
func building_rect(type_id: String, origin: Vector2i) -> Rect2:
	var size: Vector2i = BuildingTypesScript.footprint(type_id)
	return Rect2(origin.x * TILE_SIZE, origin.y * TILE_SIZE, size.x * TILE_SIZE, size.y * TILE_SIZE)


func _paint_batch(batch: Batch) -> void:
	draw_calls += 1
	batch.origins.clear()
	batch.paths.clear()
	batch.blueprints = 0
	batch.sprites = 0
	for frame in batch.records.values():
		_draw_building(batch, frame.type, frame.origin, not frame.complete)


func _paint_markers(batch: Batch) -> void:
	for id in batch.records:
		var frame: Dictionary = batch.records[id]
		if not frame.complete or BuildingTypesScript.category(frame.type) != BuildingTypesScript.CATEGORY_FUNCTION:
			continue
		var station: Vector2i = _colony.building_interact_tile(id)
		batch.markers.draw_rect(
			Rect2(station.x * TILE_SIZE + 2, station.y * TILE_SIZE + 2, TILE_SIZE - 4, TILE_SIZE - 4),
			STATION_COLOR, false, 1.5
		)


## Trim only edges shared by completed timber segments. Keep end posts
## on exposed sides, including openings and the boundary of an unfinished plan.
func _timber_region(origin: Vector2i, timber: Dictionary, tex: Texture2D, door: bool) -> Rect2:
	var inset := .18 if door else .25
	var left := inset if timber.has(origin + Vector2i.LEFT) else 0.
	var top := .21 if timber.has(origin + Vector2i.UP) else 0.
	var right := 1. - inset if timber.has(origin + Vector2i.RIGHT) else 1.
	var bottom := .79 if timber.has(origin + Vector2i.DOWN) else 1.
	var size := tex.get_size()
	return Rect2(Vector2(left, top) * size, Vector2(right - left, bottom - top) * size)


func _draw_building(batch: Batch, type_id: String, origin: Vector2i, is_blueprint: bool) -> void:
	var rect: Rect2 = building_rect(type_id, origin)
	var tex: Texture2D = texture_for(type_id)
	if tex != null:
		if _timber.has(origin):
			batch.draw_texture_rect_region(tex, rect, _timber_region(origin, _timber, tex, type_id == "wood_door"))
		else:
			batch.draw_texture_rect(tex, rect, false, BLUEPRINT_TINT if is_blueprint else Color.WHITE)
		batch.sprites += 1
		batch.paths.append(tex.resource_path)
	else:
		# A type without art still shows its footprint, so a data-driven placement
		# mistake stays visible instead of silently invisible.
		batch.draw_rect(rect, MISSING_ART_COLOR, true)
		batch.paths.append("")
	if is_blueprint:
		batch.blueprints += 1
		_draw_dashed_rect(batch, rect.grow(-1.0), BLUEPRINT_COLOR)
	batch.origins.append(origin)


## Dashes instead of a solid line: a blueprint and a finished building can share
## a sprite, so the outline carries the difference at a glance.
func _draw_dashed_rect(batch: Batch, rect: Rect2, color: Color) -> void:
	var corners: Array[Vector2] = [
		rect.position,
		Vector2(rect.end.x, rect.position.y),
		rect.end,
		Vector2(rect.position.x, rect.end.y),
	]
	for i in 4:
		_draw_dashed_line(batch, corners[i], corners[(i + 1) % 4], color)


func _draw_dashed_line(batch: Batch, from: Vector2, to: Vector2, color: Color) -> void:
	var total: float = from.distance_to(to)
	if total <= 0.0:
		return
	var dir: Vector2 = (to - from) / total
	var travelled: float = 0.0
	while travelled < total:
		var seg: float = minf(BLUEPRINT_DASH, total - travelled)
		batch.draw_line(from + dir * travelled, from + dir * (travelled + seg), color, 1.0)
		travelled += BLUEPRINT_DASH * 2.0
