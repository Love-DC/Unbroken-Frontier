extends SceneTree

## Real mouse orders at a controlled pantry with a real loaded food pack.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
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
	print("REGISTERED_PANTRY %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_REGISTERED_PANTRY passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 6 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-registered-pantry.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-registered-pantry-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const Meat := preload("res://scripts/world/item_types.gd").ID_FOOD_RAW_MEAT
const Food := preload("res://scripts/world/food_config.gd")
const MOD := "garden.tableleaf"
const CROP := "crop.tableleaf"
const ACTION := "eat_registered_from_pantry:" + CROP
const Launch := preload("res://scripts/rules/world_launch.gd")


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


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {MOD: true}).ok \
			or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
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
	var other_id := str(ids[1])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var other: Node2D = game.call("_colonist_by_id", other_id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
		game.call("debug_set_food", str(resident), 40.0)
	var bin := nearest_building(colony, Buildings.TYPE_WOOD_FOOD_BIN, here, Vector2i.LEFT)
	if bin.is_empty():
		finish()
		return
	var storage := str(bin.id)
	var pantry_tile: Vector2i = bin.tile
	var crop_stock: Dictionary = colony.call("add_storage", storage, CROP, 2)
	var meal_stock: Dictionary = colony.call("add_storage", storage, Food.MEAL_ITEM_ID, 1)
	var berry_stock: Dictionary = colony.call("add_storage", storage, Food.FOOD_ITEM_ID, 2)
	var raw_stock: Dictionary = colony.call("add_storage", storage, Meat, 1)
	var before_a := float(colony.call("food_value", id))
	var before_b := float(colony.call("food_value", other_id))
	if not ck(int(crop_stock.get("accepted", 0)) == 2 and int(meal_stock.get("accepted", 0)) == 1
		and int(berry_stock.get("accepted", 0)) == 2 and int(raw_stock.get("accepted", 0)) == 1
		and Food.restore_for(CROP) == 18.0 and Food.restore_for(Meat) == 0.0 and await choose_actor(actor, id),
		"data-defined positive food and mixed pantry ready"):
		finish()
		return
	var rows := await open_site(pantry_tile)
	var row := row_index(rows, ACTION)
	if not ck(row >= 0 and row_index(rows, "eat_from_pantry") >= 0
			and row_index(rows, "eat_berry_from_pantry") >= 0
			and row_index(rows, "eat_registered_from_pantry:" + Meat) < 0
			and str(rows[row].get("label", "")) == "Eat one Tableleaf from here",
			"real menu names the registered item; original rows retained; raw meat still unavailable"):
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	var claim := "eat:storage:" + storage
	colony.call("add_storage", storage, CROP, 1)
	await click_row(row)
	if not ck(str(scheduler.call("owner_of", claim)).is_empty()
			and int(colony.call("storage_total", storage, CROP)) == 3
			and float(colony.call("food_value", id)) == before_a
			and str(actor.get("work_kind")) != "eat",
			"stale menu does not silently accept the changed inventory or schedule food"):
		finish()
		return
	rows = await open_site(pantry_tile)
	row = row_index(rows, ACTION)
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(str(scheduler.call("owner_of", claim)) == id and str(actor.get("work_kind")) == "eat"
			and int(colony.call("storage_total", storage, CROP)) == 3,
			"fresh explicit choice reserves the chosen resident without premature consumption"):
		finish()
		return
	if not await choose_actor(other, other_id):
		finish()
		return
	rows = await open_site(pantry_tile)
	if not ck(row_index(rows, ACTION) < 0 and row_index(rows, "eat_from_pantry") < 0
			and str(scheduler.call("owner_of", claim)) == id and str(other.get("work_kind")) != "eat",
			"another selected resident cannot overwrite the visible pantry reservation"):
		finish()
		return
	hud.call("close_context_menu")
	game.call("set_simulation_paused", false)
	for frame in 1500:
		if float(colony.call("food_value", id)) > before_a + 16.0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(int(colony.call("storage_total", storage, CROP)) == 2
		and int(colony.call("storage_total", storage, Food.MEAL_ITEM_ID)) == 1
		and int(colony.call("storage_total", storage, Food.FOOD_ITEM_ID)) == 2
		and int(colony.call("storage_total", storage, Meat)) == 1
		and float(colony.call("food_value", id)) > before_a + 16.0
		and float(colony.call("food_value", other_id)) <= before_b
		and str(scheduler.call("owner_of", claim)).is_empty(),
		"the named resident physically ate one exact crop, not other food or the other resident")
	finish()
