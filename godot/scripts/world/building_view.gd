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
## Redraws only when the colony's placement signature changes, so an idle scene
## does not repaint every frame.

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

## How many buildings the last _draw() painted. Test-facing only.
var drawn_buildings: int = 0

## How many of those used a real sprite texture; the rest fell back to a
## rectangle. Test-facing only, so a test can prove the art is actually used.
var drawn_sprite_buildings: int = 0

## How many of the painted records are still blueprints. Test-facing only: it lets
## a test prove a placed blueprint did not paint as a finished building.
var drawn_blueprints: int = 0

## Origins painted by the last _draw(), in draw order. Test-facing only: it lets a
## test prove the view followed a slot switch even when the building ids match.
var drawn_origins: Array = []

## Texture paths used by the last _draw(), in draw order. Test-facing only.
var drawn_texture_paths: Array = []

## Number of _draw() calls so far. Test-facing only.
var draw_calls: int = 0


func _ready() -> void:
	# 4x art downscaled to the 16 px grid: keep mipmaps so a zoomed-out colony does
	# not shimmer, but sample nearest so the pixels stay hard-edged.
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS


func set_colony(colony: Object) -> void:
	# A slot switch replaces the whole ColonyState instance. Two saves can share the
	# same ids, counter and count while placing the buildings somewhere else, so the
	# instance identity has to invalidate the signature on its own.
	if colony == _colony:
		return
	_colony = colony
	_signature = ""
	queue_redraw()


func _process(_delta: float) -> void:
	var next: String = _colony_signature()
	if next != _signature:
		_signature = next
		queue_redraw()


## The identity the view compares frame to frame. Exposed so a test can assert what
## it has to be able to tell apart, instead of inferring it from pixels.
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


func _draw() -> void:
	# Reset before anything else: these describe this frame, not the node's history.
	drawn_buildings = 0
	drawn_sprite_buildings = 0
	drawn_blueprints = 0
	drawn_origins.clear()
	drawn_texture_paths.clear()
	draw_calls += 1
	if _colony == null:
		return

	var frames: Array = []
	for building_id in _colony.call("building_ids"):
		var record: Dictionary = _colony.call("get_building", str(building_id))
		if record.is_empty():
			continue
		frames.append({
			"id": str(building_id),
			"type": str(record.get("type", "")),
			"origin": Vector2i(int(record.get("x", 0)), int(record.get("y", 0))),
			"state": str(record.get("state", "")),
		})

	# Pass 1: every sprite. Pass 2: every interaction outline. Splitting the passes
	# keeps a sprite from covering a neighbouring building's marker.
	for frame in frames:
		if str(frame["type"]) == BuildingTypesScript.TYPE_WOOD_FLOOR:
			_draw_building(str(frame["type"]), frame["origin"], str(frame["state"]))
	for frame in frames:
		if str(frame["type"]) != BuildingTypesScript.TYPE_WOOD_FLOOR and str(frame["type"]) != BuildingTypesScript.TYPE_WOOD_ROOF:
			_draw_building(str(frame["type"]), frame["origin"], str(frame["state"]))
	for frame in frames:
		if str(frame["type"]) == BuildingTypesScript.TYPE_WOOD_ROOF:
			_draw_building(str(frame["type"]), frame["origin"], str(frame["state"]))
	for frame in frames:
		# Only a FUNCTION building has a station: you cannot research at a
		# foundation, and a finished wall is not a workstation either. Drawing the
		# outline for every completed record put a cyan box around walls.
		if str(frame["state"]) != "complete":
			continue
		if not BuildingTypesScript.has_interaction_marker(str(frame["type"])):
			continue
		var station: Vector2i = _colony.call("building_interact_tile", str(frame["id"]))
		draw_rect(
			Rect2(station.x * TILE_SIZE + 2, station.y * TILE_SIZE + 2, TILE_SIZE - 4, TILE_SIZE - 4),
			STATION_COLOR, false, 1.5
		)


func _draw_building(type_id: String, origin: Vector2i, state: String) -> void:
	var rect: Rect2 = building_rect(type_id, origin)
	var is_blueprint: bool = state != "complete"
	var tex: Texture2D = texture_for(type_id)
	if tex != null:
		draw_texture_rect(tex, rect, false, BLUEPRINT_TINT if is_blueprint else Color.WHITE)
		drawn_sprite_buildings += 1
		drawn_texture_paths.append(tex.resource_path)
	elif type_id in ["wood_storage", "wood_workshop", "wood_storehouse"]:
		# In-world functional markers, drawn at the actual 1x1 / 2x1 footprint.
		# Keep the imported 2x2 concept art out of the placement grid.
		draw_set_transform(rect.position)
		_draw_timber_station(type_id)
		draw_set_transform(Vector2.ZERO)
		if is_blueprint:
			draw_rect(rect, Color("18344ba8"))
		drawn_texture_paths.append("")
	else:
		if not _draw_power_prototype(type_id, rect):
			# A type without art still shows its footprint, so a data-driven placement
			# mistake stays visible instead of silently invisible.
			draw_rect(rect, MISSING_ART_COLOR, true)
		drawn_texture_paths.append("")
	if is_blueprint:
		drawn_blueprints += 1
		_draw_dashed_rect(rect.grow(-1.0), BLUEPRINT_COLOR)
	drawn_buildings += 1
	drawn_origins.append(origin)


