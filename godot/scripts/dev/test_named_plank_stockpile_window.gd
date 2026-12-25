extends SceneTree

## Controlled two-resident carpentry fixture; orders use the actual workshop menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var stage := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("NAMED_PLANK_STOCKPILE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_NAMED_PLANK_STAGE %d" % stage)
	print("UF_NAMED_PLANK_STOCKPILE passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-named-plank-stockpile.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-named-plank-stockpile-") \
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

func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	stage = 1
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
	stage = 2
	hud = game.get_node("HUD")
	await frames(125)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var other_id := str(ids[1])
	var worker: Node2D = game.call("_colonist_by_id", id)
	var other: Node2D = game.call("_colonist_by_id", other_id)
	var here: Vector2i = worker.call("world_tile")
	var colony: Object = game.call("colony_object")

	stage = 3
	var box := build_fixture(here, colony, [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2)], Buildings.TYPE_WOOD_WORKSHOP)
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	if box.is_empty():
		finish()
		return
	var workshop := str(box.site)
	var copy: Dictionary = game.call("duplicate_work_profile", game.call("work_profile_of", other_id))
	if not copy.get("ok", false) or not bool(game.call("assign_work_profile", [other_id], copy.id).get("ok", false)):
		finish()
		return
	for resident: String in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", resident, job, 1 if resident == id and job == Settings.JOB_PRODUCTION else 0)
		var actor: Object = game.call("_colonist_by_id", resident)
		game.call("_release_auto", actor)
		actor.call("stop")
	game.call("debug_set_food", id, 100.0)
	game.call("debug_set_energy", id, 100.0)
	stage = 4
	var source := here
	for delta: Vector2i in [Vector2i(-3, -1), Vector2i(-2, -2), Vector2i(3, -2), Vector2i(0, -3), Vector2i(2, 2)]:
		var tile := here + delta
		if bool(game.call("_stockpile_ground", tile)) and not bool(game.call("has_ground_items", tile)) \
				and bool(game.call("find_path", here, tile, 256).get("ok", false)):
			source = tile
			break
	if source == here or not bool(game.call("_add_ground_items", source, Items.ID_WOOD_LOG, 1).get("ok", false)) \
			or not await choose_actor(worker, id):
		finish()
		return
	stage = 5
	var rows := await open_site(box.tile)
	if not ck(row_index(rows, "start_selected_single_plank") == -1 and
			int(game.call("ground_item_count", source, Items.ID_WOOD_LOG)) == 1,
			"unmarked raw wood does not create a new fresh-plank action"):
		finish()
		return
	await key(KEY_ESCAPE)
	if int(game.call("mark_stockpile_rect", source, source, false)) != 1:
		finish()
		return
	stage = 6
	var scheduler: Object = game.get("scheduler")
	var key_id := str(game.call("_ground_pickup_key", source))
	if not bool(scheduler.call("claim", key_id, other_id)):
		finish()
		return
	rows = await open_site(box.tile)
	if not ck(row_index(rows, "start_selected_single_plank") == -1 and str(scheduler.call("owner_of", key_id)) == other_id,
			"the existing worker keeps their source reservation"):
		finish()
		return
	await key(KEY_ESCAPE)
	scheduler.call("release", key_id, other_id)
	rows = await open_site(box.tile)
	var row := row_index(rows, "start_selected_single_plank")
	if row >= 0:
		await click_row(row)
	if not ck(row >= 0 and str(scheduler.call("owner_of", key_id)) == id
			and str(scheduler.call("owner_of", "produce:" + workshop)) == id
			and int(game.call("ground_item_count", source, Items.ID_WOOD_LOG)) == 1,
			"clicked order reserves source and workshop without consuming the log"):
		finish()
		return
	stage = 7
	var seen_cargo := false
	var output := 0
	var center: Vector2i = colony.call("building_interact_tile", workshop)
	game.call("set_simulation_paused", false)
	for i in range(1400):
		var cargo: Dictionary = colony.call("cargo_of", id)
		seen_cargo = seen_cargo or (cargo.get("item_type_id", "") == Items.ID_WOOD_LOG and int(cargo.get("count", 0)) == 1)
		var cells: Array = game.call("_production_output_cells", center)
		output = 0
		for tile: Vector2i in cells:
			output += int(game.call("ground_item_count", tile, Items.ID_WOOD_PLANK))
		if output > 0:
			break
		await process_frame
	ck(output == 1 and seen_cargo and int(game.call("ground_item_count", source, Items.ID_WOOD_LOG)) == 0
		and (colony.call("cargo_of", id) as Dictionary).is_empty() and not bool(colony.call("production_enabled", workshop))
		and str(scheduler.call("owner_of", key_id)).is_empty(), "one original log became one real plank through the named worker")
	finish()
