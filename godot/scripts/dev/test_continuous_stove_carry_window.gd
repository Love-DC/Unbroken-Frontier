extends SceneTree

## Controlled recipe progress and real carried ingredients; native exact stove actions.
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
	print("CONTINUOUS_STOVE_CARRY %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_CONTINUOUS_STOVE_CARRY passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-continuous-stove-carry.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-continuous-stove-carry-") \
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
const ACTION := "selected_shared_meal"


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
	var other_id := str(ids[1])
	var other_actor: Node2D = game.call("_colonist_by_id", other_id)
	var stove := build_fixture(here, colony, [Vector2i(3, 0), Vector2i(-3, 1),
		Vector2i(2, -2), Vector2i(0, 3)], Buildings.TYPE_WOOD_COOKSTOVE)
	if bool(game.call("architect_status").get("active", false)):
		game.call("toggle_architect")
	if stove.is_empty():
		finish()
		return
	var stove_id := str(stove.site)
	var entrance: Vector2i = colony.call("building_interact_tile", stove_id)
	var required := float(colony.call("production_seconds", stove_id))
	var scheduler: Object = game.get("scheduler")
	var key := "produce:" + stove_id
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var node: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", node)
		node.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	var original_profile: String = game.call("work_profile_of", id)
	var copy: Dictionary = game.call("duplicate_work_profile", original_profile, "Continuous stock witness B")
	if required <= 0.0 or not bool(copy.get("ok", false)) \
			or not bool(game.call("assign_work_profile", [other_id], str(copy.get("id", ""))).get("ok", false)) \
			or not bool(game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 1)) \
			or not bool(game.call("set_work_priority", other_id, Settings.JOB_PRODUCTION, 1)) \
			or not bool(game.call("command_set_production", stove_id, true, 0).get("ok", false)) \
			or not await choose_actor(actor, id):
		finish()
		return
	var rows: Array = await open_site(stove.tile)
	if not ck(row_index(rows, ACTION) < 0 and row_index(rows, "selected_meal") < 0
		and bool(colony.call("production_enabled", stove_id)) and int(colony.call("production_remaining", stove_id)) == 0,
		"an ongoing continuous stove exposes no named job to a resident without their own ingredient"):
		finish()
		return
	hud.call("close_context_menu")
	if not bool(colony.call("add_cargo", id, BERRY, 2).get("ok", false)) \
			or not bool(colony.call("add_cargo", other_id, BERRY, 1).get("ok", false)) \
			or not await choose_actor(other_actor, other_id):
		finish()
		return
	rows = await open_site(stove.tile)
	var row := row_index(rows, ACTION)
	if row < 0:
		finish()
		return
	await click_row(row)
	if not await choose_actor(actor, id):
		finish()
		return
	rows = await open_site(stove.tile)
	if not ck(row_index(rows, ACTION) < 0 and str(scheduler.call("owner_of", key)) == other_id
		and str(other_actor.get("work_kind")) == "produce" and int(colony.call("cargo_of", id).get("count", 0)) == 2,
		"other resident's real previously claimed cooking task cannot be reassigned by A"):
		finish()
		return
	hud.call("close_context_menu")
	other_actor.call("stop")
	game.call("_release_auto", other_actor)
	game.call("set_work_priority", other_id, Settings.JOB_PRODUCTION, 0)
	var previous: Dictionary = colony.call("advance_production", stove_id, required * 0.25)
	var progress := float(previous.get("progress", 0.0))
	if not bool(previous.get("ok", false)) or progress <= 0.0 \
			or not bool(game.call("command_set_production", stove_id, false).get("ok", false)):
		finish()
		return
	rows = await open_site(stove.tile)
	if not ck(row_index(rows, ACTION) < 0 and not bool(colony.call("production_enabled", stove_id))
		and is_equal_approx(float(colony.call("production_progress", stove_id)), progress),
		"paused continuous work offers no next assignment and preserves existing progress"):
		finish()
		return
	hud.call("close_context_menu")
	if not bool(game.call("command_set_production", stove_id, true).get("ok", false)):
		finish()
		return
	rows = await open_site(stove.tile)
	row = row_index(rows, ACTION)
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(str(scheduler.call("owner_of", key)) == id and str(actor.get("work_kind")) == "produce"
		and is_equal_approx(float(colony.call("production_progress", stove_id)), progress)
		and int(colony.call("cargo_of", id).get("count", 0)) == 2
		and int(colony.call("production_remaining", stove_id)) == 0 and bool(colony.call("production_enabled", stove_id)),
		"the real next-meal order dispatches the selected carrier without resetting or replacing the continuous bill"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var cooked := 0
	for elapsed in 1400:
		cooked = 0
		for tile: Vector2i in game.call("_production_output_cells", entrance):
			cooked += maxi(0, int(game.call("ground_item_count", tile, MEAL)))
		if cooked > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(cooked == 1 and int(colony.call("cargo_of", id).get("count", 0)) == 1
		and int(colony.call("cargo_of", other_id).get("count", 0)) == 1
		and int(colony.call("production_remaining", stove_id)) == 0 and bool(colony.call("production_enabled", stove_id))
		and not bool(colony.call("meal_reserve", stove_id)) and int(game.call("work_priority_of", other_id, Settings.JOB_PRODUCTION)) == 0,
		"the same named carrier spends their own berry on exactly one real meal and leaves the stove continuous")
	finish()
