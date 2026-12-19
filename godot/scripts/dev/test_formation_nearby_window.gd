extends SceneTree

## Normal Windows new colony: nearby, unreachable and ordinary group movement.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const NEARBY := "已在附近，保留现有任务。"
const BLOCKED := "没有通往该目标的路线"
const EMPTY_TILE := Vector2i(-9999, -9999)
const SLOTS := [Vector2i.ZERO, Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT,
	Vector2i(-1, -1), Vector2i(1, -1), Vector2i(1, 1), Vector2i(-1, 1),
	Vector2i(0, -2), Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0)]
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
	print("FORMATION_NEARBY %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_FORMATION_NEARBY passed=%d total=%d" % [passed, total])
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


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-formation-nearby.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-formation-nearby-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()




func select_portrait(id: String, shift := false) -> void:
	var rect: Rect2 = hud.call("colonist_strip_button_rect", id)
	if rect.has_area():
		await mouse(rect.get_center(), MOUSE_BUTTON_LEFT, shift)


func route_snapshot(actors: Array[Node2D]) -> Array:
	var rows: Array = []
	var queues: Dictionary = game.get("_walk_waypoints")
	for actor in actors:
		var id: String = str(actor.get("stable_id"))
		rows.append([actor.call("world_tile"), actor.get("has_move_target"),
			actor.get("path_goal_tile"), actor.get("move_order_serial"),
			actor.get("has_work_target"), actor.get("work_kind"),
			(queues.get(id, []) as Array).duplicate()])
	return rows


func center_group(a: Node2D, b: Node2D) -> void:
	var center: Vector2 = (a.global_position + b.global_position) * 0.5
	game.call("debug_move_camera", center)
	await frames(10)


func empty_visible(tile: Vector2i) -> bool:
	var screen: Vector2 = point(tile)
	if not Rect2(429, 180, 292, 210).has_point(screen):
		return false
	var payload: Dictionary = game.call("context_actions_at_screen", screen)
	var hit: Dictionary = payload.get("target", {})
	return str(hit.get("kind", "")) == "tile" and hit.get("tile", EMPTY_TILE) == tile \
		and bool(hit.get("visible", false)) and bool(hit.get("walkable", false)) \
		and (payload.get("actions", []) as Array).is_empty()


func path(start: Vector2i, goal: Vector2i) -> bool:
	return bool((game.call("find_path", start, goal, 2400) as Dictionary).get("ok", false))


func find_far(a: Vector2i, b: Vector2i) -> Array[Vector2i]:
	var options: Array[Vector2i] = []
	for dy in range(-6, 7):
		for dx in range(-6, 7):
			var tile: Vector2i = a + Vector2i(dx, dy)
			if tile.distance_to(a) < 4.0 or tile.distance_to(b) < 4.0 or not empty_visible(tile):
				continue
			if path(a, tile) and path(b, tile + Vector2i.UP) \
					and int(game.call("tile_state", tile + Vector2i.UP)) == World.VISIBLE:
				options.append(tile)
	return options


func find_near(a: Vector2i, b: Vector2i) -> Vector2i:
	for offset: Vector2i in SLOTS:
		var tile: Vector2i = a - offset
		if tile == a or tile == b or not SLOTS.has(b - tile):
			continue
		if empty_visible(tile) and path(a, tile) and path(b, tile):
			return tile
	return EMPTY_TILE


