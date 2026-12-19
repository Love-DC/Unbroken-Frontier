extends SceneTree

## Controlled enclosure and cargo; real sealed menu refusal and reopened delivery.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var setup_stage := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("BLUEPRINT_HAND_ROUTE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("BLUEPRINT_HAND_SETUP step=%d" % setup_stage)
	print("UF_BLUEPRINT_HAND_ROUTE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == (1 if baseline() else 6) else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-blueprint-hand-route.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-blueprint-hand-route-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const LOG := "wood.log"


func baseline() -> bool:
	return OS.get_environment("UF_TEST_OLD_HAND_DELIVERY") == "1"


func adjacent_ring(tile: Vector2i) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			if dx != 0 or dy != 0:
				cells.append(tile + Vector2i(dx, dy))
	return cells


func find_site(colony: Object, here: Vector2i) -> Dictionary:
	for direction: Vector2i in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]:
		for distance in range(3, 7):
			var tile := here + direction * distance
			var gate := tile - direction
			var floor_ok: bool = int(game.call("tile_state", tile)) == World.VISIBLE \
				and bool((colony.call("can_place", Buildings.TYPE_WOOD_WALL, tile) as Dictionary).get("ok", false))
			for neighbor: Vector2i in adjacent_ring(tile):
				floor_ok = floor_ok and int(game.call("tile_state", neighbor)) == World.VISIBLE \
					and game.call("_colonist_on_tile", neighbor) == null \
					and bool((colony.call("can_place", Buildings.TYPE_WOOD_WALL, neighbor) as Dictionary).get("ok", false))
			if floor_ok and bool((game.call("_plan_direct", here, gate, 2000) as Dictionary).get("ok", false)):
				return {"tile": tile, "gate": gate}
	return {}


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
	for frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var other_id := str(ids[1])
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	if not await choose_actor(actor, id):
		finish()
		return
	setup_stage = 1
	var target := find_site(colony, here)
	if target.is_empty():
		finish()
		return
	setup_stage = 2
	var center: Vector2i = target.tile
	var gate: Vector2i = target.gate
	# The ordinary placement gate requires an approach while the site is
	# initially designated. The later enclosure is what makes it unreachable.
	var placed: Dictionary = colony.call("place_blueprint", Buildings.TYPE_WOOD_WALL, center)
	var site := str(placed.get("id", ""))
	if site.is_empty():
		finish()
		return
	setup_stage = 3
	var walls: Dictionary = {}
	for cell: Vector2i in adjacent_ring(center):
		var wall: Dictionary = colony.call("place_building", Buildings.TYPE_WOOD_WALL, cell)
		if not bool(wall.get("ok", false)):
			finish()
			return
		walls[cell] = wall.get("id", "")
	setup_stage = 4
	var cargo: Dictionary = colony.call("add_cargo", id, LOG, 2)
	var start_cargo: Dictionary = colony.call("cargo_of", id)
	if site.is_empty() or not bool(cargo.get("ok", false)) or int(start_cargo.get("count", 0)) != 2:
		finish()
		return
	setup_stage = 5
	var existing_goal := here
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	for offset: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.UP]:
		var small := here + offset
		var hit: Dictionary = game.call("world_hit_at_screen", point(small))
		if hit.get("kind") != "tile" or not bool(hit.get("visible", false)):
			continue
		await mouse(point(small), MOUSE_BUTTON_RIGHT)
		if bool(actor.get("has_move_target")) and actor.get("path_goal_tile") == small:
			existing_goal = small
			break
		hud.call("close_context_menu")
	if existing_goal == here:
		finish()
		return
	setup_stage = 6
	var rows: Array = await open_site(center)
	var row := row_index(rows, "deliver_blueprint")
	var delivery_key := "haul:%s:deliver:%s" % [site, id]
	var scheduler: Object = game.get("scheduler")
	if baseline():
		if row < 0:
			finish()
			return
		await click_row(row)
		ck(str(actor.get("work_source")) == "manual" and not bool(actor.get("has_work_target"))
			and actor.get("path_goal_tile") == existing_goal
			and (colony.call("cargo_of", id) as Dictionary) == start_cargo
			and str(scheduler.call("owner_of", delivery_key)).is_empty(),
			"old menu offers a physically impossible delivery and a genuine click does not start it")
		finish()
		return
	var notes: Array = hud.call("context_menu_notes")
	if not ck(row < 0 and notes.has("There is no route to that target"),
		"the real menu shows no route instead of offering the sealed blueprint delivery"):
		finish()
		return
	if not ck(str(actor.get("work_source")) == "manual" and not bool(actor.get("has_work_target"))
		and actor.get("path_goal_tile") == existing_goal and (colony.call("cargo_of", id) as Dictionary) == start_cargo
		and str(scheduler.call("owner_of", delivery_key)).is_empty(),
		"the older personal move, physical logs and empty destination reservation are unchanged"):
		finish()
		return
	hud.call("close_context_menu")
	if not bool(game.call("demolish_building", str(walls.get(gate, "")))):
		finish()
		return
	rows = await open_site(center)
	row = row_index(rows, "deliver_blueprint")
	if not ck(row >= 0 and str(rows[row].get("label", "")).begins_with("Deliver 2 × ")
		and (colony.call("cargo_of", id) as Dictionary) == start_cargo,
		"opening the approach restores the actual two-log action with the same resident and load"):
		finish()
		return
	# Replace the stack without changing its item or amount while the menu is open.
	colony.call("remove_cargo", id, 2)
	colony.call("add_cargo", id, LOG, 2)
	var replacement: Dictionary = colony.call("cargo_of", id)
	await click_row(row)
	if not ck(int(replacement.get("count", 0)) == 2 and replacement.get("cargo_id") != start_cargo.get("cargo_id")
		and not bool(actor.get("has_work_target")) and actor.get("path_goal_tile") == existing_goal
		and (colony.call("cargo_of", id) as Dictionary) == replacement
		and str(scheduler.call("owner_of", delivery_key)).is_empty(),
		"stale delivery does not replace an existing walk or claim the blueprint"):
		finish()
		return
	rows = await open_site(center)
	row = row_index(rows, "deliver_blueprint")
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(str(actor.get("work_source")) == "manual" and str(actor.get("work_kind")) == "haul"
		and str(actor.get("work_building_id")) == site and str(scheduler.call("owner_of", delivery_key)) == id,
		"the successful native row really assigns the newly reachable original blueprint"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for elapsed in 1100:
		if int((colony.call("delivered_of", site) as Dictionary).get(LOG, 0)) == 2:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(int((colony.call("delivered_of", site) as Dictionary).get(LOG, 0)) == 2
		and (colony.call("cargo_of", id) as Dictionary).is_empty()
		and str(scheduler.call("owner_of", delivery_key)).is_empty(),
		"the named worker reaches the same blueprint and physically deposits both logs")
	finish()
