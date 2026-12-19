extends SceneTree

## One existing automatic seed pickup encounters another resident's real cooking reservation.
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
	print("SEED_RESERVATION %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_SEED_RESERVATION passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 3 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-seed-reservation.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-seed-reservation-") \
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


func find_plot(here: Vector2i) -> Dictionary:
	for d in range(2, 6):
		for y in range(-d, d + 1):
			for x in range(-d, d + 1):
				if maxi(absi(x), absi(y)) != d:
					continue
				var tile := here + Vector2i(x, y)
				if bool(game.call("_plantable_farm_tile", tile)) and game.call("_colonist_on_tile", tile) == null \
						and int(game.call("mark_farm_rect", tile, tile, false)) == 1:
					return {"tile": tile}
	return {}


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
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
	var cook := str(ids[0])
	var farmer := str(ids[1])
	var a: Node2D = game.call("_colonist_by_id", cook)
	var b: Node2D = game.call("_colonist_by_id", farmer)
	var here: Vector2i = a.call("world_tile")
	var colony: Object = game.call("colony_object")
	for resident: String in ids:
		var worker: Node2D = game.call("_colonist_by_id", resident)
		game.call("_release_auto", worker)
		worker.call("stop")
	var pantry := nearest_building(colony, Buildings.TYPE_WOOD_FOOD_BIN, here, Vector2i.LEFT)
	var stove := nearest_building(colony, Buildings.TYPE_WOOD_COOKSTOVE, here, Vector2i.RIGHT)
	var plot := find_plot(here)
	if pantry.is_empty() or stove.is_empty() or plot.is_empty():
		finish()
		return
	var storage := str(pantry.id)
	var oven := str(stove.id)
	var stored := int(colony.call("add_storage", storage, Food.FOOD_ITEM_ID, 1).get("accepted", 0))
	var farm: Vector2i = plot.tile
	var entry: Vector2i = colony.call("building_interact_tile", storage)
	var out: Vector2i = colony.call("building_interact_tile", oven)
	var baseline := meals(out)
	var candidates: Array = game.call("_farm_candidates", [farmer])
	if stored != 1 or candidates.size() != 1 or candidates[0].get("building") != storage:
		finish()
		return
	var candidate: Dictionary = candidates[0]
	var plan: Dictionary = game.call("_plan_direct", b.call("world_tile"), entry, 4096)
	if not bool(plan.get("ok", false)):
		finish()
		return
	candidate["plan"] = plan
	if not bool(game.call("_assign_work", b, farmer, candidate)):
		finish()
		return
	var chosen: bool = await choose_actor(a, cook)
	var rows: Array = await open_site(stove.tile)
	var row := row_index(rows, "selected_meal")
	if not chosen or row < 0:
		finish()
		return
	await click_row(row)
	var scheduler: Object = game.get("scheduler")
	var oven_key := "produce:" + oven
	var farm_key := "sow:%d,%d" % [farm.x, farm.y]
	var extra_plot := find_plot(here)
	if not ck(str(scheduler.call("owner_of", oven_key)) == cook and str(scheduler.call("owner_of", farm_key)) == farmer \
			and str(a.get("work_kind")) == "produce_fetch" and str(b.get("work_kind")) == "sow_fetch" \
			and int(game.call("_free_stock", storage, Food.FOOD_ITEM_ID)) == 0 \
			and not extra_plot.is_empty() and (game.call("_farm_candidates", [farmer]) as Array).is_empty(),
			"real cook click reserves the only berry and a new automatic farm candidate cannot choose it"):
		finish()
		return
	# Make the already-valid automatic farmer reach the real entrance first.
	# Invoke its usual work-cycle endpoint; do not touch the storage or cargo.
	var original_pos: Vector2 = b.global_position
	var endpoint: Vector2 = World.tile_center_world(entry)
	b.global_position = endpoint
	game.call("_apply_seed_fetch_cycle", b, entry)
	if not ck(int(colony.call("storage_total", storage, Food.FOOD_ITEM_ID)) == 1 \
			and (colony.call("cargo_of", farmer) as Dictionary).is_empty() \
			and str(scheduler.call("owner_of", farm_key)).is_empty() \
			and str(scheduler.call("owner_of", oven_key)) == cook,
			"the farmer's real pickup-at-arrival endpoint leaves the existing reservation and berry untouched"):
		finish()
		return
	b.global_position = original_pos
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 42000
	while Time.get_ticks_msec() < deadline:
		if meals(out) == baseline + 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(meals(out) == baseline + 1 and int(colony.call("storage_total", storage, Food.FOOD_ITEM_ID)) == 0 \
		and (colony.call("cargo_of", farmer) as Dictionary).is_empty() \
		and str(scheduler.call("owner_of", oven_key)).is_empty(),
		"the existing cook uses the previously reserved berry and actually finishes one meal")
	finish()
