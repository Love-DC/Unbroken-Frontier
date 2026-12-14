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
	"research_bench": preload("res://assets/art/facilities/research_bench.tres"),
	"wood_wall": preload("res://assets/art/facilities/wood_wall.tres"),
	"wood_door": preload("res://assets/art/facilities/wood_door.tres"),
	"wood_storehouse": preload("res://assets/art/facilities/wood_storehouse.tres"),
	"wood_storage": preload("res://assets/art/facilities/wood_storage.tres"),
	"wood_workshop": preload("res://assets/art/facilities/wood_workshop.tres"),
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
	var joins := complete and type_id in ["wood_wall", "wood_door"]
	# A floor or roof on the same cell must never replace an existing wall join.
	if type_id in ["wood_floor", "wood_roof"] or (record.is_empty() and _timber.has(origin) and not _colony.building_at_tile(origin).is_empty()):
		if not _stream or _window.has_point(key):
			_update(id, origin, record)
		return
	var door_change := _skin.doors.has(origin) or (complete and type_id == "wood_door")
	if complete and type_id == "wood_door":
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
			batch.underlay.draw.connect(_paint_layer.bind(batch, batch.underlay, type_id))
			add_child(batch.underlay)
			move_child(batch.underlay, 0)
		if type_id == "wood_roof" and batch.overlay == null:
			batch.overlay = Node2D.new()
			batch.overlay.draw.connect(_paint_layer.bind(batch, batch.overlay, type_id))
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
		if frame.type in ["wood_floor", "wood_roof"]:
			batch.origins.append(frame.origin)
			batch.paths.append("")
			if not frame.complete:
				batch.blueprints += 1
		else:
			_draw_building(batch, frame.type, frame.origin, not frame.complete)


func _paint_layer(batch: Batch, canvas: Node2D, type_id: String) -> void:
	for frame in batch.records.values():
		if frame.type != type_id:
			continue
		var rect := building_rect(type_id, frame.origin)
		_draw_prototype(canvas, type_id, rect)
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
			if type_id == "wood_door":
				_skin.draw_door(batch, origin, _timber)
			else:
				_skin.draw_wall(batch, origin, _timber)
		else:
			if not is_blueprint:
				batch.draw_texture_rect(CONTACT, Rect2(rect.position + Vector2(0, 9), Vector2(rect.size.x, 7)), false)
			batch.draw_texture_rect(tex, rect, false, BLUEPRINT_TINT if is_blueprint else Color.WHITE)
		batch.sprites += 1
		batch.paths.append(tex.resource_path)
	else:
		# A type without art still shows its footprint, so a data-driven placement
		# mistake stays visible instead of silently invisible.
		if not _draw_prototype(batch, type_id, rect):
			batch.draw_rect(rect, MISSING_ART_COLOR, true)
		elif is_blueprint:
			batch.draw_rect(rect, Color("18344b65"))
		batch.paths.append("")
	if is_blueprint:
		batch.blueprints += 1
		_draw_dashed_rect(batch, rect.grow(-1.0), BLUEPRINT_COLOR)
	batch.origins.append(origin)


