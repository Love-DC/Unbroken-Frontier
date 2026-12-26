extends SceneTree

## Controlled two-resident carpentry fixture; orders use the actual workshop menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const VISIBLE_SOURCES := "--uf-named-plank-visible-sources"

class FixtureVisibility extends RefCounted:
	var keys: Dictionary = {}
	var hidden: Array[Vector2i] = []

	func includes(tile: Vector2i) -> bool:
		return keys.has("%d,%d" % [tile.x, tile.y]) and tile not in hidden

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
	print("SINGLE_NAMED_PLANK %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	if VISIBLE_SOURCES in OS.get_cmdline_user_args():
		print("UF_NAMED_PLANK_VISIBLE_SOURCES passed=%d total=%d" % [passed, total])
		quit(0 if passed == total and total == 3 else 1)
		return
	print("UF_SINGLE_NAMED_PLANK passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-single-named-plank.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-single-named-plank-") \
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
	for frame in range(250):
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
	TranslationServer.set_locale("zh_CN")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var other_id := str(ids[0])
	var chosen_id := str(ids[1])
	var other: Node2D = game.call("_colonist_by_id", other_id)
	var chosen: Node2D = game.call("_colonist_by_id", chosen_id)
	var from: Vector2i = other.call("world_tile")
	var colony: Object = game.call("colony_object")
	var crate := build_fixture(from, colony, [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2)],
		Buildings.TYPE_WOOD_STORAGE)
	var carpentry := build_fixture(from, colony, [Vector2i(4, 1), Vector2i(-4, 1), Vector2i(2, -4), Vector2i(-1, 4), Vector2i(3, 3)],
		Buildings.TYPE_WOOD_WORKSHOP)
	var second: Dictionary = {}
	if VISIBLE_SOURCES in OS.get_cmdline_user_args():
		second = build_fixture(from, colony, [Vector2i(-2, 0), Vector2i(0, -2),
			Vector2i(0, 2), Vector2i(2, 0), Vector2i(-3, -2), Vector2i(3, -2)],
			Buildings.TYPE_WOOD_STORAGE)
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	if crate.is_empty() or carpentry.is_empty():
		finish()
		return
	var storage := str(crate.site)
	var workshop := str(carpentry.site)
	var workshop_tile: Vector2i = carpentry.tile
	var claim := "produce:" + workshop
	for id in [other_id, chosen_id]:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 1 if job == Settings.JOB_PRODUCTION else 0)
	for actor in [other, chosen]:
		game.call("_release_auto", actor)
		actor.call("stop")
	TranslationServer.set_locale("en")
	if not await choose_actor(chosen, chosen_id):
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	if VISIBLE_SOURCES in OS.get_cmdline_user_args():
		await verify_visible_sources(colony, chosen_id, workshop, workshop_tile, storage, second)
		finish()
		return
	var rows: Array = await open_site(workshop_tile)
	ck(row_index(rows, "start_selected_single_plank") < 0 and not bool(colony.call("production_enabled", workshop)),
		"an empty bench without a visible reachable input offers no single-person job")
	hud.call("close_context_menu")
	if not bool(colony.call("add_storage", storage, Items.ID_WOOD_LOG, 4).get("ok", false)):
		finish()
		return
	rows = await open_site(workshop_tile)
	var open_single := row_index(rows, "start_selected_single_plank") >= 0
	var removed: Dictionary = colony.call("remove_storage", storage, Items.ID_WOOD_LOG, 4)
	var refused: Dictionary = game.call("execute_context_action", "start_selected_single_plank")
	if not ck(open_single and removed.get("ok", false) and not refused.get("ok", false)
		and str(scheduler.call("owner_of", claim)).is_empty() and not bool(chosen.get("has_work_target"))
		and not bool(colony.call("production_enabled", workshop)) and int(colony.call("production_remaining", workshop)) == 0,
		"an input lost after opening the menu does not create a bill or reservation"):
		finish()
		return
	hud.call("close_context_menu")
	if not bool(colony.call("add_storage", storage, Items.ID_WOOD_LOG, 4).get("ok", false)):
		finish()
		return
	game.call("command_set_production", workshop, true, 4)
	colony.call("advance_production", workshop, 0.25)
	game.call("command_set_production", workshop, false)
	rows = await open_site(workshop_tile)
	if not ck(row_index(rows, "start_selected_single_plank") < 0 and row_index(rows, "production_toggle") >= 0
		and int(colony.call("production_remaining", workshop)) == 4
		and is_equal_approx(float(colony.call("production_progress", workshop)), 0.25),
		"genuine paused batch remains untouched and explicitly resumable"):
		finish()
		return
	hud.call("close_context_menu")
	if not bool(colony.call("discard_paused_batch", workshop)):
		finish()
		return
	rows = await open_site(workshop_tile)
	var named_row := row_index(rows, "start_selected_single_plank")
	if named_row < 0:
		finish()
		return
	await click_row(named_row)
	if not ck(str(scheduler.call("owner_of", claim)) == chosen_id and str(chosen.get("work_kind")) == "produce_fetch"
		and int(colony.call("production_remaining", workshop)) == 1 and bool(colony.call("production_enabled", workshop))
		and not bool(other.get("has_work_target")) and int(colony.call("storage_total", storage, Items.ID_WOOD_LOG)) == 4,
		"one real click creates exactly one task and immediately reserves it for the selected resident"):
		finish()
		return
	# Interruption while moving must never turn a personal instruction into public work.
	scheduler.call("claim", "independent-test-claim", chosen_id)
	chosen.call("stop")
	game.call("_release_auto", chosen)
	ck(not colony.call("production_enabled", workshop) and colony.call("production_remaining", workshop) == 1
		and scheduler.call("owner_of", "independent-test-claim") == chosen_id
		and scheduler.call("owner_of", claim) == "" and colony.call("storage_total", storage, Items.ID_WOOD_LOG) == 4,
		"interrupted personal bill stays paused and cannot dispatch another worker")
	scheduler.call("release", "independent-test-claim", chosen_id)
	if not colony.call("discard_paused_batch", workshop):
		finish()
		return
	rows = await open_site(workshop_tile)
	named_row = row_index(rows, "start_selected_single_plank")
	if not ck(named_row >= 0, "new personal order can use released source"):
		finish()
		return
	await click_row(named_row)
	var interact: Vector2i = colony.call("building_interact_tile", workshop)
	var output: Array = game.call("_production_output_cells", interact)
	game.call("set_simulation_paused", false)
	var planks := 0
	for elapsed in 1200:
		planks = 0
		for cell: Vector2i in output:
			planks += maxi(0, int(game.call("ground_item_count", cell, Items.ID_WOOD_PLANK)))
		if planks > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(planks == 1 and not bool(colony.call("production_enabled", workshop))
		and int(colony.call("production_remaining", workshop)) == 0
		and int(colony.call("storage_total", storage, Items.ID_WOOD_LOG)) == 3
		and int(colony.call("cargo_total", Items.ID_WOOD_LOG)) == 0,
		"one actual log becomes one actual plank and the finite order stops")
	finish()


