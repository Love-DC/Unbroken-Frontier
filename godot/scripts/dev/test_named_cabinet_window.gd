extends SceneTree

## Native named alternate batch: a stale cupboard, then one real transfer and meal.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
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
	print("NAMED_CABINET %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_NAMED_CABINET passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 4 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-named-cabinet.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-named-cabinet-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const Meat := preload("res://scripts/world/item_types.gd").ID_FOOD_RAW_MEAT
const Food := preload("res://scripts/world/food_config.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const MOD := "garden.leaf_meal"
const CROP := "crop.tableleaf"
const MEAT_RECIPE := "meat_meal"
const MEAT_ACTION := "alternate_recipe:" + MEAT_RECIPE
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


func meals(tile: Vector2i) -> int:
	var result := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			result += int(game.call("ground_item_count", tile + Vector2i(x, y), Food.MEAL_ITEM_ID))
	return result


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {"garden.tableleaf": true, MOD: true}).ok \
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
	var aid := str(ids[0])
	var bid := str(ids[1])
	var b: Node2D = game.call("_colonist_by_id", bid)
	var here: Vector2i = b.call("world_tile")
	var colony: Object = game.call("colony_object")
	for resident: String in ids:
		var worker: Node2D = game.call("_colonist_by_id", resident)
		game.call("_release_auto", worker)
		worker.call("stop")
	var pantry := nearest_building(colony, Buildings.TYPE_WOOD_FOOD_BIN, here, Vector2i.LEFT)
	var stove := nearest_building(colony, Buildings.TYPE_WOOD_COOKSTOVE, here, Vector2i.RIGHT)
	if pantry.is_empty() or stove.is_empty():
		finish()
		return
	var sid := str(pantry.id)
	var oven := str(stove.id)
	var key := "produce:" + oven
	var scheduler: Object = game.get("scheduler")
	var interaction: Vector2i = colony.call("building_interact_tile", oven)
	var baseline := meals(interaction)
	if int(colony.call("add_storage", sid, CROP, 1).get("accepted", 0)) != 1 \
			or int(colony.call("add_storage", sid, Food.FOOD_ITEM_ID, 2).get("accepted", 0)) != 2:
		finish()
		return
	var selected: bool = await choose_actor(b, bid)
	var rows: Array = await open_site(stove.tile)
	var row := row_index(rows, "alternate_recipe:" + MOD)
	if not selected or row < 0:
		finish()
		return
	await click_row(row)
	rows = await open_site(stove.tile)
	row = row_index(rows, "selected_alternate_meal")
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(str(scheduler.call("owner_of", key)) == bid and str(b.get("work_kind")) == "produce_fetch" \
			and int(colony.call("storage_total", sid, CROP)) == 1 \
			and (colony.call("cargo_of", bid) as Dictionary).is_empty(),
			"real named mouse action reserves the exact cabinet without moving stock remotely"):
		finish()
		return
	if int(colony.call("remove_storage", sid, CROP, 1).get("removed", 0)) != 1:
		finish()
		return
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 14000
	while Time.get_ticks_msec() < deadline and str(scheduler.call("owner_of", key)) == bid:
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(str(scheduler.call("owner_of", key)).is_empty() and meals(interaction) == baseline \
			and (colony.call("cargo_of", bid) as Dictionary).is_empty() \
			and int(colony.call("storage_total", sid, Food.FOOD_ITEM_ID)) == 2 \
			and int(colony.call("production_remaining", oven)) == 1,
			"withdrawn ingredient releases B's cabinet claim without consuming another item or bill"):
		finish()
		return
	if int(colony.call("add_storage", sid, CROP, 2).get("accepted", 0)) != 2:
		finish()
		return
	rows = await open_site(stove.tile)
	row = row_index(rows, "selected_alternate_meal")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	deadline = Time.get_ticks_msec() + 25000
	var taken := false
	while Time.get_ticks_msec() < deadline:
		var cargo: Dictionary = colony.call("cargo_of", bid)
		if str(b.get("work_kind")) == "produce" and cargo.get("item_type_id") == CROP and int(cargo.get("count", 0)) == 1:
			taken = true
			break
		await process_frame
	if not ck(taken and int(colony.call("storage_total", sid, CROP)) == 1 \
			and (colony.call("cargo_of", aid) as Dictionary).is_empty(),
			"only named B actually withdraws one unit of the registered recipe from that cabinet"):
		finish()
		return
	deadline = Time.get_ticks_msec() + 35000
	while Time.get_ticks_msec() < deadline:
		if meals(interaction) == baseline + 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(meals(interaction) == baseline + 1 and (colony.call("cargo_of", bid) as Dictionary).is_empty() \
		and (colony.call("cargo_of", aid) as Dictionary).is_empty() \
		and int(colony.call("storage_total", sid, CROP)) == 1 \
		and int(colony.call("storage_total", sid, Food.FOOD_ITEM_ID)) == 2 \
		and not bool(colony.call("production_enabled", oven)) \
		and str(scheduler.call("owner_of", key)).is_empty(),
		"named B uses the exact item at the stove; spare leaf, berries and A stay unchanged")
	finish()