## Small native vector glyphs keep the first industrial prototype readable while
## its production art is still pending. They use the same 16px world grid and do
## not pretend that placeholder PNGs are finished assets.
func _draw_prototype(batch: Node2D, type_id: String, rect: Rect2) -> bool:
	var center: Vector2 = rect.get_center()
	match type_id:
		"wood_chair":
			batch.draw_rect(rect.grow(-4.0), Color("9d744b"))
			batch.draw_rect(Rect2(rect.position + Vector2(4, 2), Vector2(8, 3)), Color("634329"))
			return true
		"wood_table":
			batch.draw_rect(rect.grow(-2.0), Color("65462d"))
			batch.draw_rect(rect.grow(-3.0), Color("b78f62"))
			return true
		"wood_roof":
			# Transparent roof markers keep occupants and furniture readable.
			batch.draw_rect(rect, Color(0.45, 0.70, 0.85, 0.12), true)
			batch.draw_rect(rect.grow(-2.0), Color(0.45, 0.70, 0.85, 0.48), false, 1.0)
			return true
		"wood_floor":
			batch.draw_rect(rect, Color("a98258"), true)
			for y in [4.0, 8.0, 12.0]:
				batch.draw_line(rect.position + Vector2(0, y), rect.position + Vector2(rect.size.x, y), Color("76563c"), 1.0)
			batch.draw_line(rect.position + Vector2(8, 0), rect.position + Vector2(8, 4), Color("76563c"), 1.0)
			batch.draw_line(rect.position + Vector2(5, 8), rect.position + Vector2(5, 12), Color("76563c"), 1.0)
			return true
		"wood_cookstove":
			batch.draw_rect(rect.grow(-1.0), Color("5b6465"), true)
			batch.draw_rect(Rect2(rect.position + Vector2(3, 3), rect.size - Vector2(6, 6)), Color("30383b"), true)
			for x in [8.0, 23.0]:
				batch.draw_circle(rect.position + Vector2(x, 8), 4.5, Color("a6a69c"))
				batch.draw_circle(rect.position + Vector2(x, 8), 2.5, Color("bd7047"))
			return true
		"wood_food_bin":
			batch.draw_rect(rect.grow(-1.0), Color("765239"), true)
			batch.draw_rect(rect.grow(-3.0), Color("b79a68"), true)
			for offset in [Vector2(-3, -2), Vector2(3, -2), Vector2(0, 3)]:
				batch.draw_circle(rect.get_center() + offset, 2.2, Color("9a4560"))
			return true
		"wood_bed":
			# Temporary vector furniture; replace when approved production art exists.
			batch.draw_rect(rect.grow(-1.0), Color("765239"), true)
			batch.draw_rect(Rect2(rect.position + Vector2(3, 3), Vector2(rect.size.x - 6, 8)), Color("e8dfca"), true)
			batch.draw_rect(Rect2(rect.position + Vector2(3, 12), Vector2(rect.size.x - 6, rect.size.y - 15)), Color("829b91"), true)
			return true
		"basic_generator":
			batch.draw_rect(Rect2(rect.position + Vector2(5, 9), Vector2(rect.size.x - 10, rect.size.y - 12)), Color("36444d"), true)
			batch.draw_rect(Rect2(rect.position + Vector2(8, 5), Vector2(rect.size.x - 16, 5)), Color("d89a43"), true)
			batch.draw_circle(center, 4.0, Color("8bd1c3"))
			return true
		"power_conduit":
			batch.draw_line(Vector2(rect.position.x + 2, center.y), Vector2(rect.end.x - 2, center.y), Color("344047"), 5.0)
			batch.draw_line(Vector2(center.x, rect.position.y + 2), Vector2(center.x, rect.end.y - 2), Color("344047"), 5.0)
			batch.draw_line(Vector2(rect.position.x + 2, center.y), Vector2(rect.end.x - 2, center.y), Color("e2c46b"), 2.0)
			batch.draw_line(Vector2(center.x, rect.position.y + 2), Vector2(center.x, rect.end.y - 2), Color("e2c46b"), 2.0)
			batch.draw_circle(center, 3.0, Color("f2df9a"))
			return true
		"underground_scanner":
			batch.draw_rect(Rect2(rect.position + Vector2(7, 18), Vector2(rect.size.x - 14, 8)), Color("4b5660"), true)
			batch.draw_line(Vector2(center.x, rect.position.y + 18), Vector2(center.x, rect.position.y + 9), Color("83b8cb"), 2.0)
			batch.draw_arc(Vector2(center.x, rect.position.y + 10), 7.0, PI, TAU, 16, Color("83b8cb"), 1.5)
			batch.draw_arc(Vector2(center.x, rect.position.y + 10), 12.0, PI, TAU, 16, Color("83b8cb"), 1.0)
			return true
		"deep_driller":
			batch.draw_rect(Rect2(rect.position + Vector2(7, 5), Vector2(rect.size.x - 14, rect.size.y - 14)), Color("59616b"), true)
			batch.draw_rect(Rect2(center + Vector2(-2, 3), Vector2(4, rect.size.y / 2.0)), Color("d4bd87"), true)
			batch.draw_colored_polygon(PackedVector2Array([
				Vector2(center.x - 4, rect.end.y - 8),
				Vector2(center.x + 4, rect.end.y - 8),
				Vector2(center.x, rect.end.y - 2),
			]), Color("d4bd87"))
			return true
	return false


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
