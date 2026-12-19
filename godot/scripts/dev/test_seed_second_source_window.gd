extends SceneTree

## Natural berry source and a controlled unreachable nearer stack; one real named sowing.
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
	print("SEED_SECOND_SOURCE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_SEED_SECOND_SOURCE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 4 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-seed-second-source.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-seed-second-source-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const BERRY := "food.berry"
const MEAL := "food.meal"
const Plant := preload("res://scripts/world/plant_types.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")


func find_wild(collector: Vector2i, farmer: Vector2i) -> Dictionary:
	for distance in range(4, 9):
		for dy in range(-distance, distance + 1):
			for dx in range(-distance, distance + 1):
				if maxi(absi(dx), absi(dy)) != distance:
					continue
				var tile := farmer + Vector2i(dx, dy)
				var info: Dictionary = game.call("_forage_info", tile)
				if bool(info.get("mature", false)) and float(info.get("biomass", 0.0)) >= 1.0 \
						and int(game.call("ground_item_count", tile, BERRY)) == 0 \
						and bool(game.call("_plan_adjacent", collector, tile, 8, 1024).get("ok", false)):
					return {"tile": tile}
	return {}


func ring_slot(origin: Vector2i, avoid: Vector2i, source: Vector2i, colony: Object) -> Dictionary:
	for delta: Vector2i in [Vector2i(-2, 0), Vector2i(2, 0), Vector2i(0, -2), Vector2i(0, 2),
			Vector2i(-2, -2), Vector2i(2, -2), Vector2i(-2, 2), Vector2i(2, 2)]:
		var tile := origin + delta
		var valid := int(game.call("tile_state", tile)) == World.VISIBLE and int(game.call("ground_item_count", tile, BERRY)) == 0
		var walls: Array[Vector2i] = []
		for y in range(-1, 2):
			for x in range(-1, 2):
				if x == 0 and y == 0:
					continue
				var wall := tile + Vector2i(x, y)
				if wall in [avoid, source] or is_instance_valid(game.call("_colonist_on_tile", wall)) \
						or not bool(colony.call("can_place", Buildings.TYPE_WOOD_WALL, wall).get("ok", false)):
					valid = false
				walls.append(wall)
		if not valid:
			continue
		for wall in walls:
			if not bool(colony.call("place_building", Buildings.TYPE_WOOD_WALL, wall).get("ok", false)):
				return {}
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
	game.call("set_sowing_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var aid := str(ids[0])
	var bid := str(ids[1])
	var a: Node2D = game.call("_colonist_by_id", aid)
	var b: Node2D = game.call("_colonist_by_id", bid)
	var collector: Vector2i = a.call("world_tile")
	var farmer: Vector2i = b.call("world_tile")
	var colony: Object = game.call("colony_object")
	var pick := find_wild(collector, farmer)
	if pick.is_empty():
		finish()
		return
	var far: Vector2i = pick.tile
	var chose_a: bool = await choose_actor(a, aid)
	if not chose_a:
		finish()
		return
	var rows: Array = await open_site(far)
	var row := row_index(rows, "priority_berry_harvest")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 19000
	while Time.get_ticks_msec() < deadline and int(game.call("ground_item_count", far, BERRY)) <= 0:
		await process_frame
	game.call("set_simulation_paused", true)
	var original := int(game.call("ground_item_count", far, BERRY))
	if original <= 0:
		print("SEED_PHASE wild_prerequisite")
		finish()
		return
	var ring := ring_slot(farmer, farmer, far, colony)
	if ring.is_empty():
		finish()
		return
	var near: Vector2i = ring.tile
	var seeded: Dictionary = game.call("debug_add_ground_items", near, BERRY, 2)
	var fog: Object = game.get("fog")
	fog.call("refresh_visible")
	var streamer: Object = game.get("_streamer")
	var source: Dictionary = streamer.call("find_ground_stack", BERRY, farmer, 3, [],
		Callable(game, "_ground_seed_is_available"))
	var pickup: Dictionary = game.call("_plan_adjacent", farmer, far, 4, 4096)
	if not bool(seeded.get("ok", false)) or source.get("tile") != near \
			or bool(game.call("_plan_adjacent", farmer, near, 8, 4096).get("ok", false)) \
			or not bool(pickup.get("ok", false)):
		print("SEED_PHASE first_leg")
		finish()
		return
	var plot := farmer
	for radius in range(2, 7):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := farmer + Vector2i(x, y)
				if tile not in [far, near] and game.call("_colonist_on_tile", tile) == null \
						and bool(game.call("_plantable_farm_tile", tile)) \
						and bool(game.call("_plan_adjacent", pickup.goal, tile, 4, 4096).get("ok", false)):
					plot = tile
					break
			if plot != farmer:
				break
		if plot != farmer:
			break
	if not ck(plot != farmer and int(game.call("mark_farm_rect", plot, plot, false)) == 1 \
			and bool(game.call("debug_add_ground_items", plot, MEAL, 1).get("ok", false)),
			"after walls are complete, both measured leg destinations work and the chosen farm square is marked"):
		finish()
		return
	var chose_b: bool = await choose_actor(b, bid)
	if not chose_b:
		print("SEED_PHASE selected_b")
		finish()
		return
	var offered: Dictionary = game.call("_farm_seed_trip_offer", bid, plot)
	if offered.is_empty():
		print("SEED_PHASE offer")
	else:
		print("SEED_PHASE ready")
	rows = await open_site(plot)
	row = row_index(rows, "fetch_seed_and_sow")
	if not ck(row >= 0 and offered.get("entry") == far and offered.get("plot") == plot \
			and offered.get("actor") == bid, "the actual left-selected B gets the right-click fetch-and-sow row for the second source"):
		finish()
		return
	await click_row(row)
	var scheduler: Object = game.get("scheduler")
	var plot_key := "sow:%d,%d" % [plot.x, plot.y]
	var ground_key: String = game.call("_ground_pickup_key", far)
	if not ck(str(scheduler.call("owner_of", plot_key)) == bid and str(scheduler.call("owner_of", ground_key)) == bid,
			"real action pins both plot and exact second source to the same B"):
		finish()
		return
	game.call("set_simulation_paused", false)
	deadline = Time.get_ticks_msec() + 42000
	while Time.get_ticks_msec() < deadline and int(game.call("plant_cell_anywhere", plot).get("species", 0)) != Plant.BERRY_BUSH:
		await process_frame
	game.call("set_simulation_paused", true)
	ck(int(game.call("plant_cell_anywhere", plot).get("species", 0)) == Plant.BERRY_BUSH \
		and int(game.call("ground_item_count", near, BERRY)) == 2 \
		and int(game.call("ground_item_count", far, BERRY)) == original - 1 \
		and int(game.call("ground_item_count", plot, MEAL)) == 1 \
		and str(scheduler.call("owner_of", plot_key)).is_empty(),
		"B uses the second source to plant one real bush while the blocked stack and meal remain")
	finish()
