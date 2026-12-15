extends SceneTree

## Run: godot --headless --path godot --script res://scripts/dev/test_colonist_path_time.gd
const Actor = preload("res://scripts/dev/colonist.gd")
const Grid = preload("res://scripts/world/exploration_state.gd")

var failures: int = 0
var checks: int = 0


class BlockedEdge:
	extends RefCounted

	var replans: int = 0
	var blocked: bool = false

	func tile_walkability(tile: Vector2i) -> Dictionary:
		return {"available": true, "walkable": not blocked or tile != Vector2i(2, 0)}

	func safe_forage_cell(tile: Vector2i, _from: Vector2i) -> bool:
		return not blocked or tile != Vector2i(2, 0)

	func find_path(_from: Vector2i, _goal: Vector2i, _budget: int) -> Dictionary:
		replans += 1
		return {"ok": false}


func _initialize() -> void:
	var path: Array = []
	for x in range(17):
		path.append(Vector2i(x, 0))
	for fps in [30, 60]:
		for speed in [1, 2, 3]:
			var worker := Actor.new()
			var origin: Vector2 = Grid.tile_center_world(path.front())
			worker.global_position = origin
			worker.command_path(path, Grid.tile_center_world(path.back()), path.back())
			for frame in range(int(float(fps) / speed)):
				worker.simulate(float(speed) / fps)
			var dx: float = worker.global_position.x - origin.x
			_check(absf(dx - 96.0) < 0.01, "%d FPS %dx: %.4f px in 1 sim s" % [fps, speed, dx])
			worker.free()

	_test_boundaries()
	_test_next_edge(Vector2i(2, 0), false)
	_test_next_edge(Vector2i(2, 1), false)
	_test_next_edge(Vector2i(2, 0), true)
	_test_arrival()
	print("[COLONIST_PATH_TIME] checks=%d failed=%d" % [checks, failures])
	quit(1 if failures else 0)


func _test_boundaries() -> void:
	# Negative chunk boundary, then a turn: only the remaining 3.2 px go north.
	var worker := Actor.new()
	worker.global_position = Grid.tile_center_world(Vector2i(-1, 0))
	var route := [Vector2i(-1, 0), Vector2i.ZERO, Vector2i.UP]
	var goal: Vector2 = Grid.tile_center_world(Vector2i.UP)
	worker.command_path(route, goal, Vector2i.UP)
	worker.simulate(0.1)
	worker.simulate(0.1)
	var corner: Vector2 = Grid.tile_center_world(Vector2i.ZERO)
	_check(worker.global_position.distance_to(corner + Vector2.UP * 3.2) < 0.001, "carry through turn")
	var paused: Vector2 = worker.global_position
	worker.simulate(0.0)
	_check(worker.global_position == paused, "pause banks no movement")
	worker.simulate(0.1)
	worker.simulate(0.1)
	_check(worker.global_position == goal and not worker.has_move_target, "stop at final goal")

	var line := [Vector2i.ZERO, Vector2i.RIGHT, Vector2i(2, 0)]
	var end: Vector2 = Grid.tile_center_world(line.back())
	worker.global_position = corner
	worker.command_path(line, end, line.back())
	worker.simulate(1.0)
	_check(worker.global_position == Grid.tile_center_world(Vector2i.RIGHT)
		and worker.has_move_target, "large tick retains waypoint bound")
	worker.free()


func _test_next_edge(goal: Vector2i, rescue: bool) -> void:
	# Block (2,0) after departure. For (2,1) this is the diagonal's side
	# tile, not the destination. A rescue must not try unrestricted A*.
	var worker := Actor.new()
	var nav := BlockedEdge.new()
	worker.navigation_client = nav
	worker.global_position = Grid.tile_center_world(Vector2i.ZERO)
	var line := [Vector2i.ZERO, Vector2i.RIGHT, goal]
	var end: Vector2 = Grid.tile_center_world(goal)
	if rescue:
		worker.command_work_path(line, end, goal, "emergency_forage", Vector2i(3, 0), "", "")
	else:
		worker.command_path(line, end, goal)
	worker.simulate(0.1)
	nav.blocked = true
	worker.simulate(0.1)
	_check(worker.global_position == Grid.tile_center_world(Vector2i.RIGHT)
		and not worker.has_move_target, "stop before blocked edge to %s rescue=%s" % [goal, rescue])
	if rescue:
		_check(nav.replans == 0 and not worker.has_work_target
			and worker.take_abort_reason() == "unsafe berry route", "rescue cannot replan through danger")
	else:
		_check(nav.replans == 1, "single replan for blocked edge to %s" % goal)
	worker.free()


func _test_arrival() -> void:
	var worker := Actor.new()
	var line := [Vector2i.ZERO, Vector2i.RIGHT, Vector2i(2, 0)]
	var end: Vector2 = Grid.tile_center_world(line.back())
	worker.global_position = Grid.tile_center_world(Vector2i.ZERO)
	worker.command_work_path(line, end, line.back(), "mine", Vector2i(3, 0), "", "")
	for frame in range(3):
		worker.simulate(0.1)
	_check(worker.has_move_target and worker.work_progress == 0.0, "no work in transit")
	worker.simulate(0.1)
	_check(worker.global_position == end and is_equal_approx(worker.work_progress, 0.1),
		"arrival credits exactly one ordinary work tick")
	worker.free()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", label)
