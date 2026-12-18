extends SceneTree

## Controlled two-resident carpentry fixture; orders use the actual workshop menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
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
	print("RESERVE_PANTRY %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_RESERVE_PANTRY passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-reserve-pantry-ownership.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-reserve-pantry-ownership-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func build_fixture(origin: Vector2i, colony: Object, offsets: Array, type_id: String) -> Dictionary:
	if not bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	var chosen: Dictionary = game.call("choose_building", type_id)
	if not bool(chosen.get("ok", false)):
		return {}
	for offset in offsets:
		var tile := origin + Vector2i(offset)
		if not bool((game.call("blueprint_preview_at", tile) as Dictionary).get("valid", false)):
			continue
		var placed: Dictionary = game.call("place_blueprint_at", tile)
		if not bool(placed.get("ok", false)):
			continue
		var site := str(placed.get("id", ""))
		var ledger: Dictionary = game.call("building_bill", site)
		for item in ledger:
			colony.call("deliver_material", site, item, int(ledger[item]))
		colony.call("advance_construction", site, 1000.0)
		if not bool(game.call("is_building_complete", site)):
			return {}
		return {"site": site, "tile": tile}
	return {}

func manhattan(a: Vector2i, b: Vector2i) -> int:
	var d := (a - b).abs()
	return d.x + d.y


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
	hud.call("dismiss_guide")
	await frames(45)
	game.call("set_simulation_paused", true)
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var actor: Node2D = game.call("_colonist_by_id", str(ids[0]))
	var home: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var first := build_fixture(home, colony, [Vector2i(3, 0), Vector2i(4, -1), Vector2i(3, -2)], Buildings.TYPE_WOOD_COOKSTOVE)
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	if first.is_empty():
		finish()
		return
	var reserve := str(first.site)
	var row := row_index(await open_site(first.tile), "production_reserve_two")
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(bool(colony.call("meal_reserve", reserve)) and bool(colony.call("production_enabled", reserve))
		and str(game.call("_meal_reserve_block", reserve)).is_empty(), "first stove has a genuinely active reserve policy while alone"):
		finish()
		return
	var second := build_fixture(home, colony, [Vector2i(-4, 0), Vector2i(-4, 1), Vector2i(-4, -2)], Buildings.TYPE_WOOD_COOKSTOVE)
	var pantry := build_fixture(first.tile, colony, [Vector2i(0, -2), Vector2i(2, 0), Vector2i(2, -2)], Buildings.TYPE_WOOD_FOOD_BIN)
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	if second.is_empty() or pantry.is_empty():
		finish()
		return
	var ordinary := str(second.site)
	var storage := str(pantry.site)
	var reserve_entry: Vector2i = colony.call("building_interact_tile", reserve)
	var regular_entry: Vector2i = colony.call("building_interact_tile", ordinary)
	var pantry_entry: Vector2i = colony.call("building_interact_tile", storage)
	const BERRY := "food.berry"
	const MEAL := "food.meal"
	if not bool(colony.call("add_storage", storage, BERRY, 1).get("ok", false)):
		finish()
		return
	if not ck(str(game.call("_meal_reserve_block", reserve)).contains("one finished stove")
		and manhattan(reserve_entry, pantry_entry) < manhattan(regular_entry, pantry_entry)
		and int(colony.call("storage_total", storage, BERRY)) == 1,
		"policy is paused by the second stove and is still spatially nearest the only stocked pantry"):
		finish()
		return
	for id in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(id), job, 1 if job == Settings.JOB_PRODUCTION else 0)
		var worker: Node2D = game.call("_colonist_by_id", str(id))
		game.call("_release_auto", worker)
		worker.call("stop")
	row = row_index(await open_site(second.tile), "production_1")
	if row < 0:
		finish()
		return
	await click_row(row)
	var ownership: Dictionary = game.call("_crate_ownership", BERRY)
	ck(int(colony.call("production_remaining", ordinary)) == 1
		and str((ownership.owner as Dictionary).get(storage, "")) != reserve,
		"real one-meal order can use the pantry instead of reserving it for an inactive stove")
	game.call("_dispatch_pass")
	var fetch_seen := false
	for candidate_id in ids:
		var worker: Node2D = game.call("_colonist_by_id", str(candidate_id))
		if worker.get("work_kind") == "produce_fetch" and worker.get("work_building_id") == ordinary \
				and worker.get("work_tile") == pantry_entry:
			fetch_seen = true
	ck(fetch_seen and int(colony.call("storage_total", storage, BERRY)) == 1,
		"regular stove now has an actual reserved fetch from the stocked pantry")
	var output: Array = game.call("_production_output_cells", regular_entry)
	game.call("set_simulation_paused", false)
	var meals := 0
	for elapsed in 1200:
		meals = 0
		for cell: Vector2i in output:
			meals += maxi(0, int(game.call("ground_item_count", cell, MEAL)))
		if meals > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(meals == 1 and int(colony.call("storage_total", storage, BERRY)) == 0
		and int(colony.call("production_remaining", ordinary)) == 0
		and bool(colony.call("meal_reserve", reserve)) and bool(colony.call("production_enabled", reserve)),
		"the regular stove consumes one actual berry and makes one actual meal while retaining the reserve setting")
	finish()
