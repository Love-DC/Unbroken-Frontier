extends SceneTree

## Paused normal colony input. Exercises actual window GUI dispatch, not mouse hardware.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("CAMERA_CHORD %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_CAMERA_CHORD passed=%d total=%d" % [passed, total])
	quit(0 if passed == 6 and total == 6 else 1)


func click_node(name: String, tree: Node) -> bool:
	var target := tree.find_child(name, true, false) as Button
	if target == null or not target.is_visible_in_tree() or target.disabled:
		return false
	var pos := target.get_global_rect().get_center()
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event, true)
		await process_frame
	return true


func point(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)


func mouse(pos: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, additive: bool = false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	root.push_input(motion, true)
	await process_frame
	for held in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = which
		event.shift_pressed = additive
		event.button_mask = (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if held else 0
		event.pressed = held
		root.push_input(event, true)
		await process_frame


func choose_actor(actor: Node2D, id: String) -> bool:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position)
	return str(game.call("selected_colonist_id")) == id


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-camera-chord.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-camera-chord-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()



func button(pos: Vector2, which: MouseButton, down: bool,
		mask: int = 0, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = pos
	event.global_position = pos
	event.button_index = which
	event.button_mask = mask
	event.shift_pressed = shift
	event.pressed = down
	root.push_input(event, true)
	await process_frame


func drag(from: Vector2, to: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = to
	motion.global_position = to
	motion.relative = to - from
	motion.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	root.push_input(motion, true)
	await process_frame


func ground_options(here: Vector2i) -> Array[Vector2i]:
	var found: Array[Vector2i] = []
	for dy in range(-4, 5):
		for dx in range(-4, 5):
			var tile: Vector2i = here + Vector2i(dx, dy)
			var screen: Vector2 = point(tile)
			if tile == here or not Rect2(290, 235, 325, 185).has_point(screen):
				continue
			var menu: Dictionary = game.call("context_actions_at_screen", screen)
			var hit: Dictionary = menu.get("target", {})
			if str(hit.get("kind", "")) != "tile" or not bool(hit.get("visible", false)) \
					or not bool(hit.get("walkable", false)) or not (menu.get("actions", []) as Array).is_empty():
				continue
			if bool((game.call("_plan_direct", here, tile, 1800) as Dictionary).get("ok", false)):
				found.append(tile)
	return found


func queue_snapshot(id: String) -> Array:
	var queue: Array = (game.get("_walk_waypoints") as Dictionary).get(id, [])
	return queue.duplicate()


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-camera-chord"]) \
			or not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("CreateColony", current_scene):
		finish()
		return
	for _frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	await frames(100)
	TranslationServer.set_locale("zh_CN")
	await frames(8)
	var ids: Array = game.call("_living_ids")
	if ids.is_empty():
		finish()
		return
	var id: String = str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	if not ck(actor != null and await choose_actor(actor, id) and bool(game.call("is_simulation_paused")),
			"normal menu and paused real viewport selection"):
		finish()
		return
	var here: Vector2i = actor.call("world_tile")
	var ground: Array[Vector2i] = ground_options(here)
	if ground.size() < 3:
		finish()
		return
	var old_goal := here
	for tile in ground:
		await mouse(point(tile), MOUSE_BUTTON_RIGHT)
		if actor.get("path_goal_tile") == tile and bool(actor.get("has_move_target")):
			old_goal = tile
			break
		hud.call("close_context_menu")
	var followup := here
	if old_goal != here:
		for tile in ground:
			if tile == old_goal:
				continue
			await mouse(point(tile), MOUSE_BUTTON_RIGHT, true)
			if queue_snapshot(id) == [tile]:
				followup = tile
				break
			hud.call("close_context_menu")
	var accidental := here
	for tile in ground:
		if tile != old_goal and tile != followup:
			accidental = tile
			break
	var serial: int = int(actor.get("move_order_serial"))
	var saved_queue: Array = queue_snapshot(id)
	print("UF_CAMERA_CHORD_SETUP goal=%d queue=%d actor_queueable=%d" % [
		int(old_goal != here), int(followup != here), int(bool(game.call("_walk_waypoint_actor_ok", actor, id)))])
	if not ck(old_goal != here and followup != here and accidental != here
			and actor.get("path_goal_tile") == old_goal and bool(actor.get("has_move_target")) and saved_queue == [followup],
			"independent right click plus shift-right creates a real route and queued leg"):
		finish()
		return
	var start_pos := Vector2(474, 325)
	var dragged := start_pos + Vector2(26, 20)
	var camera_before: Vector2 = game.call("camera_position")
	await button(start_pos, MOUSE_BUTTON_MIDDLE, true, MOUSE_BUTTON_MASK_MIDDLE)
	await drag(start_pos, dragged)
	var camera_after: Vector2 = game.call("camera_position")
	var target: Vector2 = point(accidental)
	var hit: Dictionary = game.call("world_hit_at_screen", target)
	if not ck(camera_after.distance_to(camera_before) > 3.0 and bool(game.get("_camera_dragging")) \
			and str(hit.get("kind", "")) == "tile" and bool(hit.get("walkable", false)),
			"middle dragging actually pans and the new cursor target is empty walkable ground"):
		finish()
		return
	await button(target, MOUSE_BUTTON_RIGHT, true, MOUSE_BUTTON_MASK_MIDDLE | MOUSE_BUTTON_MASK_RIGHT)
	await button(target, MOUSE_BUTTON_RIGHT, false, MOUSE_BUTTON_MASK_MIDDLE)
	if not ck(actor.get("path_goal_tile") == old_goal and int(actor.get("move_order_serial")) == serial \
			and queue_snapshot(id) == saved_queue and not bool(hud.call("context_menu_open")),
			"world right click during the middle pan neither queues nor replaces a prior move"):
		finish()
		return
	var rect: Rect2 = hud.call("colonist_strip_button_rect", id)
	if rect.size.is_zero_approx():
		finish()
		return
	var portrait := rect.get_center()
	await button(portrait, MOUSE_BUTTON_RIGHT, true, MOUSE_BUTTON_MASK_MIDDLE | MOUSE_BUTTON_MASK_RIGHT)
	await button(portrait, MOUSE_BUTTON_RIGHT, false, MOUSE_BUTTON_MASK_MIDDLE)
	if not ck(bool(hud.call("context_menu_open")) and queue_snapshot(id) == saved_queue,
			"right click on the actual resident portrait still opens its GUI while middle is held"):
		finish()
		return
	hud.call("close_context_menu")
	await button(dragged, MOUSE_BUTTON_MIDDLE, false, 0)
	await mouse(point(accidental), MOUSE_BUTTON_RIGHT)
	ck(actor.get("path_goal_tile") == accidental and int(actor.get("move_order_serial")) > serial \
		and queue_snapshot(id).is_empty() and bool(game.call("is_simulation_paused")),
		"ordinary world right click after release replaces the route and clears the previous queue as usual")
	finish()
