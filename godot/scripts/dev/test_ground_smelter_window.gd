extends SceneTree

## Controlled smelter/mineral stock; real shared bill, named fetch and iron output.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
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
	print("GROUND_SMELTER %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_GROUND_SMELTER passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-ground-smelter.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-ground-smelter-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const IRON := "ore.iron"
const INGOT := "metal.copper"
const ACTION := "selected_shared_copper"


func nearest_building(colony: Object, type_id: String, here: Vector2i, aside: Vector2i) -> Dictionary:
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius or (x * aside.x + y * aside.y) <= 0:
					continue
				var at := here + Vector2i(x, y)
				if int(game.call("tile_state", at)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.RIGHT)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.DOWN)) != World.VISIBLE:
					continue
				if game.call("_colonist_on_tile", at) != null or game.call("_colonist_on_tile", at + Vector2i.RIGHT) != null:
					continue
				if not bool((game.call("_plan_direct", here, at + Vector2i.DOWN, 2000) as Dictionary).get("ok", false)):
					continue
				var placed: Dictionary = colony.call("place_building", type_id, at)
				if bool(placed.get("ok", false)):
					return {"id": str(placed.id), "tile": at}
	return {}


func ingots(tile: Vector2i) -> int:
	var result := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			result += int(game.call("ground_item_count", tile + Vector2i(x, y), INGOT))
	return result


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
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	var depot := nearest_building(colony, Buildings.TYPE_MINERAL_DEPOT, here, Vector2i.LEFT)
	var smelter := nearest_building(colony, Buildings.TYPE_IRON_SMELTER, here, Vector2i.RIGHT)
	if depot.is_empty() or smelter.is_empty():
		finish()
		return
	var store_id := str(depot.id)
	var smelter_id := str(smelter.id)
	var smelter_tile: Vector2i = smelter.tile
	var interaction: Vector2i = colony.call("building_interact_tile", smelter_id)
	var ground_tile := here
	for offset: Vector2i in [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2),
		Vector2i(3, 1), Vector2i(-3, 1)]:
		var cell := here + offset
		if not bool(game.call("_stockpile_ground", cell)) or bool(game.call("has_ground_items", cell)):
			continue
		if not bool((game.call("_plan_direct", cell, interaction, 2000) as Dictionary).get("ok", false)):
			continue
		ground_tile = cell
		break
	if ground_tile == here or not await choose_actor(actor, id):
		finish()
		return
	var ore := Items.ID_COPPER_ORE
	var iron := Items.ID_IRON_ORE
	var first: Dictionary = game.call("_add_ground_items", ground_tile, ore, 3)
	var second: Dictionary = game.call("_add_ground_items", ground_tile, iron, 2)
	if not first.get("ok", false) or not second.get("ok", false):
		finish()
		return
	game.call("debug_split_profiles")
	game.call("set_work_priority", id, "production", 4)
	var rows: Array = await open_site(smelter_tile)
	var row := row_index(rows, "alternate_recipe:copper_ingot")
	if row < 0:
		finish()
		return
	await click_row(row)
	rows = await open_site(smelter_tile)
	if not ck(row_index(rows, ACTION) < 0, "a loose ore pile is not silently accepted as a smelter stockpile"):
		finish()
		return
	await key(KEY_ESCAPE)
	if int(game.call("mark_stockpile_rect", ground_tile, ground_tile, false)) != 1:
		finish()
		return
	var stock: Dictionary = colony.call("add_storage", store_id, ore, 2)
	if not stock.get("ok", false):
		finish()
		return
	rows = await open_site(smelter_tile)
	row = row_index(rows, ACTION)
	if row < 0:
		finish()
		return
	await click_row(row)
	var schedule: Dictionary = (game.get("_auto_assignments") as Dictionary).get(id, {})
	if not ck(str(schedule.get("storage", "")) == store_id and not schedule.has("ground_pickup"),
		"visible stocked cabinet remains ahead of the equally usable outdoor pile"):
		finish()
		return
	rows = await open_site(smelter_tile)
	row = row_index(rows, "cancel_selected_shared_iron")
	if row < 0:
		finish()
		return
	await click_row(row)
	var cleared: Dictionary = colony.call("remove_storage", store_id, ore, 2)
	if not cleared.get("ok", false):
		finish()
		return
	rows = await open_site(smelter_tile)
	row = row_index(rows, ACTION)
	if row < 0:
		finish()
		return
	await click_row(row)
	var scheduler: Object = game.get("scheduler")
	var claim: String = game.call("_ground_pickup_key", ground_tile)
	game.call("select_colonist", 1)
	var denied: Dictionary = game.call("command_selected_pickup", ground_tile)
	game.call("select_colonist", 0)
	if not ck(not denied.get("ok", false) and str(scheduler.call("owner_of", claim)) == id
		and int(game.call("ground_item_count", ground_tile, ore)) == 3,
		"the designated worker reserves the exact source and the other cannot poach it"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var carried := false
	for _frame in 1500:
		var bag: Dictionary = colony.call("cargo_of", id)
		if str(actor.get("work_kind")) == "produce" and str(bag.get("item_type_id", "")) == ore \
				and int(bag.get("count", 0)) == 2:
			carried = true
			break
		await process_frame
	if not ck(carried and int(game.call("ground_item_count", ground_tile, ore)) == 1
		and int(game.call("ground_item_count", ground_tile, iron)) == 2
		and str(scheduler.call("owner_of", claim)).is_empty(),
		"same resident takes two copper ore and leaves extra copper and all iron"):
		finish()
		return
	for _frame in 1800:
		if ingots(interaction) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(ingots(interaction) == 1 and int(colony.call("production_remaining", smelter_id)) == 0
		and not bool(colony.call("production_enabled", smelter_id))
		and int(game.call("ground_item_count", ground_tile, iron)) == 2,
		"the same finite copper bill produces one real ingot from the source")
	finish()
