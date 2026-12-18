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
	if "--measure-blocked-group" in OS.get_cmdline_user_args():
		var group_root := fixture.get_node("Colonists")
		for index in range(2, 24):
			var actor := group_root.get_child(0).duplicate()
			actor.name = "Colonist%d" % index
			group_root.add_child(actor)
	var old := fixture.get_node("ProductionDriver")
	fixture.remove_child(old)
	old.free()
	fixture.add_child(Probe.new())
	root.add_child(fixture)

## Selection UI is tested by its own suite, not simulated as box selection here.
class ControlledSelection extends "res://scripts/dev/colony_exploration.gd":
	var fixture_ids: Array[String] = []
	var track_group_probes := false
	var path_probes := 0
	var path_time_us := 0
	func find_path(start: Vector2i, goal: Vector2i, budget: int = -1) -> Dictionary:
		if not track_group_probes:
			return super.find_path(start, goal, budget)
		var tick := Time.get_ticks_usec()
		var result := super.find_path(start, goal, budget)
		path_probes += 1
		path_time_us += Time.get_ticks_usec() - tick
		return result
	func selected_colonist_ids() -> Array[String]:
		return fixture_ids.duplicate()

class Probe extends "res://scripts/dev/production_driver.gd":
	func _dispatch() -> void:
		if "--measure-blocked-group" in OS.get_cmdline_user_args():
			await check_closed_group()
		else:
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
		var already_here: Dictionary = _controller.call("command_formation_move", group, center)
		_check("actors already occupying formation cells are not moved or counted",
			(already_here["destinations"] as Dictionary).is_empty() and int(already_here["requested"]) == 2
			and int(already_here.get("already_in_position", 0)) == 2
			and not a.get("has_move_target") and not b.get("has_move_target"),
			str(already_here))
		var feedback_tile := Vector2i(32767, 32767)
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				var candidate := center + Vector2i(dx, dy)
				var distance_a := (candidate - a_goal).abs()
				var distance_b := (candidate - b_goal).abs()
				if candidate in [a_goal, b_goal] or distance_a.x + distance_a.y > 2 or distance_b.x + distance_b.y > 2:
					continue
				var option: Dictionary = _controller.call("context_actions_at_screen", screen_at(candidate))
				var target: Dictionary = option.get("target", {})
				if target.get("kind") == "tile" and target.get("visible") and target.get("walkable") \
						and (option.get("actions", []) as Array).is_empty():
					feedback_tile = candidate
					break
			if feedback_tile.x != 32767:
				break
		if feedback_tile.x != 32767:
			await click_at(screen_at(feedback_tile))
		_check("real repeat right-click confirms the group is already in position",
			feedback_tile.x != 32767 and _controller.call("toast_text") == tr("Selected colonists are already in position")
			and not a.get("has_move_target") and not b.get("has_move_target"))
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
		hud.call("close_context_menu")
		var one: Array[String] = [str(ids[0])]
		_controller.set("fixture_ids", one)
		_controller.call("select_colonist", 0)
		var ordinary := Vector2i(4, 2)
		if not _controller.call("is_tile_walkable", ordinary):
			ordinary = Vector2i(4, 5)
		_focus(ordinary)
		await _wait_frames(8)
		var one_payload: Dictionary = _controller.call("context_actions_at_screen", screen_at(ordinary))
		await click_at(screen_at(ordinary))
		_check("single selection still uses exact ordinary mouse movement",
			one_payload["target"].get("kind") == "tile" and a.get("has_move_target")
			and a.get("path_goal_tile") == ordinary and not b.get("has_move_target"),
			str(one_payload))

	## Instrument the actual navigation facade, not a simulated route rejection.
	## Twenty-four actors start at one controlled point, behind real barriers.
	func check_closed_group() -> void:
		if not await _prepare_world("group_budget_fixture"):
			_check("fresh budget fixture", false)
			return
		_controller.call("set_simulation_paused", true)
		var hud: Node = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		var ids: Array = _controller.call("colonist_ids")
		_check("real actor IDs registered", ids.size() == 24, str(ids))
		var origin := Vector2i(1, 1)
		for index in ids.size():
			_controller.call("debug_move_colonist_keep_work", index, ExplorationScript.tile_center_world(origin))
		_controller.get("fog").call("refresh_visible")
		_controller.call("select_colonist", 23)
		var preexisting := Vector2i(4, 4)
		_check("last actor holds a preexisting manual order",
			bool(_controller.call("command_selected_move", ExplorationScript.tile_center_world(preexisting))))
		_controller.call("select_colonist", 0)
		var blocked := 0
		var built := 0
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				if dx == 0 and dy == 0:
					continue
				var cell := origin + Vector2i(dx, dy)
				if _controller.call("is_tile_walkable", cell):
					var placed: Dictionary = _controller.call("place_building", "wood_wall", cell)
					if placed.get("ok", false):
						built += 1
				if not _controller.call("is_tile_walkable", cell):
					blocked += 1
		_check("real walls enclose the group", blocked == 8 and built > 0, str([blocked, built]))
		var center := Vector2i(4, 3)
		_focus(center)
		await _wait_frames(8)
		var payload: Dictionary = _controller.call("context_actions_at_screen", screen_at(center))
		_check("unreachable click is visible open ground", payload["target"].get("kind") == "tile"
			and payload["target"].get("visible") and payload["target"].get("walkable")
			and (payload["actions"] as Array).is_empty(), str(payload))
		var observed: Array[int] = []
		for size in [2, 8, 24]:
			var selected: Array[String] = []
			selected.assign(ids.slice(0, size))
			_controller.set("fixture_ids", selected)
			_controller.set("path_probes", 0)
			_controller.set("path_time_us", 0)
			_controller.set("track_group_probes", true)
			# Time press/release without artificial frame waits in the measurement.
			var click_start := Time.get_ticks_usec()
			for down in [true, false]:
				var ev := InputEventMouseButton.new()
				ev.button_index = MOUSE_BUTTON_RIGHT
				ev.position = screen_at(center)
				ev.global_position = ev.position
				ev.pressed = down
				get_viewport().push_input(ev, true)
			var click_us := Time.get_ticks_usec() - click_start
			_controller.set("track_group_probes", false)
			var probes: int = _controller.get("path_probes")
			observed.append(probes)
			print("GROUP_BUDGET requested=%d probes=%d path_us=%d click_us=%d" % [
				size, probes, _controller.get("path_time_us"), click_us])
		var moves: Array[String] = []
		for actor in _controller.get_node("Colonists").get_children():
			if bool(actor.get("has_move_target")):
				moves.append(str(actor.get("stable_id")))
		_check("blocked actors keep their prior orders without false assignments",
			moves == [str(ids[23])]
			and _controller.get_node("Colonists").get_child(23).get("path_goal_tile") == preexisting,
			str(moves))
		_check("every click uses the group-wide cap", observed == [12, 16, 16], str(observed))
