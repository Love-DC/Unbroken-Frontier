extends SceneTree
## Controlled fixture, not a natural opening or a same-save first meal.
## Load real production scene/HUD, use its controlled completed beds, and
## inject viewport mouse events (not button signals or a direct bed command).
##
## Run on an existing Linux X11 test display, with a fresh disposable profile:
## profile=$(mktemp -d /tmp/uf-bed-order.XXXXXX)
## mkdir -p "$profile/godot/app_userdata/Unbroken Frontier"
## XDG_DATA_HOME="$profile" godot --rendering-method gl_compatibility \
##   --resolution 900x600 --fixed-fps 60 --path godot \
##   --script res://scripts/dev/test_chosen_bed_rest.gd
## Windows: fresh APPDATA + UF_CI_ISOLATED_PROFILE named uf-bed-order-*;
## pass -- --uf-bed-order-sleep-wake after the script path. See PR #887.
const Fixture := preload("res://scenes/dev/production_test.tscn")
const RestConfig := preload("res://scripts/world/rest_config.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	var windows := OS.get_name() == "Windows"
	var required := PackedStringArray(["--uf-bed-order-sleep-wake"]) if windows else PackedStringArray()
	if OS.get_cmdline_user_args() != required or not Guard.exact_native_window("uf-bed-order") \
			or DirAccess.dir_exists_absolute("user://saves"):
		printerr("UF_BED_ACTION_REFUSED: a fresh isolated native 900x600 profile is required.")
		quit(1)
		return
	TranslationServer.set_locale("en")
	var fixture := Fixture.instantiate()
	var old := fixture.get_node("ProductionDriver")
	fixture.remove_child(old)
	old.free()
	fixture.add_child(Probe.new())
	root.add_child(fixture)
class Probe extends "res://scripts/dev/production_driver.gd":
	func _dispatch() -> void:
		await exercise()
		# Allow the inherited worker queue to settle before Windows shutdown.
		await _wait_frames(60)
		var total := (_report["checks"] as Dictionary).size()
		var passed := _passed_count()
		print("BED_ACTION result %d/%d" % [passed, total])
		get_tree().quit(0 if total == 23 and passed == 23 and _all_checks_ok() else 1)
	func click(point: Vector2, button: int = MOUSE_BUTTON_LEFT) -> void:
		for down in [true, false]:
			var ev := InputEventMouseButton.new()
			ev.button_index = button
			ev.position = point
			ev.global_position = point
			ev.pressed = down
			ev.button_mask = (MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if down else 0
			get_viewport().push_input(ev, true)
			await _wait_frames(1)
	func point(tile: Vector2i) -> Vector2:
		return get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(tile)
	func item(hud: Node) -> Button:
		return search(hud.get_node("ContextMenu"))
	func search(node: Node) -> Button:
		if node is Button and node.text.contains("Rest in this bed"):
			return node
		for child in node.get_children():
			var button := search(child)
			if button != null:
				return button
		return null
	func exercise() -> void:
		_check("rendered 900x600 viewport", get_viewport().get_visible_rect().size == Vector2(900,600))
		if not await _prepare_world("bed_order_fixture"):
			_check("fixture was prepared", false)
			return
		_controller.call("set_simulation_paused", true)
		var hud: Node = _controller.get_node("HUD")
		hud.call("dismiss_guide")
		var actors: Node = _controller.get_node("Colonists")
		var a: Node = actors.get_child(0)
		var b: Node = actors.get_child(1)
		var here: Vector2i = a.call("world_tile")
		var candidates: Array[Vector2i] = []
		for radius in range(2, 7):
			for shift in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]:
				candidates.append(here + radius * shift)
		var bed_a := _place_finished("wood_bed", candidates)
		var bed_b := _place_finished("wood_bed", candidates)
		_check("two real finished beds", not bed_a.is_empty() and not bed_b.is_empty() and bed_a != bed_b)
		if bed_a.is_empty() or bed_b.is_empty():
			return
		var colony: Object = _controller.call("colony_object")
		var ids: Array = _controller.call("colonist_ids")
		var dest: Vector2i = colony.call("building_origin", bed_b)
		var first: Vector2i = colony.call("building_origin", bed_a)
		_controller.get("fog").call("refresh_visible")
		_focus(dest)
		await _wait_frames(8)
		_controller.call("clear_resident_selection")
		await click(point(dest), MOUSE_BUTTON_RIGHT)
		var bed_notes: Array = hud.call("context_menu_notes")
		_check("unselected pointer receives one actionable bed instruction, not a rest order",
			_controller.call("selected_colonist_ids").is_empty()
			and bed_notes.count(tr("Select one colonist to choose a bed")) == 1 and item(hud) == null)
		hud.call("close_context_menu")
		await click(point(here))
		await click(point(dest), MOUSE_BUTTON_RIGHT)
		_check("full-energy actor cannot order rest", item(hud) == null)
		hud.call("close_context_menu")
		var awake_seconds: float = (float(colony.call("energy_value", ids[0])) - 80.0) / RestConfig.DRAIN_PER_SIMULATED_SECOND
		colony.call("advance_energy", awake_seconds, [], ids, [])
		var before: float = colony.call("energy_value", ids[0])
		_check("energy drained by existing simulation rate", is_equal_approx(before, 80.0) and before < RestConfig.REST_END_THRESHOLD and before > RestConfig.REST_START_THRESHOLD)
		await click(point(dest), MOUSE_BUTTON_RIGHT)
		var button := item(hud)
		_check("real menu offers action on selected bed", button != null and button.is_visible_in_tree(),
			str(hud.call("context_menu_actions")))
		if button == null:
			return
		await click(button.get_global_rect().get_center())
		_check("real button chooses requested bed and not first bed",
			a.get("path_goal_tile") == dest and a.get("path_goal_tile") != first
			and a.get("work_source") == "chosen_bed_travel")
		var b_here: Vector2i = b.call("world_tile")
		await click(point(b_here))
		await click(point(dest), MOUSE_BUTTON_RIGHT)
		_check("second selected actor cannot claim reserved bed", item(hud) == null)
		hud.call("close_context_menu")
		# With a current movement order in place, becoming hungry while the
		# bed menu is open must reject the stale click without stopping it.
		_controller.call("select_colonist", 1)
		var b_plan := Vector2i.ZERO
		var has_move := false
		for step in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]:
			var next: Vector2i = b.call("world_tile") + step
			if next != first and next != dest and bool(_controller.call("command_selected_move", ExplorationScript.tile_center_world(next))):
				b_plan = next
				has_move = true
				break
		await click(point(first), MOUSE_BUTTON_RIGHT)
		var other_button := item(hud)
		_check("second actor can choose the other bed", other_button != null and other_button.is_visible_in_tree())
		if other_button != null:
			_controller.call("debug_set_food", str(ids[1]), 0.0)
			await click(other_button.get_global_rect().get_center())
			_check("stale hungry click cannot replace current work",
				has_move and b.get("work_source") == "manual"
				and b.get("has_move_target") and b.get("path_goal_tile") == b_plan)
		_controller.call("debug_set_food", str(ids[1]), 100.0)
		hud.call("close_context_menu")
		_controller.call("set_simulation_paused", false)
		for i in 270:
			await _wait_frames(1)
			if a.get("is_resting"):
				break
		_check("actor arrives and rests in chosen bed", a.get("is_resting") and a.call("world_tile") == dest,
			str([a.call("world_tile"), dest, a.get("work_source")]))
		var on_arrival: float = colony.call("energy_value", ids[0])
		await _wait_frames(40)
		_check("rest genuinely raises energy using real rates", float(colony.call("energy_value", ids[0])) > on_arrival, str([on_arrival, colony.call("energy_value", ids[0])]))
		_controller.call("set_simulation_paused", true)
		_controller.call("select_colonist", 1)
		_check("blocked test actor starts outside target bed", b.call("world_tile") != first)
		_focus(first)
		await _wait_frames(8)
		await click(point(first), MOUSE_BUTTON_RIGHT)
		var blocked_button := item(hud)
		_check("real menu can start still-reachable route", blocked_button != null and blocked_button.is_visible_in_tree(), str(hud.call("context_menu_actions")))
		if blocked_button == null:
			return
		await click(blocked_button.get_global_rect().get_center())
		_check("second actor has started travel", b.get("work_source") == "chosen_bed_travel" and b.get("has_move_target"))
		var walls := 0
		for dy in range(-1, 3):
			for dx in range(-1, 2):
				if dx == 0 and dy in [0, 1]:
					continue
				var block: Vector2i = first + Vector2i(dx,dy)
				if not bool(_controller.call("is_tile_walkable", block)):
					walls += 1
					continue
				var result: Dictionary = _controller.call("place_building", "wood_wall", block)
				if result.get("ok", false) and not bool(_controller.call("is_tile_walkable", block)):
					walls += 1
				else:
					print("BED_BLOCK cannot build ", block, " ", result)
		_check("completed walls enclose the requested bed", walls == 10, str(walls))
		if walls != 10:
			return
		_controller.call("set_simulation_paused", false)
		for i in 600:
			await _wait_frames(1)
			if not b.get("has_move_target"):
				break
		_check("real recalculation aborts before target", not b.get("has_move_target") and b.call("world_tile") != first, str([b.call("world_tile"), first, b.get("path_failure")]))
		await _wait_frames(15)
		_check("explicit bed failure clears the order without forcing floor rest",
			not b.get("is_resting") and not colony.call("should_rest", ids[1])
			and b.get("work_source") != "chosen_bed_travel",
			str([b.get("is_resting"), colony.call("energy_value", ids[1])]))

		# A controlled late-night setup: do not force the wake state or clear
		# the assignment. Let the ordinary simulation cross the wake threshold.
		_controller.call("set_simulation_paused", true)
		_controller.call("debug_set_food", str(ids[0]), 90.0)
		_controller.call("debug_set_food", str(ids[1]), 90.0)
		_controller.call("debug_set_energy", str(ids[0]), RestConfig.REST_END_THRESHOLD - 0.1)
		_check("first resident still occupies the requested bed before waking",
			a.get("is_resting") and a.call("world_tile") == dest)
		_controller.call("set_simulation_paused", false)
		# Keep the bounded wait; only the real bed recovery may end the rest.
		for frame in 600:
			await _wait_frames(1)
			if not bool(a.get("is_resting")):
				break
		var woke: bool = not bool(a.get("is_resting")) and bool(colony.call("should_end_rest", ids[0]))
		_check("first resident wakes through the ordinary recovery threshold", woke)
		if not woke:
			return
		# Use the normal player movement command to clear physical occupancy;
		# moving a resident still asleep would hide a failure to wake.
		_controller.call("select_colonist", 0)
		var current_tile: Vector2i = a.call("world_tile")
		var left: bool = current_tile != dest
		if not left and bool(_controller.call("command_selected_move", ExplorationScript.tile_center_world(here))):
			for frame in 360:
				await _wait_frames(1)
				if a.call("world_tile") != dest:
					left = true
					break
		_check("awake first resident has left the bed tile", left)
		if not left:
			return
		_controller.call("set_simulation_paused", true)
		_controller.call("debug_set_energy", str(ids[1]), 60.0)
		_controller.call("select_colonist", 1)
		_focus(dest)
		await _wait_frames(8)
		await click(point(dest), MOUSE_BUTTON_RIGHT)
		var reuse := item(hud)
		_check("second resident is offered the released bed by the real context menu", reuse != null and reuse.is_visible_in_tree())
		if reuse == null or not reuse.is_visible_in_tree():
			return
		await click(reuse.get_global_rect().get_center())
		_controller.call("set_simulation_paused", false)
		for frame in 600:
			await _wait_frames(1)
			if bool(b.get("is_resting")) and b.call("world_tile") == dest:
				break
		_check("second resident actually rests in the same released bed",
			bool(b.get("is_resting")) and b.call("world_tile") == dest)