## Small native vector glyphs keep the first industrial prototype readable while
## its production art is still pending. They use the same 16px world grid and do
## not pretend that placeholder PNGs are finished assets.
func _draw_power_prototype(type_id: String, rect: Rect2) -> bool:
	var center: Vector2 = rect.get_center()
	match type_id:
		"wood_chair":
			draw_rect(rect.grow(-4.0), Color("9d744b"))
			draw_rect(Rect2(rect.position + Vector2(4, 2), Vector2(8, 3)), Color("634329"))
			return true
		"wood_table":
			draw_rect(rect.grow(-2.0), Color("65462d"))
			draw_rect(rect.grow(-3.0), Color("b78f62"))
			return true
		"wood_roof":
			# Transparent roof markers keep occupants and furniture readable.
			draw_rect(rect, Color(0.45, 0.70, 0.85, 0.12), true)
			draw_rect(rect.grow(-2.0), Color(0.45, 0.70, 0.85, 0.48), false, 1.0)
			return true
		"wood_floor":
			draw_rect(rect, Color("a98258"), true)
			for y in [4.0, 8.0, 12.0]:
				draw_line(rect.position + Vector2(0, y), rect.position + Vector2(rect.size.x, y), Color("76563c"), 1.0)
			draw_line(rect.position + Vector2(8, 0), rect.position + Vector2(8, 4), Color("76563c"), 1.0)
			draw_line(rect.position + Vector2(5, 8), rect.position + Vector2(5, 12), Color("76563c"), 1.0)
			return true
		"wood_cookstove":
			draw_rect(rect.grow(-1.0), Color("5b6465"), true)
			draw_rect(Rect2(rect.position + Vector2(3, 3), rect.size - Vector2(6, 6)), Color("30383b"), true)
			for x in [8.0, 23.0]:
				draw_circle(rect.position + Vector2(x, 8), 4.5, Color("a6a69c"))
				draw_circle(rect.position + Vector2(x, 8), 2.5, Color("bd7047"))
			return true
		"wood_food_bin":
			draw_rect(rect.grow(-1.0), Color("765239"), true)
			draw_rect(rect.grow(-3.0), Color("b79a68"), true)
			for offset in [Vector2(-3, -2), Vector2(3, -2), Vector2(0, 3)]:
				draw_circle(rect.get_center() + offset, 2.2, Color("9a4560"))
			return true
		"wood_bed":
			# Temporary vector furniture; replace when approved production art exists.
			draw_rect(rect.grow(-1.0), Color("765239"), true)
			draw_rect(Rect2(rect.position + Vector2(3, 3), Vector2(rect.size.x - 6, 8)), Color("e8dfca"), true)
			draw_rect(Rect2(rect.position + Vector2(3, 12), Vector2(rect.size.x - 6, rect.size.y - 15)), Color("829b91"), true)
			return true
		"basic_generator":
			draw_rect(Rect2(rect.position + Vector2(5, 9), Vector2(rect.size.x - 10, rect.size.y - 12)), Color("36444d"), true)
			draw_rect(Rect2(rect.position + Vector2(8, 5), Vector2(rect.size.x - 16, 5)), Color("d89a43"), true)
			draw_circle(center, 4.0, Color("8bd1c3"))
			return true
		"power_conduit":
			draw_line(Vector2(rect.position.x + 2, center.y), Vector2(rect.end.x - 2, center.y), Color("344047"), 5.0)
			draw_line(Vector2(center.x, rect.position.y + 2), Vector2(center.x, rect.end.y - 2), Color("344047"), 5.0)
			draw_line(Vector2(rect.position.x + 2, center.y), Vector2(rect.end.x - 2, center.y), Color("e2c46b"), 2.0)
			draw_line(Vector2(center.x, rect.position.y + 2), Vector2(center.x, rect.end.y - 2), Color("e2c46b"), 2.0)
			draw_circle(center, 3.0, Color("f2df9a"))
			return true
		"underground_scanner":
			draw_rect(Rect2(rect.position + Vector2(7, 18), Vector2(rect.size.x - 14, 8)), Color("4b5660"), true)
			draw_line(Vector2(center.x, rect.position.y + 18), Vector2(center.x, rect.position.y + 9), Color("83b8cb"), 2.0)
			draw_arc(Vector2(center.x, rect.position.y + 10), 7.0, PI, TAU, 16, Color("83b8cb"), 1.5)
			draw_arc(Vector2(center.x, rect.position.y + 10), 12.0, PI, TAU, 16, Color("83b8cb"), 1.0)
			return true
		"deep_driller":
			draw_rect(Rect2(rect.position + Vector2(7, 5), Vector2(rect.size.x - 14, rect.size.y - 14)), Color("59616b"), true)
			draw_rect(Rect2(center + Vector2(-2, 3), Vector2(4, rect.size.y / 2.0)), Color("d4bd87"), true)
			draw_colored_polygon(PackedVector2Array([
				Vector2(center.x - 4, rect.end.y - 8),
				Vector2(center.x + 4, rect.end.y - 8),
				Vector2(center.x, rect.end.y - 2),
			]), Color("d4bd87"))
			return true
	return false