## Visibility is held by the fixture only while the real menu opens and commits.
## Restore live fog before running the actual pickup and production simulation.
func verify_visible_sources(colony: Object, id: String, workshop: String,
		tile: Vector2i, first: String, second: Dictionary) -> void:
	if second.is_empty():
		return
	var other := str(second.site)
	for storage in [first, other]:
		if int(colony.call("add_storage", storage, Items.ID_WOOD_LOG, 2).get("accepted", 0)) != 2:
			return
	var order: Dictionary = {"actor_id": id, "workshop": workshop}
	var unfiltered: Dictionary = game.call("_named_production_trip", order)
	var masked := str(unfiltered.get("storage", ""))
	if masked not in [first, other]:
		return
	var visible := other if masked == first else first
	var fog_controller: Object = game.get("fog")
	var state: Object = fog_controller.get("state")
	var visibility := FixtureVisibility.new()
	for k in state.call("visible_keys"):
		visibility.keys[str(k)] = true
	var record: Dictionary = colony.call("get_building", masked)
	var origin := Vector2i(int(record.get("x", 0)), int(record.get("y", 0)))
	var footprint: Array = Buildings.footprint_cells(str(record.get("type", "")), origin)
	var interact: Vector2i = colony.call("building_interact_tile", masked)
	if footprint.is_empty() or interact in footprint or not visibility.includes(interact):
		return
	state.call("bind_visibility_provider", visibility)
	visibility.hidden = [interact]
	var rows := await open_site(tile)
	var trip: Dictionary = game.call("_named_plank_trip", order)
	var shadow_only := ck(bool(game.call("_building_visible", record))
		and int(game.call("tile_state", interact)) == World.EXPLORED
		and row_index(rows, "start_selected_single_plank") >= 0 and trip.get("storage") == visible,
		"visible warehouse with an obscured interaction cell does not mask another eligible source")
	hud.call("close_context_menu")
	for cell: Vector2i in footprint:
		visibility.hidden.append(cell)
	rows = await open_site(tile)
	trip = game.call("_named_plank_trip", order)
	var row := row_index(rows, "start_selected_single_plank")
	var visible_offer := ck(not bool(game.call("_building_visible", record))
		and row >= 0 and trip.get("storage") == visible,
		"an explored but hidden warehouse does not mask a visible eligible source")
	if shadow_only and visible_offer:
		await click_row(row)
	state.call("bind_visibility_provider", null)
	if not shadow_only or not visible_offer:
		return
	var claimed: String = str(game.get("scheduler").call("owner_of", "produce:" + workshop))
	var output: Array = game.call("_production_output_cells", colony.call("building_interact_tile", workshop))
	game.call("set_simulation_paused", false)
	var planks := 0
	for elapsed in 1200:
		planks = 0
		for cell: Vector2i in output:
			planks += maxi(0, int(game.call("ground_item_count", cell, Items.ID_WOOD_PLANK)))
		if planks > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(claimed == id and planks == 1 and not bool(colony.call("production_enabled", workshop))
		and int(colony.call("storage_total", masked, Items.ID_WOOD_LOG)) == 2
		and int(colony.call("storage_total", visible, Items.ID_WOOD_LOG)) == 1
		and int(colony.call("cargo_total", Items.ID_WOOD_LOG)) == 0,
		"right-click order consumes one log from the visible warehouse and yields one plank")
