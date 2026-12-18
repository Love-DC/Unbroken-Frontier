extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
const Types := preload("res://scripts/world/building_types.gd")

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	if pressed:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if dragging else 0
	root.push_input(event, true)
	await process_frame

func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, shift := false) -> void:
	await motion(at, at)
	await button(at, which, true, shift)
	await button(at, which, false, shift)

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("GROUP_INPUT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_PLAYER_ASSIGNMENT_PRIORITIES passed=%d total=%d" % [passed, total])
	quit(0 if total == 7 and passed == total else 1)

func visible_button(name: String) -> Button:
	var b := hud.find_child(name, true, false) as Button
	return b if b != null and b.is_visible_in_tree() and not b.disabled else null

func click_named(name: String) -> bool:
	var b := visible_button(name)
	if b == null:
		return false
	await click(b.get_global_rect().get_center())
	return true

func active_buttons(node: Node) -> int:
	var count := 1 if node is BaseButton and node.is_visible_in_tree() and not node.disabled else 0
	for child in node.get_children():
		count += active_buttons(child)
	return count

func screen(w: Vector2) -> Vector2:
	return root.get_canvas_transform() * w

func two_clicks(at: Vector2) -> void:
	await click(at)
	var e := InputEventMouseButton.new()
	e.position = at
	e.global_position = at
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	e.double_click = true
	root.push_input(e, true)
	await process_frame
	await button(at, MOUSE_BUTTON_LEFT, false)

func card_for(id: String) -> Button:
	var strip := hud.find_child("ColonistStripPanel", true, false)
	for node: Node in strip.find_child("Rows", true, false).get_children():
		if node is Button and node.get_meta("colonist_id", "") == id and node.visible:
			return node
	return null

func focus_stage(at: Vector2i) -> void:
	game.call("debug_move_camera", World.tile_center_world(at))
	await frames(6)

func try_world_move(actor: Node2D, goal: Vector2i) -> bool:
	await focus_stage(goal)
	var wp := screen(World.tile_center_world(goal))
	var hit: Dictionary = game.call("world_hit_at_screen", wp)
	if hit.get("kind") != "tile" or not bool(hit.get("visible", false)) or not bool(hit.get("walkable", false)):
		return false
	await click(wp, MOUSE_BUTTON_RIGHT)
	if actor.get("path_goal_tile") != goal:
		return false
	for frame in 150:
		if actor.call("world_tile") == goal:
			return true
		await process_frame
	return false

func pick_build_row(type_id: String) -> bool:
	var row := visible_button("Building_" + type_id)
	var scroll := hud.get("_architect_scroll") as ScrollContainer
	if row == null or scroll == null:
		return false
	for i in 16:
		var rect := scroll.get_global_rect()
		var center := row.get_global_rect().get_center()
		if rect.has_point(center):
			await click(center)
			return str((game.call("architect_status") as Dictionary).get("type_id", "")) == type_id
		await click(rect.get_center(), MOUSE_BUTTON_WHEEL_DOWN if center.y >= rect.end.y else MOUSE_BUTTON_WHEEL_UP)
	return false

func choose_blueprint(type_id: String, category: String) -> bool:
	if not await click_named("BuildButton"):
		return false
	if not await click_named("Category_" + category):
		return false
	return await pick_build_row(type_id)

func back_out_architect(w: Vector2) -> void:
	for i in 3:
		if not bool((game.call("architect_status") as Dictionary).get("active", false)):
			break
		await click(w, MOUSE_BUTTON_RIGHT)

func legal_site(colony: Object, actor: Node2D, type_id: String) -> Vector2i:
	var here: Vector2i = actor.call("world_tile")
	for dist in range(2, 6):
		for dy in range(-dist, dist + 1):
			for dx in range(-dist, dist + 1):
				if maxi(absi(dx), absi(dy)) != dist:
					continue
				var at := here + Vector2i(dx, dy)
				if game.call("tile_state", at) == World.VISIBLE and bool(colony.call("can_place", type_id, at).get("ok", false)):
					return at
	return Vector2i(32767, 32767)