## Pixel-scale station silhouettes. The crate has a diagonal brace, the
## workbench holds a board and a saw, and the larger shed has a teal roof.
func _draw_timber_station(type_id: String) -> void:
	var ink := Color("382733")
	var dark := Color("774339")
	var oak := Color("bb7041")
	var edge := Color("ffcd81")
	var iron := Color("9bbabc")
	var width := 16 if type_id == "wood_storage" else 32
	draw_rect(Rect2(1, 11, width - 1, 5), Color("37232a66"))
	draw_rect(Rect2(0, 1, width, 14), ink)
	for x in range(1, width - 1, 4):
		draw_rect(Rect2(x, 2, 3, 12), dark)
		draw_rect(Rect2(x, 2, 2, 10), oak)
	match type_id:
		"wood_storage":
			for y in [2, 11]:
				draw_rect(Rect2(1, y, 14, 2), oak)
				draw_rect(Rect2(1, y, 14, 1), edge)
				for x in [1, 13]:
					draw_rect(Rect2(x, y, 2, 2), iron)
			for i in 9:
				draw_rect(Rect2(3 + i, 10 - i, 3, 2), dark)
				draw_rect(Rect2(3 + i, 10 - i, 2, 1), edge)
		"wood_workshop":
			draw_rect(Rect2(5, 12, 22, 3), ink)
			draw_rect(Rect2(6, 13, 20, 2), dark)
			for y in [2, 6, 10]:
				draw_rect(Rect2(1, y, 30, 3), oak)
				draw_rect(Rect2(1, y, 30, 1), edge)
			draw_rect(Rect2(3, 3, 5, 10), ink)
			draw_rect(Rect2(4, 3, 3, 8), iron)
			draw_rect(Rect2(10, 4, 19, 6), ink)
			draw_rect(Rect2(11, 5, 17, 4), edge)
			draw_rect(Rect2(21, 2, 2, 11), ink)
			draw_rect(Rect2(22, 3, 2, 9), iron)
			for y in range(4, 12, 2):
				draw_rect(Rect2(24, y, 1, 1), Color.WHITE)
			draw_rect(Rect2(20, 10, 5, 3), ink)
			draw_rect(Rect2(21, 11, 3, 1), Color("ed8043"))
		"wood_storehouse":
			draw_rect(Rect2(9, 7, 14, 8), ink)
			for y in [9, 11, 13]:
				draw_rect(Rect2(10, y, 11, 1), edge)
				draw_rect(Rect2(11, y + 1, 11, 1), oak)
			for x in [2, 26]:
				draw_rect(Rect2(x, 9, 4, 3), ink)
				draw_rect(Rect2(x + 1, 9, 2, 2), edge)
			draw_rect(Rect2(0, 1, 32, 7), ink)
			for y in [2, 5]:
				draw_rect(Rect2(1, y, 30, 2), Color("387079"))
				draw_rect(Rect2(1, y, 30, 1), Color("76b6ab"))
				for x in range(4 + y, 31, 7):
					draw_rect(Rect2(x, y, 1, 2), Color("27485b"))


## Dashes instead of a solid line: a blueprint and a finished building can share
## a sprite, so the outline carries the difference at a glance.
func _draw_dashed_rect(rect: Rect2, color: Color) -> void:
	var corners: Array[Vector2] = [
		rect.position,
		Vector2(rect.end.x, rect.position.y),
		rect.end,
		Vector2(rect.position.x, rect.end.y),
	]
	for i in 4:
		_draw_dashed_line(corners[i], corners[(i + 1) % 4], color)


func _draw_dashed_line(from: Vector2, to: Vector2, color: Color) -> void:
	var total: float = from.distance_to(to)
	if total <= 0.0:
		return
	var dir: Vector2 = (to - from) / total
	var travelled: float = 0.0
	while travelled < total:
		var seg: float = minf(BLUEPRINT_DASH, total - travelled)
		draw_line(from + dir * travelled, from + dir * (travelled + seg), color, 1.0)
		travelled += BLUEPRINT_DASH * 2.0
