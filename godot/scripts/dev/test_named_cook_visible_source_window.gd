extends SceneTree

## Controlled fog radius and supplies, actual named-cook menus and work cycles.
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
	print("NAMED_COOK_VISIBLE_SOURCE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_NAMED_COOK_VISIBLE_SOURCE passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-named-cook-visible-source.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-named-cook-visible-source-") \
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

const BERRY := "food.berry"
const MEAL := "food.meal"
const ACTION := "selected_meal"


func meals_near(entry: Vector2i) -> int:
	var out := 0
	for tile: Vector2i in game.call("_production_output_cells", entry):
		out += maxi(0, int(game.call("ground_item_count", tile, MEAL)))
	return out


func wait_for_meals(entry: Vector2i, amount: int) -> bool:
	game.call("set_simulation_paused", false)
	for frame in 1700:
		if meals_near(entry) >= amount:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	return meals_near(entry) == amount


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
	var stove := build_fixture(here, colony, [Vector2i(2, 0), Vector2i(-2, 1),
		Vector2i(1, -2), Vector2i(0, 2)], Buildings.TYPE_WOOD_COOKSTOVE)
	var pantry := build_fixture(here, colony, [Vector2i(6, 0), Vector2i(-6, 1),
		Vector2i(0, 6), Vector2i(0, -6), Vector2i(5, 4), Vector2i(-5, -4)], Buildings.TYPE_WOOD_FOOD_BIN)
	if bool(game.call("architect_status").get("active", false)):
		game.call("toggle_architect")
	if stove.is_empty() or pantry.is_empty():
		finish()
		return
	var stove_id := str(stove.site)
	var pantry_id := str(pantry.site)
	var entry: Vector2i = colony.call("building_interact_tile", stove_id)
	var pantry_entry: Vector2i = colony.call("building_interact_tile", pantry_id)
	var hidden_record: Dictionary = colony.call("get_building", pantry_id)
	var stove_record: Dictionary = colony.call("get_building", stove_id)
	var fog: Object = game.get("fog")
	var radius := 0
	for candidate in [6, 5, 4, 3]:
		fog.call("set_circle_radius", candidate)
		fog.call("refresh_visible")
		if not bool(game.call("_building_visible", hidden_record)) \
				and bool(game.call("_building_visible", stove_record)) \
				and int(game.call("tile_state", entry)) == World.VISIBLE:
			radius = candidate
			break
	if radius <= 0 or not bool(colony.call("add_storage", pantry_id, BERRY, 2).get("ok", false)):
		finish()
		return
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var node: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", node)
		node.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	if not bool(game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 1)) or not await choose_actor(actor, id):
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	var cooking_key := "produce:" + stove_id
	var unfiltered: Array = game.call("_production_candidates", [id], stove_id)
	var rows := await open_site(stove.tile)
	if not ck(row_index(rows, ACTION) < 0 and not bool(game.call("_building_visible", hidden_record))
		and int(colony.call("storage_total", pantry_id, BERRY)) == 2
		and str(scheduler.call("owner_of", cooking_key)).is_empty()
		and unfiltered.size() == 1 and unfiltered[0].get("storage", "") == pantry_id,
		"the sole stocked but hidden pantry does not enable a named order; the separate auto candidate policy still sees it"):
		finish()
		return
	hud.call("close_context_menu")
	var source := here
	for offset in [Vector2i(-2, 0), Vector2i(2, 0), Vector2i(0, 2), Vector2i(0, -2), Vector2i(1, -1)]:
		var trial: Vector2i = here + offset
		if not bool(game.call("_stockpile_ground", trial)) or bool(game.call("has_ground_items", trial)):
			continue
		if not bool(game.call("_plan_direct", trial, here, 1024).get("ok", false)) \
				or not bool(game.call("_plan_direct", trial, entry, 1024).get("ok", false)):
			continue
		source = trial
		break
	if source == here or not bool(game.call("_add_ground_items", source, BERRY, 1).get("ok", false)) \
			or int(game.call("mark_stockpile_rect", source, source, false)) != 1:
		finish()
		return
	rows = await open_site(stove.tile)
	var row := row_index(rows, ACTION)
	var first_plan: Dictionary = game.call("preview_selected_meal_trip", stove_id, id)
	if row < 0:
		finish()
		return
	await click_row(row)
	var ground_key: String = game.call("_ground_pickup_key", source)
	if not ck(first_plan.get("tile") == source and str(first_plan.get("storage", "")).is_empty() \
		and str(scheduler.call("owner_of", ground_key)) == id and str(scheduler.call("owner_of", cooking_key)) == id
		and int(game.call("ground_item_count", source, BERRY)) == 1 and int(colony.call("storage_total", pantry_id, BERRY)) == 2,
		"real native cooking command chooses only the visible ground store and reserves it before moving stock"):
		finish()
		return
	var first_output := await wait_for_meals(entry, 1)
	if not ck(first_output and int(game.call("ground_item_count", source, BERRY)) == 0
		and int(colony.call("storage_total", pantry_id, BERRY)) == 2,
		"actually produces one meal from the visible ground berries, not from the pantry in fog"):
		finish()
		return
	fog.call("set_circle_radius", 12)
	fog.call("refresh_visible")
	rows = await open_site(stove.tile)
	row = row_index(rows, ACTION)
	var second_plan: Dictionary = game.call("preview_selected_meal_trip", stove_id, id)
	if not ck(row >= 0 and bool(game.call("_building_visible", hidden_record))
		and int(game.call("tile_state", pantry_entry)) == World.VISIBLE
		and second_plan.get("storage", "") == pantry_id and second_plan.get("tile") == pantry_entry,
		"revealing both the pantry and its actual entrance makes that exact stock a legal named source"):
		finish()
		return
	await click_row(row)
	var trip: Dictionary = (game.get("_auto_assignments") as Dictionary).get(id, {})
	var correct := str(trip.get("named_ingredient_source", "")) == pantry_id
	var second_output := await wait_for_meals(entry, 2)
	ck(correct and second_output and int(colony.call("storage_total", pantry_id, BERRY)) == 1
		and int(game.call("ground_item_count", source, BERRY)) == 0,
		"the second named trip takes exactly one berry from the same newly visible pantry and actually makes another meal")
	finish()
