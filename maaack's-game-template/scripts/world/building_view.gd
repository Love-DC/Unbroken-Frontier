extends Node2D

## MVP-02C-A building view: the smallest thing that makes placement visible.
##
## Deliberately dumb: it reads ColonyState and draws rectangles. It owns no
## state, never mutates the colony and has no idea what a building does. When a
## real art pipeline lands this node is replaced, not extended.
##
## Redraws only when the colony's placement signature changes, so an idle scene
## does not repaint every frame.

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ResearchTreeScript = preload("res://scripts/world/research_tree.gd")

const TILE_SIZE: int = 16

const BODY_COLOR := Color(0.55, 0.38, 0.22)
const BODY_DIM := Color(0.42, 0.29, 0.17)
const BORDER_COLOR := Color(0.22, 0.15, 0.09)
const STATION_COLOR := Color(0.35, 0.85, 0.95)
const GENERATOR_COLOR := Color(0.36, 0.58, 0.32)
const CONDUIT_COLOR := Color(0.70, 0.72, 0.76)

var _colony: Object = null
var _signature: String = ""

## How many buildings the last _draw() painted. Test-facing only.
var drawn_buildings: int = 0

## Origins painted by the last _draw(), in draw order. Test-facing only: it lets a
## test prove the view followed a slot switch even when the building ids match.
var drawn_origins: Array = []

## Number of _draw() calls so far. Test-facing only.
var draw_calls: int = 0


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


func _draw() -> void:
	# Reset before anything else: these describe this frame, not the node's history.
	drawn_buildings = 0
	drawn_origins.clear()
	draw_calls += 1
	if _colony == null:
		return
	for building_id in _colony.call("building_ids"):
		var record: Dictionary = _colony.call("get_building", str(building_id))
		if record.is_empty():
			continue
		var type_id: String = str(record.get("type", ""))
		var origin := Vector2i(int(record.get("x", 0)), int(record.get("y", 0)))
		_draw_building(type_id, origin)
		drawn_buildings += 1
		drawn_origins.append(origin)
		var station: Vector2i = _colony.call("building_interact_tile", str(building_id))
		# Interaction cell: outline only, so the floor stays readable.
		draw_rect(Rect2(station.x * TILE_SIZE + 2, station.y * TILE_SIZE + 2, TILE_SIZE - 4, TILE_SIZE - 4), STATION_COLOR, false, 1.5)


func _draw_building(type_id: String, origin: Vector2i) -> void:
	var size: Vector2i = BuildingTypesScript.footprint(type_id)
	var rect := Rect2(origin.x * TILE_SIZE, origin.y * TILE_SIZE, size.x * TILE_SIZE, size.y * TILE_SIZE)
	match type_id:
		BuildingTypesScript.TYPE_RESEARCH_BENCH:
			_draw_bench(rect)
		BuildingTypesScript.TYPE_BASIC_GENERATOR:
			draw_rect(rect, GENERATOR_COLOR, true)
			draw_rect(Rect2(rect.position + Vector2(3, 3), rect.size - Vector2(6, 6)), BODY_DIM, true)
			draw_rect(rect, BORDER_COLOR, false, 1.0)
			draw_line(rect.position + Vector2(5, rect.size.y * 0.5), rect.position + Vector2(rect.size.x - 5, rect.size.y * 0.5), Color(0.85, 0.9, 0.75), 2.0)
		BuildingTypesScript.TYPE_POWER_CONDUIT:
			draw_rect(rect, BORDER_COLOR, true)
			var center := rect.position + rect.size * 0.5
			draw_line(Vector2(center.x, rect.position.y), Vector2(center.x, rect.end.y), CONDUIT_COLOR, 3.0)
			draw_line(Vector2(rect.position.x, center.y), Vector2(rect.end.x, center.y), CONDUIT_COLOR, 3.0)
		_:
			draw_rect(rect, BODY_COLOR, true)
			draw_rect(rect, BORDER_COLOR, false, 1.0)


func _draw_bench(rect: Rect2) -> void:
	draw_rect(rect, BODY_COLOR, true)
	# A darker top strip reads as a desk surface without needing a texture.
	draw_rect(Rect2(rect.position, Vector2(rect.size.x, 4)), BODY_DIM, true)
	draw_rect(rect, BORDER_COLOR, false, 1.0)
