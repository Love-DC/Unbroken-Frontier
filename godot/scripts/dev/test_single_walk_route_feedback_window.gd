extends SceneTree

## Normal colony UI and a controlled wall ring around a formerly walkable cell.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const NO_ROUTE := "没有通往该目标的路线"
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
	print("SINGLE_WALK_ROUTE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_SINGLE_WALK_ROUTE passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-single-walk-route.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-single-walk-route-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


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
	TranslationServer.set_locale("zh_CN")
	await frames(8)
	var ids: Array = game.call("_living_ids")
	if ids.size() < 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	if not ck(await choose_actor(actor, id), "single selection from actual new-colony input"):
		finish()
		return
	var start: Vector2i = actor.call("world_tile")
	var previous := start
	for offset: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.UP]:
		var tile := start + offset
		await mouse(point(tile), MOUSE_BUTTON_RIGHT)
		if bool(actor.get("has_move_target")) and actor.get("path_goal_tile") == tile:
			previous = tile
			break
		hud.call("close_context_menu")
	if not ck(previous != start, "ordinary right click has an existing move to preserve"):
		finish()
		return
	var serial: int = int(actor.get("move_order_serial"))
	var colony: Object = game.call("colony_object")
	var target := find_site(colony, start)
	if target.is_empty():
		finish()
		return
	var sealed: Vector2i = target.tile
	var wall_ids: Dictionary = {}
	for cell: Vector2i in adjacent_ring(sealed):
		var wall: Dictionary = colony.call("place_building", Buildings.TYPE_WOOD_WALL, cell)
		if not bool(wall.get("ok", false)):
			finish()
			return
		wall_ids[cell] = wall.get("id", "")
	game.call("debug_move_camera", World.tile_center_world(sealed))
	await frames(8)
	var hit: Dictionary = game.call("world_hit_at_screen", point(sealed))
	var route: Dictionary = game.call("find_path", start, sealed)
	if not ck(str(hit.get("kind", "")) == "tile" and bool(hit.get("visible", false)) and bool(hit.get("walkable", false)) \
		and not bool(route.get("ok", false)), "visible empty walkable tile is enclosed"):
		finish()
		return
	await mouse(point(sealed), MOUSE_BUTTON_RIGHT)
	if not ck(str(game.call("toast_text")) == NO_ROUTE and actor.get("path_goal_tile") == previous \
		and int(actor.get("move_order_serial")) == serial and bool(actor.get("has_move_target")), \
		"blocked native right click explains the failure and preserves the real earlier move"):
		finish()
		return
	if not bool(game.call("demolish_building", str(wall_ids.get(target.gate, "")))):
		finish()
		return
	await frames(8)
	await mouse(point(sealed), MOUSE_BUTTON_RIGHT)
	var new_order: bool = actor.get("path_goal_tile") == sealed and int(actor.get("move_order_serial")) > serial
	game.call("set_simulation_paused", false)
	for _frame in 140:
		if actor.call("world_tile") == sealed:
			break
		await process_frame
	ck(new_order and actor.call("world_tile") == sealed,
		"opening the gate allows a new real mouse move and the same resident arrives")
	finish()
