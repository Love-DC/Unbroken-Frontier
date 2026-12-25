extends SceneTree
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"

func _initialize() -> void:
	call_deferred("run")

func frames(n: int) -> void:
	for i in n:
		await process_frame

func mouse(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion, true)
	await frames(2)
	for down: bool in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.position = point
		ev.global_position = point
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		root.push_input(ev, true)
		await frames(3)

func button(id: String) -> bool:
	var b := current_scene.find_child(id, true, false) as BaseButton
	if b == null or not b.is_visible_in_tree():
		return false
	await mouse(b.get_global_rect().get_center())
	return true

var total := 0
var failed := 0

func check(ok: bool, label: String) -> bool:
	total += 1
	failed += int(not ok)
	print("UF_GUIDE_PASSIVE ", "PASS " if ok else "FAIL ", label)
	return ok

func finish() -> void:
	print("UF_GUIDE_PASSIVE ", total - failed, "/", total, " viewport=", root.size)
	quit(0 if total > 0 and failed == 0 else 1)

func tap(point: Vector2) -> void:
	for down: bool in [true, false]:
		var event := InputEventScreenTouch.new()
		event.position = point
		event.index = 0
		event.pressed = down
		event.window_id = root.get_window_id()
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		await frames(3)

func key(code: Key) -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await frames(3)

func world_click_emitted(actions: Array[String]) -> bool:
	return "select" in actions or "inspect" in actions or "blueprint" in actions or "move" in actions

func run() -> void:
	if Guard.exact_home("uf-guide-passive.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var short := "--short-touch" in OS.get_cmdline_user_args()
	var deselected := "--deselected" in OS.get_cmdline_user_args()
	root.size = Vector2i(844, 390) if short else Vector2i(900, 600)
	if not check(change_scene_to_file(MENU) == OK, "formal game menu"):
		finish()
		return
	await frames(28)
	if not check(await button("ColoniesButton") and await button("CreateColony"), "ordinary new colony"):
		finish()
		return
	for i in 600:
		await process_frame
		if is_instance_valid(current_scene) and current_scene.name == "ColonyWorld" and current_scene.call("colony_object") != null:
			break
	var world := current_scene
	if not check(is_instance_valid(world) and world.name == "ColonyWorld"
			and not world.call("load_failed"), "real world loaded"):
		finish()
		return
	await frames(28)
	var hud := world.get_node("HUD")
	var panel := hud.find_child("FirstEntryGuide", true, false) as Control
	var label := panel.get_node("Body") as Control
	var start := panel.get_node("GuideStartButton") as BaseButton
	var skip := panel.get_node("GuideSkipMineButton") as BaseButton
	var build := panel.get_node("GuideBuildButton") as BaseButton
	var actor := world.get_node("Colonists").get_child(0) as Node2D
	var actor_id: String = actor.get("stable_id")
	var actions: Array[String] = []
	world.player_action.connect(func(action: String): actions.append(action))
	check(hud.call("guide_visible") and hud.call("guide_step_index") == 0
		and world.call("selected_colonist_ids") == [actor_id], "normal world starts selected while guide expects Select")
	check(panel.mouse_filter == Control.MOUSE_FILTER_IGNORE and label.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"passive container/body are transparent")
	check(start.mouse_filter == Control.MOUSE_FILTER_STOP and skip.mouse_filter == Control.MOUSE_FILTER_STOP
		and build.mouse_filter == Control.MOUSE_FILTER_STOP, "actual Start, Skip and Build still own pointer events")
	if not short:
		# Freeze only geometry during this probe, never a selection change in the main arm.
		world.call("set_simulation_paused", true)
		if deselected:
			world.call("clear_resident_selection")
		var pt := actor.get_global_transform_with_canvas().origin
		var hit: Dictionary = world.call("world_hit_at_screen", pt)
		if not check(panel.get_global_rect().has_point(pt) and hit.get("kind") == "colonist"
				and hit.get("id") == actor_id and not start.get_global_rect().has_point(pt),
				"the map resident ray is under passive decoration rather than a real button"):
			finish()
			return
		actions.clear()
		await mouse(pt)
		check(hud.call("guide_step_index") == 1 and world.call("selected_colonist_ids") == [actor_id]
			and "select" in actions and "inspect" in actions,
			"world click selects or reselects the same resident and advances")
		var step: int = hud.call("guide_step_index")
		await key(KEY_F1)
		check(hud.call("help_visible") and not hud.call("guide_visible"), "F1 enters Controls Help")
		await key(KEY_ENTER)
		check(not hud.call("help_visible") and hud.call("guide_visible")
			and hud.call("guide_step_index") == step, "Enter returns to the same guide step")
		# Only the tutorial phase is positioned here; all under-test presses are real.
		hud.set("_guide_step", 2)
		hud.call("_fill_guide")
		await frames(3)
		if check(skip.is_visible_in_tree() and root.get_visible_rect().encloses(skip.get_global_rect()),
				"Skip is a real visible button"):
			actions.clear()
			await mouse(skip.get_global_rect().get_center())
			check(hud.call("guide_step_index") == 3 and not world_click_emitted(actions),
				"Skip advances only the optional lesson, not a world command")
		hud.set("_guide_step", 4)
		hud.call("_fill_guide")
		await frames(3)
		if check(build.is_visible_in_tree() and root.get_visible_rect().encloses(build.get_global_rect()),
				"Build is a real visible button"):
			actions.clear()
			await mouse(build.get_global_rect().get_center())
			check(str(world.call("architect_status").get("state", "")) == "menu"
				and not world_click_emitted(actions), "Build opens the menu without a world command")
	else:
		if not check(start.is_visible_in_tree() and root.get_visible_rect().encloses(start.get_global_rect()),
				"Start is within the short touch viewport"):
			finish()
			return
		actions.clear()
		await tap(start.get_global_rect().get_center())
		check(not hud.call("guide_visible") and not world_click_emitted(actions),
			"actual short-screen touch dismisses Start without selecting or inspecting the world")
	finish()
