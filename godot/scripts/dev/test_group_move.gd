extends SceneTree
## Controlled Linux X11 fixture, not a natural start or Windows release.
## Run Godot 4.7.2 on an existing rendered X11 display:
## profile=$(mktemp -d /tmp/uf-group-move.XXXXXX)
## mkdir -p "$profile/godot/app_userdata/Unbroken Frontier"
## XDG_DATA_HOME="$profile" godot --rendering-method gl_compatibility \
##   --resolution 900x600 --fixed-fps 60 --path godot \
##   --script res://scripts/dev/test_group_move.gd
const Fixture := preload("res://scenes/dev/production_test.tscn")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if DisplayServer.get_name() != "X11" or Guard.exact_home("uf-group-move.") == "":
		printerr("Use an X11 display and a fresh isolated profile.")
		quit(1)
		return
	var fixture := Fixture.instantiate()
	fixture.set_script(ControlledSelection)
	var old := fixture.get_node("ProductionDriver")
	fixture.remove_child(old)
	old.free()
	fixture.add_child(Probe.new())
	root.add_child(fixture)

## Selection UI is tested by its own suite, not simulated as box selection here.
class ControlledSelection extends "res://scripts/dev/colony_exploration.gd":
	var fixture_ids: Array[String] = []
	func selected_colonist_ids() -> Array[String]:
		return fixture_ids.duplicate()

class Probe extends "res://scripts/dev/production_driver.gd":
	func _dispatch() -> void:
		await check_group()
		print("GROUP_MOVE result %d/%d" % [_passed_count(), (_report["checks"] as Dictionary).size()])
		get_tree().quit(0 if _all_checks_ok() else 1)

	func click_at(point: Vector2) -> void:
		for down in [true, false]:
			var ev := InputEventMouseButton.new()
			ev.button_index = MOUSE_BUTTON_RIGHT
			ev.position = point
			ev.global_position = point
			ev.pressed = down
			get_viewport().push_input(ev, true)
			await _wait_frames(1)

	func screen_at(tile: Vector2i) -> Vector2:
		return get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(tile)

	func check_group() -> void:
		_check("rendered viewport", get_viewport().get_visible_rect().size == Vector2(900, 600))
		if not await _prepare_world("group_move_fixture"):
			_check("fresh group fixture", false)
			return
		_controller.call("set_simulation_paused", true)
		var hud: Node = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		var ids: Array = _controller.call("colonist_ids")
		var group: Array[String] = [str(ids[1]), str(ids[0]), str(ids[0])]
		_controller.set("fixture_ids", group)
		var actors: Node = _controller.get_node("Colonists")
		var a: Node = actors.get_child(0)
		var b: Node = actors.get_child(1)
		var start_a: Vector2i = a.call("world_tile")
		var start_b: Vector2i = b.call("world_tile")
		var center := Vector2i(4, 3)
		_focus(center)
		await _wait_frames(10)
		var payload: Dictionary = _controller.call("context_actions_at_screen", screen_at(center))
		_check("click is visible plain ground", payload["target"].get("kind") == "tile"
			and payload["target"].get("visible") and payload["target"].get("walkable")
			and (payload["actions"] as Array).is_empty(), str(payload))
		var walls: Array[Vector2i] = [center + Vector2i.UP]
		var wall := _place_finished("wood_wall", walls)
		_check("a real adjacent slot is blocked", not wall.is_empty()
			and not _controller.call("is_tile_walkable", walls[0]))
		await click_at(screen_at(center))
		var a_goal: Vector2i = a.get("path_goal_tile")
		var b_goal: Vector2i = b.get("path_goal_tile")
		_check("one real right-click orders both and selects distinct visible slots",
			a.get("has_move_target") and b.get("has_move_target") and a_goal == center
			and a_goal != b_goal and b_goal != walls[0]
			and _controller.call("tile_state", b_goal) == ExplorationScript.VISIBLE,
			str([a_goal, b_goal]))
		if not a.get("has_move_target") or not b.get("has_move_target"):
			return
		var bad := Vector2i(20, 20)
		_focus(bad)
		await _wait_frames(10)
		await click_at(screen_at(bad))
		_check("fog right-click never replaces the active formation order",
			_controller.call("tile_state", bad) != ExplorationScript.VISIBLE
			and a.get("path_goal_tile") == a_goal and b.get("path_goal_tile") == b_goal)
		hud.call("close_context_menu")
		_focus(center)
		_controller.call("set_simulation_paused", false)
		for i in 450:
			await _wait_frames(1)
			if not a.get("has_move_target") and not b.get("has_move_target"):
				break
		_check("both arrive on distinct real cells", a.call("world_tile") == a_goal
			and b.call("world_tile") == b_goal and a_goal != start_a and b_goal != start_b,
			str([a.call("world_tile"), b.call("world_tile")]))
		var storage := _place_finished("wood_storage", [Vector2i(3, 4), Vector2i(5, 4), Vector2i(3, 5)])
		var pile := Vector2i(4, 4)
		var seed: Dictionary = _controller.call("debug_add_ground_items", pile, "wood.log", 1)
		_check("controlled wood is available for ordinary post-move work", not storage.is_empty() and seed.get("ok", false), str(seed))
		_controller.call("set_work_priority", str(ids[0]), "hauling", 3)
		var colony: Object = _controller.call("colony_object")
		for i in 450:
			await _wait_frames(1)
			if int(colony.call("storage_total", storage, "wood.log")) == 1:
				break
		_check("ordinary hauling resumes without a subsequent player move",
			int(colony.call("storage_total", storage, "wood.log")) == 1)
		var stove := _place_finished("wood_cookstove", [Vector2i(3, 5), Vector2i(5, 5), Vector2i(6, 3)])
		_check("controlled stove exists", not stove.is_empty())
		if stove.is_empty():
			return
		var stove_tile: Vector2i = colony.call("building_origin", stove)
		_focus(stove_tile)
		await _wait_frames(8)
		await click_at(screen_at(stove_tile))
		var rows: Array = hud.call("context_menu_actions")
		_check("multi-selection still opens original cooking order menu",
			hud.call("context_menu_open") and rows.any(func(row): return row.get("id") == "production_1"),
			str(rows))