func priority_pair(job: String, ids: Array) -> Array:
	return [game.call("work_priority_of", str(ids[0]), job), game.call("work_priority_of", str(ids[1]), job)]

func ordinary_chop(actor: Node) -> bool:
	return str(actor.get("work_kind")) == "chop" and str(actor.get("work_source")) == "auto"

func observe_chop(actor: Node, limit: int) -> bool:
	for frame in limit:
		if ordinary_chop(actor):
			return true
		await process_frame
	return false

func run() -> void:
	if not exact_native_window("uf-work-mouse") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(20)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not check(await menu_button("CreateColony"), "official menu fresh colony with original identities"):
		finish()
		return
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	TranslationServer.set_locale("en")
	await frames(55)
	if bool(hud.call("guide_visible")):
		if not await click_named("GuideStartButton"):
			finish()
			return
	var actors := game.get_node("Colonists")
	var a: Node2D = actors.get_child(0)
	var b: Node2D = actors.get_child(1)
	var ids: Array = game.call("colonist_ids")
	var settings: Object = game.call("work_settings_object")
	var original_a := str(settings.call("profile_of", str(ids[0])))
	var original_b := str(settings.call("profile_of", str(ids[1])))

	if not bool(game.call("is_simulation_paused")):
		await click_named("PauseButton")
	if not check(bool(game.call("is_simulation_paused")) and await click_named("ColonistsWorkButton") and hud.call("roster_visible"), "mouse opens Work roster"):
		finish()
		return
	var row: Rect2 = hud.call("roster_row_rect", 0)
	await click(row.get_center())
	if not check(hud.call("roster_selection") == [str(ids[0])] and await click_named("WorkPersonalCopy")
			and str(settings.call("profile_of", str(ids[0]))) != original_a
			and str(settings.call("profile_of", str(ids[1]))) == original_b, "player selects A and explicitly gives only A a personal work profile"):
		finish()
		return
	const JOB := "chopping"
	var before_b := int(priority_pair(JOB, ids)[1])
	for i in 20:
		if str(hud.call("marked_job")) == JOB or not await click_named("WorkPriorityJob"):
			break
	if not check(str(hud.call("marked_job")) == JOB and await click_named("WorkPriority0")
			and priority_pair(JOB, ids) == [0, before_b], "actual mouse changes only A's ordinary chopping policy"):
		finish()
		return
	await click_named("ColonistsWorkButton")
	var card := card_for(str(ids[0]))
	if card != null:
		await click(card.get_global_rect().get_center())
	if not check(not hud.call("roster_visible") and game.call("selected_colonist_ids") == [str(ids[0])], "mouse explicitly world-selects only A"):
		finish()
		return
	var chosen := await order_reachable_visible_tree(a)
	var order_found := chosen.x != 32767
	var key_name := "chop:%d,%d" % [chosen.x, chosen.y]
	var owned_by_a := str((game.call("work_claims") as Dictionary).get(key_name, "")) == str(ids[0])
	var a_manual := str(a.get("work_source")) == "manual" and str(a.get("work_kind")) == "chop"
	var b_manual := str(b.get("work_source")) == "manual"
	print("UF_ASSIGNMENT_CHOP action=%d owner_a=%d manual_a=%d manual_b=%d" % [
		int(order_found), int(owned_by_a), int(a_manual), int(b_manual)
	])
	if not check(order_found and owned_by_a and a_manual and not b_manual,
			"right click creates an actual one-time order to A even with automatic chopping off"):
		finish()
		return
	await click_named("Speed3Button")
	if bool(game.call("is_simulation_paused")):
		await click_named("PauseButton")
	for i in 500:
		if ground_wood(chosen) > 0:
			break
		await process_frame
	check(ground_wood(chosen) > 0, "same one-time order generated natural wood")
	finish()

