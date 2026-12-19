extends SceneTree

## Controlled real room and five seats; normal eating from a selected ground meal.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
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
	print("DINING_SEALED_ROOM %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_DINING_SEALED_ROOM passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-dining-sealed-room.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-dining-sealed-room-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const MEAL := "food.meal"
const DIRECTIONS: Array[Vector2i] = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]


func open_ground(tile: Vector2i) -> bool:
	return int(game.call("tile_state", tile)) == World.VISIBLE \
		and bool(game.call("is_tile_walkable", tile)) and (game.call("building_at", tile) as Dictionary).is_empty() \
		and game.call("_colonist_on_tile", tile) == null


func build_layout(here: Vector2i) -> Dictionary:
	for direction in DIRECTIONS:
		var center := here + direction * 3
		var seat := here - direction * 5
		var table := here - direction * 6
		var meal := here - direction
		if not open_ground(seat) or not open_ground(table) or not open_ground(meal):
			continue
		if not bool(game.call("_plan_direct", here, seat, 1024).get("ok", false)):
			continue
		var rows: Array = []
		for dx in range(-2, 3):
			for dy in range(-2, 3):
				if maxi(absi(dx), absi(dy)) == 2:
					rows.append({"type": Buildings.TYPE_WOOD_WALL, "tile": center + Vector2i(dx, dy)})
		rows.append({"type": Buildings.TYPE_WOOD_TABLE, "tile": center})
		for d in DIRECTIONS:
			rows.append({"type": Buildings.TYPE_WOOD_CHAIR, "tile": center + d})
		rows.append({"type": Buildings.TYPE_WOOD_TABLE, "tile": table})
		rows.append({"type": Buildings.TYPE_WOOD_CHAIR, "tile": seat})
		var feasible := true
		for row: Dictionary in rows:
			if not open_ground(row.tile):
				feasible = false
				break
		if not feasible:
			continue
		var placed := true
		for row: Dictionary in rows:
			if not bool(game.call("place_building", row.type, row.tile).get("ok", false)):
				placed = false
				break
		return {"center": center, "seat": seat, "meal": meal} if placed else {}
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
	var pair := build_layout(here)
	if pair.is_empty():
		finish()
		return
	var center: Vector2i = pair.center
	var seat: Vector2i = pair.seat
	var meal: Vector2i = pair.meal
	var sealed := 0
	for d in DIRECTIONS:
		var inside := center + d
		var room: Dictionary = colony.call("room_at", inside, true)
		var members: Array = room.get("closed_cells", [])
		if bool(colony.call("is_dining_seat", inside)) and members.has(inside) and not members.has(here) \
				and int(game.call("tile_state", inside)) == World.VISIBLE \
				and here.distance_squared_to(inside) < here.distance_squared_to(seat) \
				and not bool(game.call("_plan_direct", inside, here, 1024).get("ok", false)):
			sealed += 1
	if not ck(sealed == 4 and bool(colony.call("is_dining_seat", seat))
		and bool(game.call("_plan_direct", here, seat, 1024).get("ok", false)),
		"four nearer visible valid chairs are inside a genuinely closed doorless room; fifth is reachable"):
		finish()
		return
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var node: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", node)
		node.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	game.call("debug_set_food", id, 70.0)
	if not bool(game.call("_add_ground_items", meal, MEAL, 1).get("ok", false)) or not await choose_actor(actor, id):
		finish()
		return
	var rows := await open_site(meal)
	var row := row_index(rows, "eat_ground_meal")
	if not ck(row >= 0 and int(game.call("ground_item_count", meal, MEAL)) == 1,
		"actual ground meal is available to the selected resident"):
		finish()
		return
	await click_row(row)
	if not ck(str(actor.get("work_kind")) == "eat" and int(game.call("ground_item_count", meal, MEAL)) == 1,
		"normal named food order starts without immediately moving the serving"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var dining_seen := false
	for elapsed in 1400:
		var map: Dictionary = game.get("_food_targets")
		var target: Dictionary = map.get(id, {})
		dining_seen = dining_seen or (bool(target.get("dining", false)) and target.tile == seat)
		if not bool(actor.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(dining_seen, "actual dining task chooses the reachable fifth chair rather than giving up at four sealed candidates")
	ck(actor.call("world_tile") == seat and float(colony.call("food_value", id)) > 95.0
		and int(game.call("ground_item_count", meal, MEAL)) == 0 and int(colony.call("cargo_total", MEAL)) == 0
		and bool(game.call("work_note_contains", id, "ate at table")),
		"resident reaches the outside seat and consumes exactly the one real serving")
	finish()
