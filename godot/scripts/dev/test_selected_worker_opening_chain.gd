extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var with_haul := false
const NONE := Vector2i(32767, 32767)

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
	print("SELECTED_OPENING %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_SELECTED_OPENING passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == (15 if with_haul else 11) else 1)

func point(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world

func menu_action(id: String) -> Button:
	var item := hud.find_child("Action_" + id, true, false) as Button
	return item if item != null and item.is_visible_in_tree() else null

func reselect(actor: Node2D) -> void:
	game.call("debug_move_camera", actor.global_position)
	await frames(5)
	await click(point(actor.global_position))

func ground_wood(tile: Vector2i) -> int:
	var result: Dictionary = game.call("ground_items_at", tile)
	var qty := 0
	for stack: Dictionary in result.get("items", []):
		if str(stack.get("item_type_id", "")) == "wood.log":
			qty += int(stack.get("count", 0))
	return qty

func choose_tool(name: String) -> bool:
	# Open the actual fixed-tab Architect UI through its mouse entry.
	if bool(hud.call("context_menu_open")):
		return false
	var entry: Rect2 = hud.call("management_button_rect", "build")
	if not entry.has_area() or not root.get_visible_rect().has_point(entry.get_center()):
		return false
	await click(entry.get_center())
	var category: Button
	for i in 45:
		category = hud.find_child("Category_zones", true, false) as Button
		if category != null and category.is_visible_in_tree() and not category.disabled:
			break
		await process_frame
	var panel := hud.find_child("ArchitectPanel", true, false) as Control
	var scroll := panel.find_child("Scroll", true, false) as ScrollContainer if panel != null else null
	if category == null or not category.is_visible_in_tree() or category.disabled or scroll == null \
			or scroll.is_ancestor_of(category) \
			or not panel.get_global_rect().intersection(root.get_visible_rect()).has_point(category.get_global_rect().get_center()):
		return false
	await click(category.get_global_rect().get_center())
	var tool: Button
	for i in 45:
		tool = hud.find_child(name, true, false) as Button
		if tool != null and tool.is_visible_in_tree() and not tool.disabled:
			break
		await process_frame
	if tool == null or not tool.is_visible_in_tree() or tool.disabled:
		return false
	await click(tool.get_global_rect().get_center())
	for i in 45:
		if not panel.is_visible_in_tree():
			return true
		await process_frame
	return false

func drag_tile(tile: Vector2i, other: Vector2i = Vector2i(32767, 32767)) -> void:
	var at := point(World.tile_center_world(tile))
	await motion(at, at)
	var down := InputEventMouseButton.new()
	down.position = at
	down.global_position = at
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.button_mask = MOUSE_BUTTON_MASK_LEFT
	Input.parse_input_event(down)
	Input.flush_buffered_events()
	root.push_input(down, true)
	await frames(3)
	var up := down.duplicate() as InputEventMouseButton
	if other != Vector2i(32767, 32767):
		var finish_at := point(World.tile_center_world(other))
		await motion(finish_at, at, true)
		up.position = finish_at
		up.global_position = finish_at
	up.pressed = false
	up.button_mask = 0
	root.push_input(up, true)
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	await frames(3)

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

func visible_action_point(tile: Vector2i) -> Vector2:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(5)
	var view := root.get_visible_rect()
	var preferred := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var zoom: float = game.call("camera_zoom")
	var camera: Vector2 = game.call("camera_position")
	game.call("debug_move_camera", camera + (point(World.tile_center_world(tile)) - preferred) / zoom)
	await frames(5)
	return point(World.tile_center_world(tile))


func choose_context(tile: Vector2i, action: String) -> bool:
	await click(await visible_action_point(tile), MOUSE_BUTTON_RIGHT)
	var row := menu_action(action)
	if row == null or row.disabled:
		return false
	await click(row.get_global_rect().get_center())
	return true


func natural_target(actor: Node2D, is_tree: bool) -> Vector2i:
	var here: Vector2i = actor.call("world_tile")
	var candidates: Array[Vector2i] = []
	if is_tree:
		for tile: Vector2i in game.call("debug_active_tree_tiles"):
			candidates.append(tile)
	else:
		var fog: Object = game.get("fog")
		for key_v in fog.state.visible_keys():
			candidates.append(World.tile_from_key(key_v))
	candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var d1 := here.distance_squared_to(a)
		var d2 := here.distance_squared_to(b)
		return d1 < d2 if d1 != d2 else (a.y < b.y if a.y != b.y else a.x < b.x))
	for tile in candidates:
		if game.call("tile_state", tile) != World.VISIBLE or here.distance_squared_to(tile) > 100:
			continue
		var data: Dictionary = game.call("tree_info", tile) if is_tree else game.call("_forage_info", tile)
		if not bool(data.get("mature", false)) or bool(data.get("corrupted", false)):
			continue
		if not bool((game.call("_plan_adjacent", here, tile, 4, 2000) as Dictionary).get("ok", false)):
			continue
		var p := await visible_action_point(tile)
		var hit: Dictionary = game.call("world_hit_at_screen", p)
		if str(hit.get("kind", "")) == ("tree" if is_tree else "plant"):
			return tile
	return NONE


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
				print("UF_SELECTED_OPENING_TREE eligible=1")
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
			game.call("set_simulation_paused", false)
		for tick in 260:
			if actor.call("world_tile") == scout and not bool(actor.get("has_move_target")):
				break
			await process_frame
		if not bool(game.call("is_simulation_paused")):
			game.call("set_simulation_paused", true)
		await frames(8)
	print("UF_SELECTED_OPENING_TREE eligible=%d" % int(eligible_seen))
	return bad

func own_claim(key_name: String, id: String) -> bool:
	return str((game.call("work_claims") as Dictionary).get(key_name, "")) == id


func count_bush(tile: Vector2i) -> int:
	return int(game.call("ground_item_count", tile, "food.berry"))


func run() -> void:
	with_haul = "--with-haul" in OS.get_cmdline_user_args()
	if not exact_native_window("uf-selected-opening") or DirAccess.dir_exists_absolute("user://saves"):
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
	if not check(await menu_button("CreateColony"), "formal new colony"):
		finish()
		return
	for _i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	game.call("set_simulation_paused", true)
	await frames(115)
	var start := hud.find_child("GuideStartButton", true, false) as Button
	if not check(bool(hud.call("guide_visible")) and start != null and start.is_visible_in_tree(),
			"new colony presents its start guide"):
		finish()
		return
	await click(start.get_global_rect().get_center())
	await frames(6)
	if not check(not bool(hud.call("guide_visible")), "actual click starts play"):
		finish()
		return
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var id := str(actor.get("stable_id"))
	var settings: Object = game.get("work_settings")
	var colony: Object = game.call("colony_object")
	var inherited_policy: Dictionary = (settings.profiles as Dictionary).duplicate(true)
	await reselect(actor)
	if not check(not id.is_empty() and game.call("selected_colonist_id") == id
			and int(settings.job_priority(id, "foraging")) > 0,
			"same visible resident selected by pointer under unchanged default work"):
		finish()
		return
	var tree := await order_reachable_visible_tree(actor)
	var chop_key := "chop:%d,%d" % [tree.x, tree.y]
	if not check(tree != NONE and own_claim(chop_key, id)
			and str(actor.get("work_source")) == "manual", "selected resident owns real mouse chop"):
		finish()
		return
	var initial_wood := ground_wood(tree)
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	for _i in 420:
		if ground_wood(tree) > initial_wood:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var logs := ground_wood(tree)
	if not check(logs > initial_wood and not own_claim(chop_key, id),
			"same chop produced natural ground timber and released"):
		finish()
		return
	if with_haul and not await haul_same_worker(actor, id, tree, logs, colony, settings):
		finish()
		return
	await reselect(actor)
	if not check(game.call("selected_colonist_id") == id, "same resident selected again"):
		finish()
		return
	var bush := await natural_target(actor, false)
	var berry_key := "forage:%d,%d" % [bush.x, bush.y]
	if not check(bush != NONE and await choose_context(bush, "priority_berry_harvest")
			and own_claim(berry_key, id) and str(actor.get("work_source")) == "manual",
			"selected resident owns one real mouse berry order"):
		finish()
		return
	var berries := count_bush(bush)
	game.call("set_simulation_paused", false)
	for _i in 480:
		if count_bush(bush) > berries:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	check(count_bush(bush) > berries, "same order produced natural ground berries")
	check(not own_claim(berry_key, id) and settings.berry_marks.is_empty(),
		"once only, without enabling automatic berry marks")
	check(settings.profiles == inherited_policy and game.call("selected_colonist_id") == id,
		"same selected resident and unchanged original work priorities")
	finish()


func haul_same_worker(actor: Node2D, id: String, tree: Vector2i, logs: int,
		colony: Object, settings: Object) -> bool:
	# This optional variant uses the merged fixed-tab Architect mouse entry.
	# Neither mode changes Work settings.
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	var here: Vector2i = actor.call("world_tile")
	var zone := NONE
	for dx in range(3, 9):
		for dy in range(-3, 7):
			var cell := here + Vector2i(dx, dy)
			var p := point(World.tile_center_world(cell))
			if cell.distance_squared_to(tree) < 9 or not Rect2(520, 260, 205, 190).has_point(p):
				continue
			if bool(game.call("_stockpile_ground", cell)) and ground_wood(cell) == 0 \
					and bool((game.call("_plan_direct", tree, cell, 2000) as Dictionary).get("ok", false)):
				await motion(p, p)
				if not bool(game.call("_world_pointer_blocks_selection", p)):
					zone = cell
					break
		if zone != NONE:
			break
	if not check(zone != NONE and await choose_tool("MarkStockpile"), "Build mouse entry, fixed Zones row and visible stockpile tool"):
		return false
	await drag_tile(zone)
	if not check(settings.stockpile_tiles.size() == 1 and settings.stockpile_tiles.has(zone) and ground_wood(zone) == 0, "pointer marked only the previously empty natural ground"):
		return false
	await reselect(actor)
	var haul_key := "pickup:%d,%d" % [tree.x, tree.y]
	if not check(game.call("selected_colonist_id") == id and await choose_context(tree, "priority_wood_haul")
			and own_claim(haul_key, id), "same actor takes one real priority haul"):
		return false
	game.call("set_simulation_paused", false)
	var exact_cargo_id := ""
	for _i in 570:
		var cargo: Dictionary = colony.call("cargo_of", id)
		if cargo.get("item_type_id", "") == "wood.log" and int(cargo.get("count", 0)) == logs and ground_wood(tree) == 0:
			exact_cargo_id = str(cargo.get("cargo_id", ""))
		if ground_wood(zone) == logs:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	return check(not exact_cargo_id.is_empty() and ground_wood(tree) == 0 and ground_wood(zone) == logs
		and (colony.call("cargo_of", id) as Dictionary).is_empty() and (colony.call("storage_ids") as Array).is_empty()
		and not (game.call("work_claims") as Dictionary).has(haul_key),
		"same actor transported exact logs to marked ground and released")