func point(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world

func menu_action(id: String) -> Button:
	var item := hud.find_child("Action_" + id, true, false) as Button
	return item if item != null and item.is_visible_in_tree() else null

func reselect(actor: Node2D) -> void:
	game.call("debug_move_camera", actor.global_position)
	await frames(5)
	await click(point(actor.global_position))

func chop_menu(at: Vector2i) -> void:
	game.call("debug_move_camera", World.tile_center_world(at))
	await frames(5)
	await click(point(World.tile_center_world(at)), MOUSE_BUTTON_RIGHT)

func ground_wood(tile: Vector2i) -> int:
	var result: Dictionary = game.call("ground_items_at", tile)
	var qty := 0
	for stack: Dictionary in result.get("items", []):
		if str(stack.get("item_type_id", "")) == "wood.log":
			qty += int(stack.get("count", 0))
	return qty


func order_reachable_visible_tree(actor: Node2D) -> Vector2i:
	var bad := Vector2i(32767, 32767)
	var eligible_seen := false
	for round_index in 5:
		var here: Vector2i = actor.call("world_tile")
		var nearest := bad
		var nearest_distance := INF
		for tile: Vector2i in game.call("debug_active_tree_tiles"):
			var distance := Vector2(here).distance_to(Vector2(tile))
			if distance < nearest_distance:
				nearest = tile
				nearest_distance = distance
			if distance > 9.0 or game.call("tile_state", tile) != World.VISIBLE or ground_wood(tile) != 0:
				continue
			var info: Dictionary = game.call("tree_info", tile)
			if not bool(info.get("mature", false)) or bool(info.get("corrupted", false)):
				continue
			var key_name := "chop:%d,%d" % [tile.x, tile.y]
			if (game.call("work_claims") as Dictionary).has(key_name):
				continue
			if not bool((game.call("_plan_adjacent", here, tile, 6, 2000) as Dictionary).get("ok", false)):
				continue
			game.call("debug_move_camera", World.tile_center_world(tile))
			await frames(5)
			var at := point(World.tile_center_world(tile))
			var hit: Dictionary = game.call("world_hit_at_screen", at)
			if hit.get("kind") != "tree" or bool(game.call("_world_pointer_blocks_selection", at)):
				continue
			eligible_seen = true
			await click(at, MOUSE_BUTTON_RIGHT)
			var action := menu_action("chop_tree")
			if action != null and not action.disabled:
				await click(action.get_global_rect().get_center())
				print("UF_ASSIGNMENT_TARGET eligible=1")
				return tile
			if bool(hud.call("context_menu_open")):
				await key(KEY_ESCAPE)
		if round_index == 4 or nearest == bad:
			break
		game.call("debug_move_camera", actor.global_position)
		await frames(5)
		var scout := here
		for dx in range(-5, 6):
			for dy in range(-5, 6):
				var cell := here + Vector2i(dx, dy)
				var distance := Vector2(cell).distance_to(Vector2(nearest))
				var at := point(World.tile_center_world(cell))
				if distance >= nearest_distance or not Rect2(130, 90, 640, 405).has_point(at) \
						or bool(game.call("_world_pointer_blocks_selection", at)):
					continue
				var hit: Dictionary = game.call("world_hit_at_screen", at)
				if hit.get("kind") != "tile" or not bool(hit.get("visible", false)) or not bool(hit.get("walkable", false)):
					continue
				if bool((game.call("_plan_direct", here, cell, 2000) as Dictionary).get("ok", false)):
					scout = cell
					nearest_distance = distance
		if scout == here:
			break
		await click(point(World.tile_center_world(scout)), MOUSE_BUTTON_RIGHT)
		if bool(hud.call("context_menu_open")):
			await key(KEY_ESCAPE)
			break
		if bool(game.call("is_simulation_paused")):
			await click_named("PauseButton")
		for tick in 260:
			if actor.call("world_tile") == scout and not bool(actor.get("has_move_target")):
				break
			await process_frame
		if not bool(game.call("is_simulation_paused")):
			await click_named("PauseButton")
		await frames(8)
	print("UF_ASSIGNMENT_TARGET eligible=%d" % int(eligible_seen))
	return bad

static func exact_native_window(prefix: String) -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home(prefix + ".") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with(prefix + "-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()
