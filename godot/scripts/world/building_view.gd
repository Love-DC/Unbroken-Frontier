extends Node2D

## Building view: reads ColonyState and paints the placed buildings.
##
## Issue #33 replaced the coloured rectangles with the real preproduction
## sprites. The node still owns no gameplay state: it never mutates the colony,
## never decides whether a building may be placed and has no idea what a building
## does. It only answers "what does this record look like on screen".
##
## Sprites are sampled from mipmapped sheets and drawn
## at exactly `footprint * TILE_SIZE`, so the world grid stays 16 px. Every
## sprite is painted first and the interaction-cell outline afterwards: the
## outline must stay readable on top of the texture, never underneath it.
##
## The live colony notifies only on structural changes. Each occupied 8x8
## block retains its own draw commands until a relevant edit or slot switch.

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")

const TILE_SIZE: int = 16

const Timber = preload("res://scripts/world/timber_view.gd")
const CONTACT = preload("res://assets/art/facilities/contact.tres")
const TEXTURES: Dictionary = {
	"wood_bed": preload("res://assets/art/facilities/wood_bed.tres"),
	"wood_chair": preload("res://assets/art/facilities/wood_chair.tres"),
	"wood_table": preload("res://assets/art/facilities/wood_table.tres"),
	"wood_cookstove": preload("res://assets/art/facilities/wood_cookstove.tres"),
	"wood_food_bin": preload("res://assets/art/facilities/wood_food_bin.tres"),
	"power_conduit": preload("res://assets/art/facilities/power_conduit.tres"),
	"basic_generator": preload("res://assets/art/facilities/basic_generator.tres"),
	"underground_scanner": preload("res://assets/art/facilities/underground_scanner.tres"),
	"deep_driller": preload("res://assets/art/facilities/deep_driller.tres"),
	"wood_floor": preload("res://assets/art/facilities/wood_floor.tres"),
	"wood_roof": preload("res://assets/art/facilities/wood_roof.tres"),
	"research_bench": preload("res://assets/art/facilities/research_bench.tres"),
	"woven_fence": preload("res://assets/art/facilities/woven_fence.svg"),
	"wood_wall": preload("res://assets/art/facilities/wood_wall.tres"),
	"wood_door": preload("res://assets/art/facilities/wood_door.tres"),
	"wood_storehouse": preload("res://assets/art/facilities/wood_storehouse.tres"),
	"wood_storage": preload("res://assets/art/facilities/wood_storage.tres"),
	"wood_workshop": preload("res://assets/art/facilities/wood_workshop.tres"),
	# Temporary aliases to already active assets; final art follows #56.
	"mineral_depot": preload("res://assets/art/facilities/wood_storage.tres"),
	"iron_smelter": preload("res://assets/art/facilities/wood_cookstove.tres"),
	"reinforced_storehouse": preload("res://assets/art/facilities/wood_storehouse.tres"),
}

## Imported and registered art that still has no building type, so painting it
## would fake a building that cannot be placed. Kept listed so a later slice can
## enable one by adding the type to BuildingTypes, not by re-importing art.
const REGISTERED_NOT_PAINTED: Dictionary = {
	"campfire": "res://assets/art/buildings/campfire.png",
	"small_cabin": "res://assets/art/buildings/small_cabin.png",
	"stone_furnace": "res://assets/art/buildings/stone_furnace.png",
	"workshop": "res://assets/art/buildings/workshop.png",
}

const STATION_COLOR := Color(0.65, 0.94, 0.98, 0.88)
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
	var underlay: Node2D
	var overlay: Node2D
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
var _skin := Timber.new()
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
	for layer in [batch.underlay, batch.overlay]:
		if layer != null:
			layer.hide()
			layer.queue_free()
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
	_skin.clear()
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
	var door := BuildingTypesScript.is_door(type_id)
	var joins := complete and (type_id == BuildingTypesScript.TYPE_WOOD_WALL or door)
	# A floor or roof on the same cell must never replace an existing wall join.
	if type_id == "wood_floor" or BuildingTypesScript.is_roof(type_id) or (record.is_empty() and _timber.has(origin) and not _colony.building_at_tile(origin).is_empty()):
		if not _stream or _window.has_point(key):
			_update(id, origin, record)
		return
	var door_change := _skin.doors.has(origin) or (complete and door)
	if complete and door:
		_skin.doors[origin] = true
	elif door_change:
		_skin.erase(origin)
	if door_change and not rebuilding:
		# A pair can form or split up to two cells away, including L junctions.
		for x in range(-2, 3):
			for y in range(-2 + absi(x), 3 - absi(x)):
				var tile := origin + Vector2i(x, y)
				if _skin.doors.has(tile):
					_redraw_door(tile)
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
		# Sibling canvases order layers even when a 2x1 bench straddles batches.
		if type_id == "wood_floor" and batch.underlay == null:
			batch.underlay = Node2D.new()
			batch.underlay.show_behind_parent = true
			batch.underlay.draw.connect(_paint_layer.bind(batch, batch.underlay, false))
			add_child(batch.underlay)
			move_child(batch.underlay, 0)
		if BuildingTypesScript.is_roof(type_id) and batch.overlay == null:
			batch.overlay = Node2D.new()
			batch.overlay.draw.connect(_paint_layer.bind(batch, batch.overlay, true))
			add_child(batch.overlay)
		if complete and batch.markers == null and BuildingTypesScript.has_interaction_marker(type_id):
			batch.markers = Node2D.new()
			batch.markers.draw.connect(_paint_markers.bind(batch))
			add_child(batch.markers)
	batch.queue_redraw()
	for layer in [batch.underlay, batch.overlay]:
		if layer != null:
			layer.queue_redraw()
	if batch.markers != null:
		batch.markers.queue_redraw()


