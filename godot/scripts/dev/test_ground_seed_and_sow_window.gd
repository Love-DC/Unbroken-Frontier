extends SceneTree

## Controlled two-resident carpentry fixture; orders use the actual workshop menu.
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
	print("GROUND_SEED_AND_SOW %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_GROUND_SEED_AND_SOW passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-ground-seed-and-sow.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-ground-seed-and-sow-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const BERRY := "food.berry"
const Plant := preload("res://scripts/world/plant_types.gd")

func wait_with_seed(resident: Node2D, id: String, target: Vector2i, colony: Object) -> bool:
	game.call("set_simulation_paused", false)
	var seen := false
	for elapsed in 1400:
		var cargo: Dictionary = colony.call("cargo_of", id)
		seen = str(resident.get("work_kind")) == "sow" and resident.get("work_tile") == target \
			and cargo.get("item_type_id") == BERRY and int(cargo.get("count", 0)) == 1
		if seen:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	return seen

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
	await frames(125)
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
	var source := here + Vector2i(2, 0)
	for shift in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2), Vector2i(2, 2)]:
		var proposed: Vector2i = here + shift
		if int(game.call("tile_state", proposed)) == World.VISIBLE \
				and bool(game.call("is_tile_walkable", proposed)) \
				and not bool(game.call("has_ground_items", proposed)) \
				and other.call("world_tile") != proposed \
				and bool(game.call("_plan_adjacent", here, proposed, 4, 1024).get("ok", false)):
			source = proposed
			break
	var plots: Array[Vector2i] = []
	for dx in range(-4, 5):
		for dy in range(-4, 5):
			var tile := here + Vector2i(dx, dy)
			if tile != here and tile != source and tile.distance_squared_to(source) <= 16 \
					and bool(game.call("_plantable_farm_tile", tile)) \
					and bool(game.call("_plan_adjacent", source, tile, 4, 1024).get("ok", false)):
				plots.append(tile)
	if plots.size() < 2:
		finish()
		return
	var first: Vector2i = plots[0]
	var second: Vector2i = plots[1]
	if int(game.call("mark_farm_rect", first, first, false)) != 1 \
			or int(game.call("mark_farm_rect", second, second, false)) != 1 \
			or not bool(game.call("_add_ground_items", source, BERRY, 2).get("ok", false)):
		finish()
		return
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
	game.call("set_sowing_paused", true)
	if not await choose_actor(actor, id):
		finish()
		return
	var rows: Array = await open_site(first)
	var row := row_index(rows, "fetch_seed_and_sow")
	if not ck(row >= 0 and (colony.call("storage_ids") as Array).is_empty()
		and int(game.call("ground_item_count", source, BERRY)) == 2,
		"real farm menu can fetch a ground berry before the colony owns a pantry"):
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	var seed_key: String = game.call("_ground_pickup_key", source)
	var plot_key: String = game.call("_sow_key", first)
	await click_row(row)
	var ticket := int(actor.get_meta("manual_sow_ticket", 0))
	var competitor: Dictionary = game.call("pickup_from_tile", other_id, source, 1, BERRY)
	if not ck(str(actor.get("work_kind")) == "sow_fetch" and str(scheduler.call("owner_of", plot_key)) == id
		and str(scheduler.call("owner_of", seed_key)) == id and ticket > 0
		and not bool(competitor.get("ok", false)) and int(game.call("ground_item_count", source, BERRY)) == 2,
		"real click reserves physical source and plot together without moving any item"):
		finish()
		return
	if not ck(await wait_with_seed(actor, id, first, colony)
		and str(scheduler.call("owner_of", plot_key)) == id
		and str(scheduler.call("owner_of", seed_key)).is_empty()
		and int(actor.get_meta("manual_sow_ticket", 0)) == ticket
		and int(game.call("ground_item_count", source, BERRY)) == 1
		and not bool(other.get("has_work_target")),
		"same worker fetched a single berry, released its ground reservation and continued their sow order"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for elapsed in 1400:
		if int((game.call("plant_cell_anywhere", first) as Dictionary).get("species", -1)) == Plant.BERRY_BUSH:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(int((game.call("plant_cell_anywhere", first) as Dictionary).get("species", -1)) == Plant.BERRY_BUSH
		and (colony.call("cargo_of", id) as Dictionary).is_empty() and str(scheduler.call("owner_of", plot_key)).is_empty()
		and int(game.call("ground_item_count", source, BERRY)) == 1,
		"a real new berry plant consumes exactly the carried seed; nothing else is spent"):
		finish()
		return
	rows = await open_site(second)
	row = row_index(rows, "fetch_seed_and_sow")
	if row < 0:
		finish()
		return
	await click_row(row)
	var reserved := str(scheduler.call("owner_of", seed_key)) == id
	var next_key: String = game.call("_sow_key", second)
	var streamer: Object = game.get("_streamer")
	var vanished: Dictionary = streamer.call("remove_ground_items_at", source, BERRY, 1)
	var replacement: Dictionary = game.call("_add_ground_items", source, BERRY, 1)
	game.call("set_simulation_paused", false)
	for elapsed in 1400:
		if not bool(actor.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(reserved and vanished.get("ok", false) and replacement.get("ok", false)
		and not bool(actor.get("has_work_target")) and str(scheduler.call("owner_of", seed_key)).is_empty()
		and str(scheduler.call("owner_of", next_key)).is_empty() and (colony.call("cargo_of", id) as Dictionary).is_empty()
		and int(game.call("ground_item_count", source, BERRY)) == 1
		and int(game.call("plant_cell_anywhere", second).get("species", -1)) == Plant.NONE,
		"same-count source replacement during travel cannot be spent and releases both claims")
	finish()
