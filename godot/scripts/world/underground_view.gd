extends Node2D

## Only the authoritative discovered ledger is drawn, even when terrain is not
## currently visible; scanning reveals mineral coordinates, not surface fog.
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
var _colony: Object = null

func set_colony(colony: Object) -> void:
	if _colony != colony:
		_colony = colony
		queue_redraw()

func _draw() -> void:
	if _colony == null or not is_instance_valid(_colony):
		return
	for row in _colony.call("underground_deposits"):
		var tint := Color(0.94, 0.72, 0.30, 0.9) if int(row["ore_id"]) == 1 else Color(0.46, 0.84, 0.93, 0.9)
		for cell in row["cells"]:
			var tile := Vector2i(int(cell["x"]), int(cell["y"]))
			var center: Vector2 = ExplorationScript.tile_center_world(tile)
			var rect := Rect2(center - Vector2(6, 6), Vector2(12, 12))
			if int(cell["remaining"]) > 0:
				draw_rect(rect, tint, false, 1.5)
				draw_circle(center, 2.0, tint)
			else:
				draw_rect(rect, Color(0.45, 0.45, 0.45, 0.55), false, 1.0)
