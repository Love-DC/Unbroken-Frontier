extends SceneTree

## One real mature wild plant -> carried cuttings -> plant -> mature -> harvest.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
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
	print("WILD_MATERIAL_FARM %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_WILD_MATERIAL_FARM passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 7 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-wild-material-farm.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-wild-material-farm-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Plant := preload("res://scripts/world/plant_types.gd")
const Ecology := preload("res://scripts/world/plant_ecology.gd")
const Chunk := preload("res://scripts/world/chunk_data.gd")
const Items := preload("res://scripts/world/item_types.gd")
const MATERIAL := Items.ID_PLANT_MATERIAL


func carry(colony: Object, id: String) -> int:
	var cargo: Dictionary = colony.call("cargo_of", id)
	return int(cargo.get("count", 0)) if cargo.get("item_type_id") == MATERIAL else 0


func ecology_round_trip() -> bool:
	var original := Chunk.new()
	original.tiles.fill(Plant.TERRAIN_GRASS)
	var berry := Vector2i(1, 1)
	var wild := Vector2i(2, 1)
	if not bool(Ecology.sow_berry(original, berry, 10.0).get("ok", false)):
		return false
	var only_old := Chunk.new()
	only_old.tiles.fill(Plant.TERRAIN_GRASS)
	if not only_old.deserialize_ecology(original.serialize_ecology()) or only_old.get_plant_type(berry) != Plant.BERRY_BUSH:
		return false
	if not bool(Ecology.sow_species(original, wild, 11.0, Plant.WILD).get("ok", false)):
		return false
	var loaded := Chunk.new()
	loaded.tiles.fill(Plant.TERRAIN_GRASS)
	if not loaded.deserialize_ecology(original.serialize_ecology()) or loaded.get_plant_type(wild) != Plant.WILD:
		return false
	var replay := Chunk.new()
	replay.tiles.fill(Plant.TERRAIN_GRASS)
	for event in loaded.plant_history_events_in_time_order():
		if not Ecology.apply_history_event(replay, event):
			return false
	return replay.get_plant_type(berry) == Plant.BERRY_BUSH and replay.get_plant_type(wild) == Plant.WILD


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-wild-material-farm"]) \
			or not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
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
	await frames(120)
	game.call("set_simulation_paused", true)
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	hud = game.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	var colony: Object = game.call("colony_object")
	var here: Vector2i = actor.call("world_tile")
	var missing := Vector2i(999, 999)
	var source := missing
	var plot := missing
	for y in range(-4, 5):
		for x in range(-4, 5):
			var tile := here + Vector2i(x, y)
			if tile == here or tile == (game.call("_colonist_by_id", str(ids[1])) as Node2D).call("world_tile") \
					or bool(game.call("has_ground_items", tile)) \
					or not bool(game.call("_plantable_farm_tile", tile)) \
					or not bool(game.call("_plan_adjacent", here, tile, 4, 1024).get("ok", false)):
				continue
			if source == missing:
				source = tile
			elif tile.distance_squared_to(source) <= 16:
				plot = tile
				break
		if plot != missing:
			break
	if source == missing or plot == missing:
		finish()
		return
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 1 if job == Settings.JOB_FORAGING else 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
	game.call("set_sowing_paused", true)
	if not bool(game.call("debug_set_plant", source, Plant.WILD, Plant.mature_biomass(Plant.WILD) + 1.0)) \
			or int(game.call("mark_farm_rect", plot, plot, false)) != 1:
		finish()
		return
	var card: Rect2 = hud.call("colonist_strip_button_rect", id)
	if not card.has_area():
		finish()
		return
	await mouse(card.get_center())
	if not ck(str(game.call("selected_colonist_id")) == id and carry(colony, id) == 0
			and row_index(await open_site(plot), "sow_wild_material") < 0,
			"an empty marked farm does not offer material planting without physical cuttings"):
		finish()
		return
	await key(KEY_ESCAPE)
	var harvest := row_index(await open_site(source), "harvest_wild_material")
	if harvest < 0:
		finish()
		return
	await click_row(harvest)
	if not ck(str(actor.get("work_source")) == "manual" and str(actor.get("work_kind")) == "forage" \
			and actor.get("work_tile") == source and carry(colony, id) == 0,
			"real context click assigns the selected resident and does not teleport cuttings"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for frame in 1000:
		if carry(colony, id) > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var first := carry(colony, id)
	if not ck(first > 1 and not bool(actor.get("has_work_target")) \
			and int(colony.call("cargo_total", Items.ID_FOOD_BERRY)) == 0,
			"harvesting actually carries existing plant material, not food"):
		finish()
		return
	var sow := row_index(await open_site(plot), "sow_wild_material")
	if sow < 0:
		finish()
		return
	await click_row(sow)
	game.call("set_simulation_paused", false)
	for frame in 1000:
		var cell: Dictionary = game.call("plant_cell_anywhere", plot)
		if int(cell.get("species", 0)) == Plant.WILD:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var cell: Dictionary = game.call("plant_cell_anywhere", plot)
	var orders: Object = game.get("work_settings")
	if not ck(int(cell.get("species", 0)) == Plant.WILD and carry(colony, id) == first - 1 \
			and bool((orders.get("farm_marks") as Dictionary).get(plot, false)) \
			and not (orders.get("berry_marks") as Dictionary).has(plot),
			"planting spends exactly one cutting, keeps the farm marked and does not set a berry order"):
		finish()
		return
	game.set("simulation_scale", 6.0)
	game.call("set_simulation_paused", false)
	for frame in 1000:
		var planted: Dictionary = game.call("plant_info", plot)
		if bool(planted.get("mature", false)):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	game.set("simulation_scale", 1.0)
	var mature: Dictionary = game.call("plant_info", plot)
	var second := row_index(await open_site(plot), "harvest_wild_material")
	if not ck(bool(mature.get("mature", false)) and second >= 0,
			"the simulated crop actually matures and offers the same harvest action"):
		finish()
		return
	await click_row(second)
	game.call("set_simulation_paused", false)
	for frame in 1000:
		if carry(colony, id) > first - 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	cell = game.call("plant_cell_anywhere", plot)
	ck(carry(colony, id) > first - 1 and int(cell.get("species", 0)) == Plant.WILD \
		and int(colony.call("cargo_total", Items.ID_FOOD_BERRY)) == 0,
		"second real harvest yields plant material and leaves the cultivated plant alive")
	ck(ecology_round_trip(), "both old berry and new wild history save, decode and replay without changing event shape")
	finish()
