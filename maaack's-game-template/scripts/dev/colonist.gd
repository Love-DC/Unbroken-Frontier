extends Node2D
class_name Colonist

## Minimal placeholder colonist: selectable, movable, draws a visible marker.
## No AI, no needs, no pathfinding (per MVP-01 spec).

const TILE_SIZE: int = 16

@export var move_speed: float = 96.0

var display_name: String = "Colonist"
var move_target: Vector2 = Vector2.ZERO
var has_move_target: bool = false
var selected: bool = false

var _marker: Polygon2D = null
var _ring: Line2D = null


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-mvp-speed="):
			move_speed = float(arg.substr(15))
	_build_marker()
	update_marker()


func _build_marker() -> void:
	_marker = Polygon2D.new()
	var pts := PackedVector2Array()
	for i in 8:
		var a: float = TAU * float(i) / 8.0
		pts.append(Vector2(cos(a), sin(a)) * 11.0)
	_marker.polygon = pts
	_marker.color = Color(0.95, 0.55, 0.20, 1.0)
	add_child(_marker)

	_ring = Line2D.new()
	_ring.width = 2.0
	var ring_pts := PackedVector2Array()
	for i in 16:
		var a: float = TAU * float(i) / 16.0
		ring_pts.append(Vector2(cos(a), sin(a)) * 15.0)
	ring_pts.append(ring_pts[0])
	_ring.points = ring_pts
	_ring.visible = false
	add_child(_ring)


func update_marker() -> void:
	if _ring != null:
		_ring.visible = selected
		_ring.default_color = Color(1.0, 1.0, 1.0, 1.0) if selected else Color(0, 0, 0, 0)
	if _marker != null:
		_marker.color = Color(1.0, 0.85, 0.35) if selected else Color(0.95, 0.55, 0.20)


func set_selected(value: bool) -> void:
	selected = value
	update_marker()


func command_move(world_pos: Vector2) -> void:
	move_target = world_pos
	has_move_target = true


func stop() -> void:
	has_move_target = false


func set_move_speed(value: float) -> void:
	move_speed = maxf(1.0, value)


func _process(delta: float) -> void:
	if not has_move_target:
		return
	var to_target: Vector2 = move_target - global_position
	var dist: float = to_target.length()
	if dist <= 1.0:
		global_position = move_target
		has_move_target = false
		return
	var step: float = minf(move_speed * delta, dist)
	global_position += to_target.normalized() * step


func world_tile() -> Vector2i:
	return Vector2i(int(floor(global_position.x / float(TILE_SIZE))), int(floor(global_position.y / float(TILE_SIZE))))
