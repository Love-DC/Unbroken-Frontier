extends SceneTree

## Controlled two-resident carpentry fixture; orders use the actual workshop menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const ColonyState := preload("res://scripts/world/colony_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var locate_food_bin := false


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("PANTRY_PAUSE_INTAKE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	var marker := "UF_FOOD_BIN_LOCATOR" if locate_food_bin else "UF_PANTRY_PAUSE_INTAKE"
	print("%s passed=%d total=%d" % [marker, passed, total])
	quit(0 if passed == total and total == (4 if locate_food_bin else 5) else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-pantry-pause-intake.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-pantry-pause-intake-") \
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

const MEAL := "food.meal"

func run() -> void:
	locate_food_bin = "--uf-food-bin-locator" in OS.get_cmdline_user_args()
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
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	if locate_food_bin:
		hud.call("refresh_now")
		var locator := hud.find_child("FocusVisibleFoodBin", true, false) as Button
		if not ck(locator != null and not locator.is_visible_in_tree(), "no visible food bin means no locator"):
			finish()
			return
	var target := build_fixture(here, colony, [Vector2i(3, 0), Vector2i(4, -1), Vector2i(-3, 0)], Buildings.TYPE_WOOD_FOOD_BIN)
	var alternate := build_fixture(here, colony, [Vector2i(-3, 2), Vector2i(-3, -1), Vector2i(0, 4)], Buildings.TYPE_WOOD_FOOD_BIN)
	if bool(game.call("architect_status").get("active", false)):
		game.call("toggle_architect")
	if target.is_empty() or alternate.is_empty():
		finish()
		return
	var pantry := str(target.site)
	var other := str(alternate.site)
	if locate_food_bin:
		await check_food_bin_locator(actor, colony, alternate)
		finish()
		return
	if not bool(colony.call("add_storage", pantry, MEAL, 2).get("ok", false)) \
			or not bool(colony.call("add_storage", other, MEAL, 1).get("ok", false)) \
			or not bool(colony.call("add_cargo", id, MEAL, 1).get("ok", false)):
		finish()
		return
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var node: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", node)
		node.call("stop")
	if not await choose_actor(actor, id):
		finish()
		return
	var rows: Array = await open_site(target.tile)
	var row := row_index(rows, "store_carried_food")
	if row < 0:
		finish()
		return
	await click_row(row)
	var carried: Dictionary = colony.call("cargo_of", id)
	if not ck(actor.get("work_building_id") == pantry and actor.get("work_source") == "manual"
		and int(carried.get("count", 0)) == 1 and int(colony.call("storage_total", pantry, MEAL)) == 2,
		"actual mouse queues a held meal for delivery"):
		finish()
		return
	rows = await open_site(target.tile)
	row = row_index(rows, "pantry_pause_intake")
	if row < 0:
		finish()
		return
	await click_row(row)
	var cold := ColonyState.new()
	if not ck(bool(colony.call("pantry_intake_paused", pantry))
		and not bool(game.call("_automatic_storage_allows", pantry, MEAL))
		and bool(game.call("_automatic_storage_allows", other, MEAL))
		and cold.deserialize(colony.call("serialize")) and cold.pantry_intake_paused(pantry)
		and not cold.pantry_intake_paused(other) and int(cold.storage_total(pantry, MEAL)) == 2,
		"pause affects only this pantry, persisted policy and food ledger"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for elapsed in 900:
		if not bool(actor.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(not bool(actor.get("has_work_target")) and colony.call("cargo_of", id) == carried
		and int(colony.call("storage_total", pantry, MEAL)) == 2,
		"already-assigned deposit rechecks the pause and the exact meal stays with its carrier"):
		finish()
		return
	if not bool(colony.call("set_food_value", id, 50.0)):
		finish()
		return
	rows = await open_site(target.tile)
	row = row_index(rows, "eat_from_pantry")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	for elapsed in 900:
		if not bool(actor.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(int(colony.call("storage_total", pantry, MEAL)) == 1 and float(colony.call("food_value", id)) > 50.0
		and colony.call("cargo_of", id) == carried and bool(colony.call("pantry_intake_paused", pantry)),
		"resident really eats existing pantry food without opening intake or spending their own held meal"):
		finish()
		return
	rows = await open_site(target.tile)
	row = row_index(rows, "pantry_resume_intake")
	if row < 0:
		finish()
		return
	await click_row(row)
	rows = await open_site(target.tile)
	row = row_index(rows, "store_carried_food")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	for elapsed in 900:
		if int(colony.call("storage_total", pantry, MEAL)) == 2:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(not bool(colony.call("pantry_intake_paused", pantry)) and int(colony.call("storage_total", pantry, MEAL)) == 2
		and int(colony.call("storage_total", other, MEAL)) == 1 and (colony.call("cargo_of", id) as Dictionary).is_empty(),
		"resume allows the original held meal to arrive, and untouched pantry retains its own stock")
	finish()


func check_food_bin_locator(actor: Node2D, colony: Object, stocked: Dictionary) -> void:
	if not bool(colony.call("add_storage", str(stocked.site), MEAL, 1).get("ok", false)):
		return
	TranslationServer.set_locale("zh_CN")
	if not await choose_actor(actor, str((game.call("_living_ids") as Array)[0])):
		return
	var selected: Array = game.call("selected_colonist_ids")
	var zoom: float = game.call("camera_zoom")
	var tile: Vector2i = stocked.tile
	game.call("debug_move_camera", World.tile_center_world(tile + Vector2i(8, 5)))
	hud.call("refresh_now")
	await frames(5)
	var button := hud.find_child("FocusVisibleFoodBin", true, false) as Button
	if not ck(button != null and button.is_visible_in_tree() and button.text == "定位食物仓" \
			and root.get_visible_rect().encloses(button.get_global_rect()) \
			and (game.call("camera_position") as Vector2).distance_to(World.tile_center_world(tile)) > 8.0,
			"visible stocked food bin offers a readable locator"):
		return
	var clicked: bool = await click_node("FocusVisibleFoodBin", hud)
	await frames(8)
	if not ck(clicked and (game.call("camera_position") as Vector2).distance_to(World.tile_center_world(tile)) < 1.0 \
			and not selected.is_empty() and game.call("selected_colonist_ids") == selected \
			and is_equal_approx(game.call("camera_zoom"), zoom),
			"real mouse centers the stocked food bin without changing selection or zoom"):
		return
	var fog: Object = game.get("fog")
	var state: Object = fog.get("state")
	state.call("clear_visible")
	hud.call("refresh_now")
	ck(not button.is_visible_in_tree() and not bool(game.call("focus_visible_food_bin")),
			"remembered food bins do not expose a camera action")
