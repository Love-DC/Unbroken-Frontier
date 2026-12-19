extends SceneTree

## Native real farm controls with an isolated two-square farming fixture.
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
	print("FARM_TILE_PAUSE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_FARM_TILE_PAUSE passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-farm-tile-pause.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-farm-tile-pause-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Plant := preload("res://scripts/world/plant_types.gd")
const Items := preload("res://scripts/world/item_types.gd")


func toggle_tile_menu(tile: Vector2i) -> bool:
	var rows: Array = await open_site(tile)
	var i := row_index(rows, "farm_pause_tile")
	if i < 0:
		return false
	await click_row(i)
	return true


func seed_count(colony: Object, id: String) -> int:
	var cargo: Dictionary = colony.call("cargo_of", id)
	return int(cargo.get("count", 0)) if cargo.get("item_type_id") == Items.ID_FOOD_BERRY else 0


func wait_for_bush(tile: Vector2i) -> bool:
	game.call("set_simulation_paused", false)
	var planted := false
	for _frame in 1000:
		var state: Dictionary = game.call("plant_cell_anywhere", tile)
		if int(state.get("species", 0)) == Plant.BERRY_BUSH:
			planted = true
			break
		await process_frame
	game.call("set_simulation_paused", true)
	return planted


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-farm-tile-pause"]) \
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
	var worker: Node2D = game.call("_colonist_by_id", id)
	var other: Node2D = game.call("_colonist_by_id", str(ids[1]))
	var here: Vector2i = worker.call("world_tile")
	var other_tile: Vector2i = other.call("world_tile")
	hud = game.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	var colony: Object = game.call("colony_object")
	var settings: Object = game.get("work_settings")
	var scheduler: Object = game.get("scheduler")
	var plots: Array[Vector2i] = []
	for y in range(-3, 4):
		for x in range(-3, 4):
			var tile := here + Vector2i(x, y)
			if tile in [here, other_tile] or bool(game.call("has_ground_items", tile)) \
					or not bool(game.call("_plantable_farm_tile", tile)) \
					or not bool(game.call("_plan_adjacent", here, tile, 4, 1024).get("ok", false)):
				continue
			plots.append(tile)
			if plots.size() == 2:
				break
		if plots.size() == 2:
			break
	if plots.size() != 2:
		finish()
		return
	var first := plots[0]
	var second := plots[1]
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 1 if job == Settings.JOB_FORAGING else 0)
		var actor: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", actor)
		actor.call("stop")
	if not bool(colony.call("add_cargo", id, Items.ID_FOOD_BERRY, 2).get("ok", false)) \
			or int(game.call("mark_farm_rect", first, first, false)) != 1:
		finish()
		return
	var card: Rect2 = hud.call("colonist_strip_button_rect", id)
	if not card.has_area():
		finish()
		return
	await mouse(card.get_center())
	game.call("_dispatch_pass")
	var first_claim: String = game.call("_sow_key", first)
	if not ck(str(scheduler.call("owner_of", first_claim)) == id \
			and str(worker.get("work_kind")) == "sow" and worker.get("work_tile") == first,
			"normal dispatch assigns the first exact farm square before the player pauses it"):
		finish()
		return
	if not ck(await toggle_tile_menu(first) and (settings.get("paused_farm_tiles") as Dictionary).has(first) \
			and not bool(settings.get("sowing_paused")) and not bool(worker.get("has_work_target")) \
			and str(scheduler.call("owner_of", first_claim)).is_empty() and seed_count(colony, id) == 2,
			"real pause click releases only the outstanding automatic job and keeps carried berries"):
		finish()
		return
	if int(game.call("mark_farm_rect", second, second, false)) != 1:
		finish()
		return
	game.call("_dispatch_pass")
	var switched: bool = str(worker.get("work_kind")) == "sow" and worker.get("work_tile") == second
	var planted_other := false
	if switched:
		planted_other = await wait_for_bush(second)
	var first_cell: Dictionary = game.call("plant_cell_anywhere", first)
	if not ck(planted_other and int(first_cell.get("species", -1)) == Plant.NONE and seed_count(colony, id) == 1,
			"another square still actually grows a berry seedling; the paused square remains empty"):
		finish()
		return
	var manual_rows: Array = await open_site(first)
	if not ck(row_index(manual_rows, "sow_berry") >= 0,
			"the same visible paused square still offers manual planting with the carried berry"):
		finish()
		return
	await key(KEY_ESCAPE)
	if not await toggle_tile_menu(first):
		finish()
		return
	game.call("_dispatch_pass")
	var resumed: bool = not (settings.get("paused_farm_tiles") as Dictionary).has(first) \
		and str(worker.get("work_kind")) == "sow" and worker.get("work_tile") == first
	if not ck(resumed and await wait_for_bush(first) and seed_count(colony, id) == 0,
			"real resume click causes just this square to receive and complete normal sowing again"):
		finish()
		return
	if not bool(game.call("debug_set_plant", first, Plant.BERRY_BUSH, 15.5)) or not await toggle_tile_menu(first):
		finish()
		return
	var harvest_candidates: Array = game.call("_berry_candidates")
	var standing_harvest := false
	for entry in harvest_candidates:
		standing_harvest = standing_harvest or entry.get("tile") == first
	var record: Dictionary = settings.call("serialize")
	var restored := Settings.new()
	var persisted: bool = restored.deserialize(record) and restored.paused_farm_tiles.keys() == [first]
	var old_record: Dictionary = record.duplicate(true)
	(old_record.berries as Dictionary).erase("paused_farms")
	var legacy := Settings.new()
	var old_ok: bool = legacy.deserialize(old_record) and legacy.paused_farm_tiles.is_empty()
	if not ck(standing_harvest and persisted and old_ok and bool(game.call("plant_info", first).get("mature", false)),
			"mature paused crop remains harvestable and the save preserves the local setting with old-save default active"):
		finish()
		return
	var removed: bool = int(game.call("mark_farm_rect", first, first, true)) == 1
	var remarked: bool = int(game.call("mark_farm_rect", first, first, false)) == 1
	ck(removed and remarked and (settings.get("paused_farm_tiles") as Dictionary).is_empty() \
			and bool(game.call("plant_info", first).get("mature", false)),
		"removing and re-marking a growing tile keeps the plant but does not resurrect the paused state")
	finish()
