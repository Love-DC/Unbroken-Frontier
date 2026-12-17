extends SceneTree

## Use a new uf-walk-queue-* XDG_DATA_HOME/APPDATA; run rendered at 900×600.
const Fixture := preload("res://scenes/dev/production_test.tscn")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var win := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if win else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if win else "godot") + "/app_userdata/Unbroken Frontier")
	if DisplayServer.get_name() == "headless" or not home.is_absolute_path() or home != home.simplify_path() \
			or not home.get_file().begins_with("uf-walk-queue-") \
			or (app.to_lower() != expected.to_lower() if win else app != expected) \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var f := Fixture.instantiate()
	var old := f.get_node("ProductionDriver")
	f.remove_child(old)
	old.free()
	f.add_child(Probe.new())
	root.add_child(f)

class Probe extends "res://scripts/dev/production_driver.gd":
	var actor: Node
	var hud: Node
	var points: Array[Vector2i] = []
	var trace_mouse := false
	var trace_before_toast := ""

	func _dispatch() -> void:
		await exercise()
		var total := (_report["checks"] as Dictionary).size()
		print("UF_WALK_QUEUE passed=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() and total == 17 else 1)

	func mouse(tile: Vector2i, shift: bool = false) -> void:
		_focus(tile)
		await _wait_frames(3)
		var pos: Vector2 = get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(tile)
		if trace_mouse:
			var hit: Dictionary = _controller.call("world_hit_at_screen", pos)
			var ctx: Dictionary = _controller.call("context_actions_for_target", hit)
			var hover: Control = get_viewport().gui_get_hovered_control()
			trace_before_toast = _controller.call("toast_text")
			var work_off := true
			for job in WorkSettingsScript.KNOWN_JOBS:
				work_off = work_off and _controller.call("get_work_priority", _colonist_id(0), str(job)) == 0
			var work_settings_present := is_instance_valid(_controller.get("work_settings"))
			print("Q10_INPUT ", {
				"exact_hit": hit.get("tile") == tile, "tile": hit.get("kind") == "tile",
				"visible": hit.get("visible"), "walkable": hit.get("walkable"),
				"plain": (ctx.get("actions", []) as Array).is_empty(), "in_window": get_viewport().get_visible_rect().has_point(pos),
				"actor_eligible": _controller.call("_walk_waypoint_actor_ok", actor, _colonist_id(0)),
				"actor_stopped": not actor.get("has_move_target") and not actor.get("has_work_target"),
				"work_settings_present": work_settings_present, "work_off": work_off,
				"paused": _controller.call("is_simulation_paused"),
				"selection_exact": _controller.call("selected_colonist_ids") == [_colonist_id(0)],
				"architect_closed": _controller.call("architect_status").get("state") == "closed",
				"world_map_closed": not _controller.call("_world_map_open"),
				"mouse_filter_stop": _controller.call("_world_pointer_blocks_selection", pos),
				"hover_is_control": is_instance_valid(hover)})
		for down in [true, false]:
			var event := InputEventMouseButton.new()
			event.button_index = MOUSE_BUTTON_RIGHT
			event.position = pos
			event.global_position = pos
			event.pressed = down
			event.shift_pressed = shift
			get_viewport().push_input(event, true)
			await _wait_frames(1)

	func pending() -> Array:
		var queues: Dictionary = _controller.get("_walk_waypoints")
		return queues.get(_colonist_id(0), [])

	func bare(tile: Vector2i) -> bool:
		_focus(tile)
		await _wait_frames(2)
		var pos: Vector2 = get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(tile)
		var hit: Dictionary = _controller.call("world_hit_at_screen", pos)
		var ctx: Dictionary = _controller.call("context_actions_for_target", hit)
		return hit.get("kind") == "tile" and hit.get("visible", false) and hit.get("walkable", false) \
			and (ctx.get("actions", []) as Array).is_empty()


	func failed_replacement(here: Vector2i, scout: Node) -> void:
		var sealed := Vector2i(32767, 32767)
		for dx in range(-5, 6):
			for dy in range(-5, 6):
				var center := here + Vector2i(dx, dy)
				if not await bare(center):
					continue
				var clear := true
				for point in points:
					if absi(point.x - center.x) <= 2 and absi(point.y - center.y) <= 2:
						clear = false
				if not clear or here.distance_to(center) < 3.0:
					continue
				sealed = center
				break
			if sealed.x != 32767:
				break
		if sealed.x == 32767:
			_check("wall fixture finds isolated bare ground", false)
			return
		var walls := 0
		for dx in range(-1, 2):
			for dy in range(-1, 2):
				if dx == 0 and dy == 0:
					continue
				var cell := sealed + Vector2i(dx, dy)
				if _controller.call("is_tile_walkable", cell):
					if not _place_finished("wood_wall", [cell]).is_empty():
						walls += 1
		var route: Dictionary = _controller.call("find_path", here, sealed, 4096)
		_check("actual walls sever route to still-visible walkable empty ground",
			walls > 0 and not route.get("ok", true) and await bare(sealed), str([sealed, walls, route]))
		await mouse(points[0])
		await mouse(points[4], true)
		await mouse(points[5], true)
		var prior: Array = pending().duplicate()
		var prior_goal: Vector2i = actor.get("path_goal_tile")
		await mouse(sealed)
		_check("a rejected plain single click leaves the active leg and both pending waypoints intact",
			actor.get("path_goal_tile") == prior_goal and pending() == prior and prior == [points[4], points[5]],
			str([prior_goal, actor.get("path_goal_tile"), prior, pending(), points]))
		var second_pos: Vector2i = scout.call("world_tile")
		_controller.call("debug_move_colonist_keep_work", 1, ExplorationScript.tile_center_world(sealed))
		_controller.call("select_colonist", 1)
		await mouse(points[3], true)
		var ids: Array[String] = [_colonist_id(0), _colonist_id(1)]
		var staged: Dictionary = _controller.get("_walk_waypoints")
		_check("trapped second colonist has a staged plan before partial group order", staged.get(ids[1], []) == [points[3]])
		_controller.call("_set_world_selection", ids, ids[0])
		await mouse(points[7])
		var after: Dictionary = _controller.get("_walk_waypoints")
		_check("partial group replacement only clears the actor with a genuine destination",
			bool(actor.get("has_move_target")) and not after.has(ids[0]) and after.get(ids[1], []) == [points[3]]
			and not scout.get("has_move_target"), str(after))
		_controller.call("select_colonist", 1)
		_controller.call("_cancel_selected_walk_waypoints", true)
		_controller.call("debug_move_colonist_keep_work", 1, ExplorationScript.tile_center_world(second_pos))
		_controller.call("select_colonist", 0)
		actor.call("stop")

	func exercise() -> void:
		if not await _prepare_world("controlled_walk_queue"):
			return
		_controller.call("set_simulation_paused", true)
		actor = _controller.get_node("Colonists").get_child(0)
		hud = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		var here: Vector2i = actor.call("world_tile")
		_controller.get("fog").call("refresh_visible")
		for dy in range(-4, 5):
			for dx in range(-4, 5):
				var tile := here + Vector2i(dx,dy)
				if dx * dx + dy * dy < 5 or _controller.call("tile_state", tile) != ExplorationScript.VISIBLE \
						or not _controller.call("is_tile_walkable", tile):
					continue
				var potential: Dictionary = _controller.call("find_path", here, tile, 4096)
				if not bool(potential.get("ok", false)):
					continue
				_focus(tile)
				await _wait_frames(2)
				var pos: Vector2 = get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(tile)
				var hit: Dictionary = _controller.call("world_hit_at_screen", pos)
				var ctx: Dictionary = _controller.call("context_actions_for_target", hit)
				if hit.get("kind") == "tile" and (ctx.get("actions", []) as Array).is_empty():
					points.append(tile)
				if points.size() == 8:
					break
			if points.size() == 8:
				break
		_check("real viewport with eight distinct visible bare ground destinations",
			get_viewport().get_visible_rect().size == Vector2(900, 600) and points.size() == 8)
		if points.size() < 8:
			return
		await mouse(points[0])
		_check("normal right-click immediately orders the first leg", actor.get("path_goal_tile") == points[0])
		await mouse(points[1], true)
		_check("Shift-right appends instead of replacing the active leg", actor.get("path_goal_tile") == points[0])
		_controller.call("set_simulation_paused", false)
		var first := false
		for i in range(360):
			await _wait_frames(1)
			first = first or actor.call("world_tile") == points[0]
			if actor.call("world_tile") == points[1] and not actor.get("has_move_target"):
				break
		_controller.call("set_simulation_paused", true)
		_check("walker reached both explicit waypoints in order", first and actor.call("world_tile") == points[1])
		if not _controller.has_method("_enqueue_walk_waypoint"):
			return
		await mouse(points[0])
		for i in range(2, 7):
			await mouse(points[i], true)
		_check("Shift queue is capped at four pending distinct waypoints", pending() == points.slice(2, 6))
		await mouse(points[5], true)
		_check("repeat of exact tail is idempotent", pending() == points.slice(2, 6))
		await mouse(points[7])
		await mouse(points[7])
		_check("ordinary right-click replaces without increasing queue or changing destination",
			pending().is_empty() and actor.get("path_goal_tile") == points[7])
		await mouse(points[0], true)
		var esc := InputEventKey.new()
		esc.keycode = KEY_ESCAPE
		esc.pressed = true
		get_viewport().push_input(esc, true)
		await _wait_frames(2)
		_check("Escape clears staged waypoints without pausing or changing a normal first leg",
			pending().is_empty() and not get_tree().paused and actor.get("path_goal_tile") == points[7])
		_controller.call("set_architect_category", "structure")
		var chosen: Dictionary = _controller.call("choose_building", "wood_wall")
		await mouse(points[2], true)
		_check("Shift right-click still backs out of building placement without queueing",
			chosen.get("ok", false) and pending().is_empty() and _controller.call("architect_status").get("state") == "menu")
		_controller.call("consume_architect_escape")
		actor.call("stop")
		# Only the distant scout sees this cell; positions are fixture controls.
		var origin: Vector2i = actor.call("world_tile")
		var scout := _controller.get_node("Colonists").get_child(1)
		var distant := origin + Vector2i(13, 0)
		_controller.call("debug_move_colonist_keep_work", 1, ExplorationScript.tile_center_world(distant))
		_controller.get("fog").call("refresh_visible")
		var hidden_node := Vector2i(32767,32767)
		for y in range(-3,4):
			for x in range(-3,4):
				var at := distant + Vector2i(x,y)
				if await bare(at):
					hidden_node = at
					break
			if hidden_node.x != 32767:
				break
		if hidden_node.x == 32767:
			return
		trace_mouse = true
		await mouse(hidden_node, true)
		trace_mouse = false
		var toast: String = _controller.call("toast_text")
		print("Q10_RESULT ", {"queued_exact": pending() == [hidden_node], "stopped": not actor.get("has_move_target"),
			"toast_changed": toast != trace_before_toast, "actor_or_gate_refused": toast == _controller.tr("Cannot queue this move now"),
			"ground_refused": toast == _controller.tr("Choose visible ground"),
			"selection_refused": toast == _controller.tr("Select one colonist to queue movement"),
			"scout_alone": distant.distance_to(hidden_node) < 8.0 and origin.distance_to(hidden_node) > 8.0})
		_check("currently visible scout waypoint is admitted without starting any path", pending() == [hidden_node]
			and not actor.get("has_move_target"))
		_controller.call("debug_move_colonist_keep_work", 1, ExplorationScript.tile_center_world(origin + Vector2i(1,0)))
		_controller.get("fog").call("refresh_visible")
		_controller.call("set_simulation_paused", false)
		await _wait_frames(45)
		_controller.call("set_simulation_paused", true)
		_check("losing the waypoint's visibility discards it without retargeting",
			_controller.call("tile_state", hidden_node) != ExplorationScript.VISIBLE and pending().is_empty()
			and not actor.get("has_move_target") and actor.call("world_tile") == origin)
		await failed_replacement(origin, scout)
		await mouse(points[0], true)
		await mouse(points[2], true)
		_controller.call("set_simulation_paused", false)
		var started := await _wait_until(func() -> bool: return actor.get("has_move_target"), 60)
		var before: Dictionary = _controller.get("_active_walk_waypoints")
		_check("a queued leg can start when there is no existing work and the actor is ready", started and before.has(_colonist_id(0)))
		var colony: Object = _controller.call("colony_object")
		colony.call("advance_food", 22000.0, [_colonist_id(0)])
		var hunger_started: bool = colony.call("should_seek_food", _colonist_id(0))
		await _wait_frames(45)
		_controller.call("set_simulation_paused", true)
		var active: Dictionary = _controller.get("_active_walk_waypoints")
		_check("urgent nutrition cancels pending and owned waypoint legs",
			hunger_started and pending().is_empty() and not active.has(_colonist_id(0)),
			"triggered=%s pending=%s active=%s" % [hunger_started, pending(), active.has(_colonist_id(0))])
