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
	print("EAT_OWN_FOOD %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_EAT_OWN_FOOD passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-eat-own-food.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-eat-own-food-") \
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

func open_resident(actor: Node2D) -> Array:
	hud.call("close_context_menu")
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position, MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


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
	TranslationServer.set_locale("en")
	await frames(45)
	game.call("set_simulation_paused", true)
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var other := str(ids[1])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var colony: Object = game.call("colony_object")
	for worker_id in ids:
		var worker: Node2D = game.call("_colonist_by_id", str(worker_id))
		game.call("_release_auto", worker)
		worker.call("stop")
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(worker_id), job, 0)
	var home: Vector2i = actor.call("world_tile")
	var crib := build_fixture(home, colony, [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2)], "wood_food_bin")
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	if crib.is_empty():
		finish()
		return
	var pantry := str(crib.site)
	var meal := "food.meal"
	if not bool(colony.call("add_storage", pantry, meal, 1).get("ok", false)) \
			or not bool(colony.call("add_cargo", id, meal, 2).get("ok", false)) \
			or not bool(colony.call("add_cargo", other, meal, 1).get("ok", false)):
		finish()
		return
	if not bool(colony.call("set_food_value", id, 100.0)):
		finish()
		return
	var ready := float(colony.call("food_value", id))
	var other_cargo: Dictionary = colony.call("cargo_of", other)
	game.call("select_colonist", 0)
	var rows: Array = await open_resident(actor)
	ck(row_index(rows, "eat_own_food") < 0, "full resident cannot waste their meal")
	if not bool(colony.call("set_food_value", id, 70.0)):
		finish()
		return
	var food_before := float(colony.call("food_value", id))
	rows = await open_resident(actor)
	var row := row_index(rows, "eat_own_food")
	if not ck(row >= 0 and not bool(colony.call("should_seek_food", id)) and food_before < ready,
		"real context offers voluntary eating before automatic hunger threshold"):
		finish()
		return
	game.call("select_colonist", 1)
	var stale: Dictionary = game.call("execute_context_action", "eat_own_food")
	if not ck(not stale.get("ok", false) and int((colony.call("cargo_of", id) as Dictionary).get("count", 0)) == 2
		and colony.call("cargo_of", other) == other_cargo,
		"selection change invalidates the offer and neither resident loses a meal"):
		finish()
		return
	game.call("select_colonist", 0)
	rows = await open_resident(actor)
	row = row_index(rows, "eat_own_food")
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(str(actor.get("work_kind")) == "eat" and int((colony.call("cargo_of", id) as Dictionary).get("count", 0)) == 2
		and float(colony.call("food_value", id)) == food_before,
		"actual click schedules a normal eating cycle without instant consumption"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for elapsed in 700:
		if int((colony.call("cargo_of", id) as Dictionary).get("count", 0)) == 1 and str(actor.get("work_kind")) != "eat":
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(int((colony.call("cargo_of", id) as Dictionary).get("count", 0)) == 1
		and float(colony.call("food_value", id)) > food_before
		and colony.call("cargo_of", other) == other_cargo
		and int(colony.call("storage_total", pantry, meal)) == 1,
		"completed eating consumes exactly one owned meal and raises satiety, without touching other actor or storage")
	finish()
