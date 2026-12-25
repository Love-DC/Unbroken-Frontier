extends SceneTree

## Controlled finished pantries; actual pointer order and existing eating transaction.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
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
	print("PERSONAL_PANTRY_MEAL %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_PERSONAL_PANTRY_MEAL passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 9 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-personal-pantry-meal.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-personal-pantry-meal-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()




func locate_pantry(origin: Vector2i, colony: Object, offsets: Array) -> Dictionary:
	if not bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	var chosen: Dictionary = game.call("choose_building", Buildings.TYPE_WOOD_FOOD_BIN)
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
	for frame in range(250):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(125)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var first_id := str(ids[0])
	var other_id := str(ids[1])
	var first: Node2D = game.call("_colonist_by_id", first_id)
	var from: Vector2i = first.call("world_tile")
	var colony: Object = game.call("colony_object")
	var tray := locate_pantry(from, colony, [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2)])
	var alternate := locate_pantry(from, colony, [Vector2i(4, 1), Vector2i(-4, 1), Vector2i(2, -4), Vector2i(-1, 4), Vector2i(3, 3)])
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	if tray.is_empty() or alternate.is_empty():
		finish()
		return
	var site := str(tray.site)
	var other_site := str(alternate.site)
	var tile: Vector2i = tray.tile
	var second: Node2D = game.call("_colonist_by_id", other_id)
	for resident in [first, second]:
		game.call("_release_auto", resident)
		resident.call("stop")
	colony.call("set_food_value", first_id, 75.0)
	colony.call("set_food_value", other_id, 100.0)
	for store in [site, other_site]:
		colony.call("add_storage", store, "food.meal", 2)
		colony.call("add_storage", store, "food.berry", 2)
	var hint := tr("Select one resident, then right-click the food bin to eat.")
	game.call("clear_resident_selection")
	var no_selection: Array = await open_site(tile)
	ck(row_index(no_selection, "eat_from_pantry") < 0 and (hud.call("context_menu_notes") as Array).has(hint),
		"stocked pantry asks the player to select one resident")
	hud.call("close_context_menu")
	var selection: Array[String] = [first_id, other_id]
	game.call("_set_world_selection", selection, first_id)
	var multiple: Array = await open_site(tile)
	ck(row_index(multiple, "eat_from_pantry") < 0 and (hud.call("context_menu_notes") as Array).has(hint),
		"multiple selected residents see the one-resident hint but no action")
	hud.call("close_context_menu")
	game.call("clear_resident_selection")
	colony.call("remove_storage", other_site, "food.meal", 2)
	colony.call("remove_storage", other_site, "food.berry", 2)
	var empty: Array = await open_site(alternate.tile)
	ck(row_index(empty, "eat_from_pantry") < 0 and not (hud.call("context_menu_notes") as Array).has(hint),
		"empty pantry does not advertise a meal command")
	hud.call("close_context_menu")
	colony.call("add_storage", other_site, "food.meal", 2)
	colony.call("add_storage", other_site, "food.berry", 2)
	var hidden: Dictionary = game.call("context_actions_for_target", {"kind": "building",
		"id": site, "type": Buildings.TYPE_WOOD_FOOD_BIN, "tile": tile, "visible": false})
	ck(row_index(hidden.get("actions", []), "eat_from_pantry") < 0
		and not (hidden.get("notes", []) as Array).has(hint), "hidden target exposes no meal hint")
	var scheduler: Object = game.get("scheduler")
	var claim := "eat:storage:" + site
	if not await choose_actor(first, first_id):
		finish()
		return
	var rows: Array = await open_site(tile)
	var row := row_index(rows, "eat_from_pantry")
	ck(row >= 0 and not (hud.call("context_menu_notes") as Array).has(hint),
		"valid single selection sees the real eating action without the selection hint")
	if row < 0:
		finish()
		return
	game.call("select_colonist", 1)
	var changed := str(game.call("selected_colonist_id")) == other_id
	await click_row(row)
	if not ck(changed and str(scheduler.call("owner_of", claim)).is_empty()
		and int(colony.call("storage_total", site, "food.meal")) == 2,
		"expired menu cannot redirect named meal to another selected resident"):
		finish()
		return
	if not await choose_actor(first, first_id):
		finish()
		return
	rows = await open_site(tile)
	row = row_index(rows, "eat_from_pantry")
	if row < 0:
		finish()
		return
	colony.call("remove_storage", site, "food.meal", 1)
	await click_row(row)
	if not ck(str(scheduler.call("owner_of", claim)).is_empty() and int(colony.call("storage_total", site, "food.meal")) == 1,
		"stock-change invalidates the actual old menu without taking another serving"):
		finish()
		return
	rows = await open_site(tile)
	row = row_index(rows, "eat_from_pantry")
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(str(scheduler.call("owner_of", claim)) == first_id and first.get("work_kind") == "eat"
		and int(colony.call("storage_total", site, "food.meal")) == 1,
		"pointer order reserves this exact pantry for the resident before any item is consumed"):
		finish()
		return
	var before: float = colony.call("food_value", first_id)
	game.call("set_simulation_paused", false)
	for elapsed in range(780):
		if float(colony.call("food_value", first_id)) > before:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(float(colony.call("food_value", first_id)) > before
		and int(colony.call("storage_total", site, "food.meal")) == 0
		and int(colony.call("storage_total", site, "food.berry")) == 2
		and int(colony.call("storage_total", other_site, "food.meal")) == 2
		and int(colony.call("storage_total", other_site, "food.berry")) == 2
		and (colony.call("cargo_of", first_id) as Dictionary).is_empty()
		and str(scheduler.call("owner_of", claim)).is_empty(),
		"the selected resident actually consumes exactly one meal from the chosen pantry, not another source or a retrieval")
	finish()
