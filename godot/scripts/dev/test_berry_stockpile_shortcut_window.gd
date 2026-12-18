extends SceneTree

## Controlled colony and stove; actual right-click designation and named cooking.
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
	print("BERRY_STOCKPILE_SHORTCUT %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_BERRY_STOCKPILE_SHORTCUT passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-berry-stockpile-shortcut.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-berry-stockpile-shortcut-") \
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

const BERRY := "food.berry"
const MEAL := "food.meal"
const MARK := "mark_ground_berry_stockpile"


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
	var stove := build_fixture(here, colony, [Vector2i(3, 0), Vector2i(-3, 1),
		Vector2i(2, -2), Vector2i(0, 3)], Buildings.TYPE_WOOD_COOKSTOVE)
	if bool(game.call("architect_status").get("active", false)):
		game.call("toggle_architect")
	if stove.is_empty():
		finish()
		return
	var stove_id := str(stove.site)
	var entry: Vector2i = colony.call("building_interact_tile", stove_id)
	var source := here
	for dx in range(-3, 4):
		for dy in range(-3, 4):
			var trial := here + Vector2i(dx, dy)
			if trial == here or trial.distance_squared_to(entry) <= 2 \
					or not bool(game.call("_stockpile_ground", trial)) or bool(game.call("has_ground_items", trial)):
				continue
			if game.call("_colonist_on_tile", trial) != null:
				continue
			if not bool(game.call("_plan_direct", here, trial, 1024).get("ok", false)) \
					or not bool(game.call("_plan_direct", trial, entry, 1024).get("ok", false)):
				continue
			source = trial
			break
		if source != here:
			break
	if source == here or not bool(game.call("_add_ground_items", source, BERRY, 2).get("ok", false)):
		finish()
		return
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var node: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", node)
		node.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	# Default is shared: put the second resident on an independent disabled
	# copy before enabling A. The dormant stove is never given an auto order.
	var other_id := str(ids[1])
	var other: Node2D = game.call("_colonist_by_id", other_id)
	var original_profile: String = game.call("work_profile_of", id)
	var copy: Dictionary = game.call("duplicate_work_profile", original_profile, "Stocks fixture non-cook")
	if not bool(copy.get("ok", false)) \
			or not bool(game.call("assign_work_profile", [other_id], str(copy.get("id", ""))).get("ok", false)) \
			or not bool(game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 1)) \
			or int(game.call("work_priority_of", id, Settings.JOB_PRODUCTION)) <= 0 \
			or int(game.call("work_priority_of", other_id, Settings.JOB_PRODUCTION)) != 0:
		finish()
		return
	if not await choose_actor(actor, id):
		finish()
		return
	var rows := await open_site(stove.tile)
	var before := row_index(rows, "selected_meal")
	hud.call("close_context_menu")
	rows = await open_site(source)
	var row := row_index(rows, MARK)
	if not ck(before < 0 and row >= 0 and (colony.call("storage_ids") as Array).is_empty(),
		"an unmarked visible berry pile cannot feed the stove and exposes its own designation shortcut"):
		finish()
		return
	await click_row(row)
	var settings: Object = game.get("work_settings")
	var marks: Dictionary = settings.get("stockpile_tiles")
	if not ck(marks.size() == 1 and marks.has(source) and int(game.call("ground_item_count", source, BERRY)) == 2
		and (colony.call("cargo_of", id) as Dictionary).is_empty(),
		"mouse click marks only that tile and neither moves nor spends existing berries"):
		finish()
		return
	rows = await open_site(source)
	if not ck(row_index(rows, MARK) < 0 and row_index(rows, "remove_stockpile_cell") >= 0,
		"second right-click does not offer a duplicate mark and retains ordinary unmark"):
		finish()
		return
	hud.call("close_context_menu")
	rows = await open_site(stove.tile)
	row = row_index(rows, "selected_meal")
	if row < 0:
		finish()
		return
	await click_row(row)
	var scheduler: Object = game.get("scheduler")
	var source_key: String = game.call("_ground_pickup_key", source)
	if not ck(str(actor.get("work_kind")) == "produce_fetch" and str(scheduler.call("owner_of", source_key)) == id
		and int(game.call("ground_item_count", source, BERRY)) == 2,
		"selected resident is explicitly assigned with the newly marked real source and no teleport"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var cooked := 0
	for elapsed in 1500:
		cooked = 0
		for tile: Vector2i in game.call("_production_output_cells", entry):
			cooked += maxi(0, int(game.call("ground_item_count", tile, MEAL)))
		if cooked > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(cooked == 1 and int(game.call("ground_item_count", source, BERRY)) == 1
		and (colony.call("cargo_of", id) as Dictionary).is_empty()
		and (colony.call("cargo_of", other_id) as Dictionary).is_empty()
		and not bool(other.get("has_work_target"))
		and not bool(colony.call("production_enabled", stove_id))
		and str(scheduler.call("owner_of", source_key)).is_empty() and marks.has(source)
		and (colony.call("storage_ids") as Array).is_empty(),
		"the same resident uses one real berry and produces one physical meal without pantry storage")
	finish()