func redraw_all() -> void:
	for batch in _batches.values():
		batch.queue_redraw()
		for layer in [batch.underlay, batch.overlay]:
			if layer != null:
				layer.queue_redraw()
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
	return TEXTURES.get(BuildingTypesScript.visual_template(type_id), null) as Texture2D


func has_texture(type_id: String) -> bool:
	return texture_for(type_id) != null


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
		if frame.type == "wood_floor" or BuildingTypesScript.is_roof(str(frame.type)):
			batch.origins.append(frame.origin)
			batch.paths.append(texture_path_for(frame.type))
			batch.sprites += 1
			if not frame.complete:
				batch.blueprints += 1
		else:
			_draw_building(batch, frame.type, frame.origin, not frame.complete)


func _paint_layer(batch: Batch, canvas: Node2D, roof: bool) -> void:
	for frame in batch.records.values():
		var type_id: String = str(frame.type)
		if (roof and not BuildingTypesScript.is_roof(type_id)) or (not roof and type_id != "wood_floor"):
			continue
		var rect := building_rect(type_id, frame.origin)
		# Reuse the translucent footprint but distinguish the material.
		var tint := Color(0.65, 0.83, 1.0, 0.20) if roof else Color(0.85, 0.81, 0.77)
		if type_id == BuildingTypesScript.TYPE_THATCH_ROOF:
			tint = Color(0.84, 0.71, 0.37, 0.32)
		canvas.draw_texture_rect(texture_for(type_id), rect, false, tint if frame.complete else BLUEPRINT_TINT)
		if roof:
			canvas.draw_rect(rect.grow(-1.0), Color("99d2eb72"), false, 0.65)
		if not frame.complete:
			canvas.draw_rect(rect, Color("18344b65"))
			_draw_dashed_rect(canvas, rect.grow(-1.0), BLUEPRINT_COLOR)


func _paint_markers(batch: Batch) -> void:
	var corners := PackedVector2Array()
	for id in batch.records:
		var frame: Dictionary = batch.records[id]
		if not frame.complete or not BuildingTypesScript.has_interaction_marker(frame.type):
			continue
		var station: Vector2i = _colony.building_interact_tile(id)
		var p := Vector2(station * TILE_SIZE)
		for dir in [Vector2(1,1), Vector2(-1,1), Vector2(1,-1), Vector2(-1,-1)]:
			var start: Vector2 = p + Vector2(8,8) - dir * 5.5
			corners.append(start)
			corners.append(start + Vector2(dir.x * 3., 0.))
			corners.append(start)
			corners.append(start + Vector2(0., dir.y * 3.))
	if not corners.is_empty():
		batch.markers.draw_multiline(corners, Color(.04,.09,.10,.54), 1.6)
		batch.markers.draw_multiline(corners, STATION_COLOR, 1.)


func animate_doors(workers: Array, delta: float) -> void:
	for tile in _skin.advance(workers, delta, _timber):
		_redraw_door(tile)


func _redraw_door(tile: Vector2i) -> void:
	var batch: Batch = _batches.get(_key(tile))
	if batch != null:
		batch.queue_redraw()


func _draw_building(batch: Batch, type_id: String, origin: Vector2i, is_blueprint: bool) -> void:
	var rect: Rect2 = building_rect(type_id, origin)
	var tex: Texture2D = texture_for(type_id)
	if tex != null:
		if _timber.has(origin):
			if BuildingTypesScript.is_door(type_id):
				var door_tint := Color(0.73, 0.79, 0.88) if type_id == BuildingTypesScript.TYPE_REINFORCED_DOOR else Color.WHITE
				_skin.draw_door(batch, origin, _timber, door_tint)
			else:
				_skin.draw_wall(batch, origin, _timber)
		else:
			if not is_blueprint:
				batch.draw_texture_rect(CONTACT, Rect2(rect.position + Vector2(0, rect.size.y - 7), Vector2(rect.size.x, 7)), false)
			var tint: Color = BLUEPRINT_TINT if is_blueprint else Color.WHITE
			match type_id:
				"copper_isolator", "copper_sawbench", "copper_work_lamp":
					tint *= Color(1.0, 0.70, 0.44)
				"mineral_depot":
					tint *= Color(0.68, 0.79, 0.9)
				"iron_smelter":
					tint *= Color(0.72, 0.72, 0.77)
				"reinforced_storehouse":
					tint *= Color(0.78, 0.88, 0.94)
			batch.draw_texture_rect(tex, rect, false, tint)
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
func _draw_dashed_rect(batch: Node2D, rect: Rect2, color: Color) -> void:
	var corners: Array[Vector2] = [
		rect.position,
		Vector2(rect.end.x, rect.position.y),
		rect.end,
		Vector2(rect.position.x, rect.end.y),
	]
	for i in 4:
		_draw_dashed_line(batch, corners[i], corners[(i + 1) % 4], color)


func _draw_dashed_line(batch: Node2D, from: Vector2, to: Vector2, color: Color) -> void:
	var total: float = from.distance_to(to)
	if total <= 0.0:
		return
	var dir: Vector2 = (to - from) / total
	var travelled: float = 0.0
	while travelled < total:
		var seg: float = minf(BLUEPRINT_DASH, total - travelled)
		batch.draw_line(from + dir * travelled, from + dir * (travelled + seg), color, 1.0)
		travelled += BLUEPRINT_DASH * 2.0
