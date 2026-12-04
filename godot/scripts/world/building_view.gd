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

const TEXTURES: Dictionary = {
	"research_bench": RESEARCH_BENCH_TEXTURE,
}

## Imported and registered, but deliberately not paintable yet: BuildingTypes has
## no footprint or behaviour for them, so painting them would fake a building
## that cannot be built. They stay listed so a later slice can enable them by
## adding the type to BuildingTypes, not by re-importing art.
const REGISTERED_NOT_PAINTED: Dictionary = {
	"wood_wall": "res://assets/art/buildings/wood_wall.png",
	"wood_door": "res://assets/art/buildings/wood_door.png",
}

const STATION_COLOR := Color(0.35, 0.85, 0.95)
const MISSING_ART_COLOR := Color(0.55, 0.38, 0.22)

var _colony: Object = null
var _signature: String = ""

## How many buildings the last _draw() painted. Test-facing only.
var drawn_buildings: int = 0

## How many of those used a real sprite texture; the rest fell back to a
## rectangle. Test-facing only, so a test can prove the art is actually used.
var drawn_sprite_buildings: int = 0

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
	var parts: Array = []
	for building_id in _colony.call("building_ids"):
		var record: Dictionary = _colony.call("get_building", str(building_id))
		if record.is_empty():
			continue
		parts.append("%s:%s:%d,%d" % [
			str(building_id),
			str(record.get("type", "")),
			int(record.get("x", 0)),
			int(record.get("y", 0)),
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
		})

	# Pass 1: every sprite. Pass 2: every interaction outline. Splitting the passes
	# keeps a sprite from covering a neighbouring building's marker.
	for frame in frames:
		_draw_building(str(frame["type"]), frame["origin"])
	for frame in frames:
		var station: Vector2i = _colony.call("building_interact_tile", str(frame["id"]))
		draw_rect(
			Rect2(station.x * TILE_SIZE + 2, station.y * TILE_SIZE + 2, TILE_SIZE - 4, TILE_SIZE - 4),
			STATION_COLOR, false, 1.5
		)


func _draw_building(type_id: String, origin: Vector2i) -> void:
	var rect: Rect2 = building_rect(type_id, origin)
	var tex: Texture2D = texture_for(type_id)
	if tex != null:
		draw_texture_rect(tex, rect, false)
		drawn_sprite_buildings += 1
		drawn_texture_paths.append(tex.resource_path)
	else:
		# A type without art still shows its footprint, so a data-driven placement
		# mistake stays visible instead of silently invisible.
		draw_rect(rect, MISSING_ART_COLOR, true)
		drawn_texture_paths.append("")
	drawn_buildings += 1
	drawn_origins.append(origin)
