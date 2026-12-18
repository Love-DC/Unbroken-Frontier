extends SceneTree

## Normal world, natural mature tree and real Shift-right-click after issuing named chop.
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
	print("QUEUE_AFTER_WORK %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_QUEUE_AFTER_WORK passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 5 else 1)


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


func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame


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


func open_site(tile: Vector2i) -> Array:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(8)
	await mouse(point(tile), MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-queue-after-work.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-queue-after-work-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()




func ground_for(origin: Vector2i, tree: Vector2i) -> Vector2i:
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var goal := origin + Vector2i(dx, dy)
			if goal == origin or goal.distance_squared_to(tree) <= 2 or goal.distance_squared_to(tree) > 25 \
					or not Rect2(130, 90, 640, 405).has_point(point(goal)):
				continue
			if game.call("tile_state", goal) != World.VISIBLE or not bool(game.call("is_tile_walkable", goal)):
				continue
			var hit: Dictionary = game.call("world_hit_at_screen", point(goal))
			var actions: Dictionary = game.call("context_actions_for_target", hit)
			if hit.get("kind", "") == "tile" and hit.get("tile") == goal and (actions.get("actions", []) as Array).is_empty():
				if bool((game.call("find_path", origin, goal, 4000) as Dictionary).get("ok", false)):
					return goal
	return Vector2i(32767, 32767)


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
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
	for frame in range(250):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(125)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var first_id := str(ids[0])
	var second_id := str(ids[1])
	var first: Node2D = game.call("_colonist_by_id", first_id)
	if not await choose_actor(first, first_id):
		finish()
		return
	var here: Vector2i = first.call("world_tile")
	var trees: Array[Vector2i] = []
	for tile: Vector2i in game.call("debug_active_tree_tiles"):
		if here.distance_squared_to(tile) <= 81 and game.call("tile_state", tile) == World.VISIBLE:
			trees.append(tile)
	trees.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := here.distance_squared_to(a)
		var db := here.distance_squared_to(b)
		return da < db or (da == db and (a.y < b.y or (a.y == b.y and a.x < b.x))))
	var tree := Vector2i(32767, 32767)
	var row: int = -1
	for i in mini(trees.size(), 24):
		var tile: Vector2i = trees[i]
		if (game.call("_tree_chop_offer", tile) as Dictionary).has("error"):
			continue
		var rows: Array = await open_site(tile)
		row = row_index(rows, "chop_tree")
		if row >= 0:
			tree = tile
			break
	if row < 0:
		finish()
		return
	var before := int(game.call("ground_item_count", tree, "wood.log"))
	await click_row(row)
	var scheduler: Object = game.get("scheduler")
	var claim := "chop:%d,%d" % [tree.x, tree.y]
	if not ck(str(scheduler.call("owner_of", claim)) == first_id
		and first.get("work_kind") == "chop" and first.get("work_source") == "manual",
		"real pointer assigns currently selected resident to mature tree"):
		finish()
		return
	game.call("debug_move_camera", World.tile_center_world(here))
	await frames(8)
	var future := ground_for(here, tree)
	if future.x == 32767:
		finish()
		return
	var original_goal: Vector2i = first.get("path_goal_tile")
	var original_progress: float = first.call("work_progress_fraction")
	await mouse(point(future), MOUSE_BUTTON_RIGHT, true)
	var queue: Dictionary = game.get("_walk_waypoints")
	if not ck(queue.get(first_id, []) == [future] and first.get("path_goal_tile") == original_goal
		and is_equal_approx(first.call("work_progress_fraction"), original_progress)
		and str(scheduler.call("owner_of", claim)) == first_id,
		"Shift appends without replacing route, progress or reservation"):
		finish()
		return
	game.call("select_colonist", 1)
	queue = game.get("_walk_waypoints")
	if not ck(str(game.call("selected_colonist_id")) == second_id
		and queue.get(first_id, []) == [future] and not queue.has(second_id),
		"changing selection does not assign the queued move to another resident"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var produced := false
	var premature := false
	var arrived := false
	for elapsed in range(1200):
		var logs := int(game.call("ground_item_count", tree, "wood.log")) > before
		produced = produced or logs
		if first.get("path_goal_tile") == future and bool(first.get("has_move_target")) and not produced:
			premature = true
		if produced and first.call("world_tile") == future and not bool(first.get("has_move_target")):
			arrived = true
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(produced and not premature, "the natural log output appears before queued movement"):
		finish()
		return
	queue = game.get("_walk_waypoints")
	ck(arrived and not queue.has(first_id) and str(scheduler.call("owner_of", claim)).is_empty(),
		"original resident actually reaches and drains the one appended destination")
	finish()
