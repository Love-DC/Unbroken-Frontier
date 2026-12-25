extends Node2D

const Exploration = preload("res://scripts/world/exploration_state.gd")
var controller: Object = null
var _had_living_threats: bool = false

func refresh_threats(has_living_threats: bool) -> void:
	# Preserve normal animation/fog updates while threats exist, plus one
	# final redraw to clear the previous canvas when the last one disappears.
	if has_living_threats or _had_living_threats:
		queue_redraw()
	_had_living_threats = has_living_threats

func _draw() -> void:
	if controller == null or not is_instance_valid(controller):
		return
	var colony: Object = controller.call("colony_object")
	if colony == null:
		return
	for row in colony.call("living_monsters"):
		var tile := Vector2i(int(row["x"]), int(row["y"]))
		if int(controller.call("tile_state", tile)) != Exploration.VISIBLE:
			continue
		var center: Vector2 = Exploration.tile_center_world(tile)
		draw_circle(center, 6.0, Color("362337"))
		draw_colored_polygon(PackedVector2Array([center + Vector2(-5, 2), center + Vector2(0, -7), center + Vector2(5, 2), center + Vector2(0, 5)]), Color("a7619d"))
		draw_circle(center + Vector2(-2, -1), 1.0, Color("f9c0ff"))
		draw_circle(center + Vector2(2, -1), 1.0, Color("f9c0ff"))
		draw_rect(Rect2(center + Vector2(-7, -10), Vector2(14, 2)), Color("362337"))
		draw_rect(Rect2(center + Vector2(-7, -10), Vector2(14.0 * float(row["hp"]) / 48.0, 2)), Color("e56c77"))