func find_sealable(a: Vector2i, b: Vector2i) -> Vector2i:
	var colony: Object = game.call("colony_object")
	for dy in range(-6, 7):
		for dx in range(-6, 7):
			var tile: Vector2i = a + Vector2i(dx, dy)
			if tile.distance_to(a) < 3.0 or tile.distance_to(b) < 3.0 \
					or not empty_visible(tile) or not path(a, tile) or not path(b, tile):
				continue
			var can_place := true
			for offset: Vector2i in SLOTS:
				if offset == Vector2i.ZERO:
					continue
				var at: Vector2i = tile + offset
				if not bool((colony.call("can_place", Buildings.TYPE_WOOD_WALL, at) as Dictionary).get("ok", false)):
					can_place = false
					break
			if can_place:
				return tile
	return EMPTY_TILE


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-formation-nearby"]) \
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
	TranslationServer.set_locale("zh_CN")
	await frames(100)
	var ids: Array = game.call("_living_ids")
	if ids.size() < 2:
		finish()
		return
	var id_a := str(ids[0])
	var id_b := str(ids[1])
	var a: Node2D = game.call("_colonist_by_id", id_a)
	var b: Node2D = game.call("_colonist_by_id", id_b)
	var actors: Array[Node2D] = [a, b]
	await select_portrait(id_a)
	await select_portrait(id_b, true)
	if not ck(game.call("selected_colonist_ids") == [id_a, id_b] and bool(game.call("is_simulation_paused")),
			"normal new colony selects two real residents through portrait mouse input while paused"):
		finish()
		return
	await center_group(a, b)
	var ac: Vector2i = a.call("world_tile")
	var bc: Vector2i = b.call("world_tile")
	var near: Vector2i = find_near(ac, bc)
	if near == EMPTY_TILE:
		var options: Array[Vector2i] = find_far(ac, bc)
		if options.is_empty():
			print("UF_FORMATION_NEARBY_SETUP stage=1")
			finish()
			return
		var dispatched := false
		for regroup: Vector2i in options:
			var sa: int = int(a.get("move_order_serial"))
			var sb: int = int(b.get("move_order_serial"))
			await mouse(point(regroup), MOUSE_BUTTON_RIGHT)
			if int(a.get("move_order_serial")) > sa and int(b.get("move_order_serial")) > sb:
				dispatched = true
				break
			hud.call("close_context_menu")
		if not dispatched:
			print("UF_FORMATION_NEARBY_SETUP stage=2")
			finish()
			return
		game.call("set_simulation_paused", false)
		for _i in 220:
			if not bool(a.get("has_move_target")) and not bool(b.get("has_move_target")):
				break
			await process_frame
		game.call("set_simulation_paused", true)
		ac = a.call("world_tile")
		bc = b.call("world_tile")
		await center_group(a, b)
		near = find_near(ac, bc)
	if not ck(near != EMPTY_TILE, "there is a genuinely reachable empty target whose formation slots already contain both residents"):
		finish()
		return
	# At least one original queued leg is real and pending before reselecting
	# the group. The proximity decision must not consume or rewrite it.
	var queued := EMPTY_TILE
	await select_portrait(id_a)
	for dy in range(-4, 5):
		for dx in range(-4, 5):
			var tile := ac + Vector2i(dx, dy)
			if tile in [ac, bc, near] or not empty_visible(tile) or not path(ac, tile):
				continue
			await mouse(point(tile), MOUSE_BUTTON_RIGHT, true)
			if ((game.get("_walk_waypoints") as Dictionary).get(id_a, []) as Array).has(tile):
				queued = tile
				break
		if queued != EMPTY_TILE:
			break
	await select_portrait(id_b, true)
	if not ck(queued != EMPTY_TILE and game.call("selected_colonist_ids") == [id_a, id_b],
			"a real queued leg survives reselecting both residents"):
		finish()
		return
	var before: Array = route_snapshot(actors)
	await mouse(point(near), MOUSE_BUTTON_RIGHT)
	if not ck(str(game.call("toast_text")) == NEARBY and route_snapshot(actors) == before,
			"nearby feedback is truthful and neither resident's orders or pending queue change"):
		finish()
		return
	var sealed: Vector2i = find_sealable(ac, bc)
	if sealed == EMPTY_TILE:
		print("UF_FORMATION_NEARBY_SETUP stage=3")
		finish()
		return
	var colony: Object = game.call("colony_object")
	var built: Array[String] = []
	for offset: Vector2i in SLOTS:
		if offset == Vector2i.ZERO:
			continue
		var wall: Dictionary = colony.call("place_building", Buildings.TYPE_WOOD_WALL, sealed + offset)
		if not bool(wall.get("ok", false)):
			finish()
			return
		built.append(str(wall.get("id", "")))
	if not empty_visible(sealed) or path(ac, sealed) or path(bc, sealed):
		print("UF_FORMATION_NEARBY_SETUP stage=4")
		finish()
		return
	await mouse(point(sealed), MOUSE_BUTTON_RIGHT)
	if not ck(str(game.call("toast_text")) == BLOCKED and route_snapshot(actors) == before,
			"genuinely sealed formation reports no route and retains existing orders"):
		finish()
		return
	for id in built:
		if not bool(game.call("demolish_building", id)):
			finish()
			return
	await frames(6)
	await mouse(point(sealed), MOUSE_BUTTON_RIGHT)
	ck(str(game.call("toast_text")) == "已向 2/2 名殖民者下达移动命令" \
		and bool(a.get("has_move_target")) and bool(b.get("has_move_target")) \
		and a.get("path_goal_tile") != b.get("path_goal_tile") \
		and (a.get("path_goal_tile") == sealed or b.get("path_goal_tile") == sealed),
		"reopened far formation still dispatches two real distinct paths")
	finish()
