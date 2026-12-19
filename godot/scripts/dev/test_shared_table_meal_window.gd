extends SceneTree

## Native dinner for two, sharing one table and separate physical seats.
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
	print("SHARED_TABLE_MEAL %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_SHARED_TABLE_MEAL passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-shared-table-meal.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-shared-table-meal-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Food := preload("res://scripts/world/food_config.gd")


func choose_group(ids: Array) -> bool:
	var a: Rect2 = hud.call("colonist_strip_button_rect", str(ids[0]))
	var b: Rect2 = hud.call("colonist_strip_button_rect", str(ids[1]))
	if not a.has_area() or not b.has_area():
		return false
	await mouse(a.get_center())
	await mouse(b.get_center(), MOUSE_BUTTON_LEFT, true)
	return game.call("selected_colonist_ids") == ids


func table_fixture(colony: Object, start: Vector2i) -> Dictionary:
	for delta: Vector2i in [Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3)]:
		var table := start + delta
		var options: Array[Vector2i] = []
		for off: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var seat := table + off
			if game.call("tile_state", seat) == World.VISIBLE and game.call("_colonist_on_tile", seat) == null \
					and bool(game.call("is_tile_walkable", seat)) \
					and bool((colony.call("can_place", Buildings.TYPE_WOOD_CHAIR, seat) as Dictionary).get("ok", false)):
				options.append(seat)
		if options.size() < 2 or game.call("tile_state", table) != World.VISIBLE \
				or not bool(game.call("is_tile_walkable", table)) or game.call("_colonist_on_tile", table) != null:
			continue
		var built: Dictionary = colony.call("place_building", Buildings.TYPE_WOOD_TABLE, table)
		if not bool(built.get("ok", false)):
			continue
		var first: Dictionary = colony.call("place_building", Buildings.TYPE_WOOD_CHAIR, options[0])
		if bool(first.get("ok", false)):
			return {"table": table, "first": first.id, "seat_a": options[0], "seat_b": options[1]}
		game.call("demolish_building", str(built.id))
	return {}


func table_menu(tile: Vector2i) -> Array:
	hud.call("close_context_menu")
	return await open_site(tile)


func carried_count(colony: Object, id: String) -> int:
	return int((colony.call("cargo_of", id) as Dictionary).get("count", 0))


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-shared-table-meal"]) \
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
	await frames(120)
	game.call("set_simulation_paused", true)
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id_a := str(ids[0])
	var id_b := str(ids[1])
	var a: Node2D = game.call("_colonist_by_id", id_a)
	var b: Node2D = game.call("_colonist_by_id", id_b)
	var start: Vector2i = a.call("world_tile")
	var colony: Object = game.call("colony_object")
	hud = game.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
		colony.call("set_energy_value", str(resident), 100.0)
		colony.call("set_food_value", str(resident), 65.0)
	if not bool((colony.call("add_cargo", id_a, Food.FOOD_ITEM_ID, 2) as Dictionary).get("ok", false)) \
			or not bool((colony.call("add_cargo", id_b, Food.MEAL_ITEM_ID, 2) as Dictionary).get("ok", false)):
		finish()
		return
	var fixture := table_fixture(colony, start)
	if fixture.is_empty() or not await choose_group(ids):
		finish()
		return
	if not ck(row_index(await table_menu(fixture.table), "share_carried_table_meal") < 0 \
			and carried_count(colony, id_a) == 2 and carried_count(colony, id_b) == 2,
			"one chair cannot redirect or spend either resident's own food"):
		finish()
		return
	var second: Dictionary = colony.call("place_building", Buildings.TYPE_WOOD_CHAIR, fixture.seat_b)
	if not bool(second.get("ok", false)):
		finish()
		return
	var row := row_index(await table_menu(fixture.table), "share_carried_table_meal")
	if not ck(row >= 0, "the same table with two chairs offers one group order"):
		finish()
		return
	await click_row(row)
	var claims: Dictionary = game.call("work_claims")
	var key_a := "eat:chair:" + str(fixture.first)
	var key_b := "eat:chair:" + str(second.id)
	if not ck(claims.has(key_a) and claims.has(key_b) and claims[key_a] != claims[key_b] \
			and carried_count(colony, id_a) == 2 and carried_count(colony, id_b) == 2 \
			and str(a.get("work_kind")) == "eat" and str(b.get("work_kind")) == "eat",
			"one click reserves distinct seats but consumes nothing during setup"):
		finish()
		return
	var seat_tiles: Array = [fixture.seat_a, fixture.seat_b]
	var overlap := false
	game.call("set_simulation_paused", false)
	for _i in 360:
		var at: Vector2i = a.call("world_tile")
		var bt: Vector2i = b.call("world_tile")
		if at != bt and seat_tiles.has(at) and seat_tiles.has(bt) \
				and not bool(a.get("has_move_target")) and not bool(b.get("has_move_target")):
			overlap = true
		if carried_count(colony, id_a) == 1 and carried_count(colony, id_b) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(overlap, "both residents are physically at their different chairs together"):
		finish()
		return
	if not ck(carried_count(colony, id_a) == 1 and carried_count(colony, id_b) == 1 \
			and float(colony.call("food_value", id_a)) > 65.0 and float(colony.call("food_value", id_b)) > 65.0 \
			and not (game.call("work_claims") as Dictionary).has(key_a) \
			and not (game.call("work_claims") as Dictionary).has(key_b),
			"each ate a single real carried item, filling hunger and releasing both chairs"):
		finish()
		return
	finish()
