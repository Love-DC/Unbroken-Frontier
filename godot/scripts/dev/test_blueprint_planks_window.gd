extends SceneTree

## Controlled plank supply fixture; use the actual selected-worker blueprint menu.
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


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("BLUEPRINT_PLANKS %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_BLUEPRINT_PLANKS passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-blueprint-planks.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-blueprint-planks-") \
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


	var site := build_fixture(here, colony, [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2),
		Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3)], Buildings.TYPE_WOOD_STOREHOUSE)
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	if site.is_empty():
		finish()
		return
	var depot := ""
	for offset: Vector2i in [Vector2i(-2, 0), Vector2i(0, -2), Vector2i(2, 0), Vector2i(0, 2), Vector2i(0, -3)]:
		var source := here + offset
		if game.call("tile_state", source) != World.VISIBLE:
			continue
		var placed: Dictionary = game.call("place_building", Buildings.TYPE_WOOD_STORAGE, source)
		if bool(placed.get("ok", false)):
			depot = str(placed.id)
			break
	if depot.is_empty():
		finish()
		return
	var plank := Items.ID_WOOD_PLANK
	var count := int((game.call("building_bill", site.site) as Dictionary).get(plank, 0))
	var seeded: Dictionary = colony.call("add_storage", depot, plank, count + 1)
	if count <= 0 or not seeded.get("ok", false):
		finish()
		return
	var copy: Dictionary = game.call("duplicate_work_profile", game.call("work_profile_of", id))
	if not copy.get("ok", false) or not bool(game.call("assign_work_profile", [id], copy.id).get("ok", false)):
		finish()
		return
	game.call("set_work_priority", id, Settings.JOB_HAULING, 1)
	game.call("set_work_priority", other_id, Settings.JOB_HAULING, 0)
	game.call("set_work_priority", id, Settings.JOB_CONSTRUCTION, 0)
	game.call("set_work_priority", other_id, Settings.JOB_CONSTRUCTION, 0)
	for actor in [worker, other]:
		game.call("_release_auto", actor)
		actor.call("stop")
	game.call("debug_set_food", id, 100.0)
	game.call("debug_set_energy", id, 100.0)
	if not await choose_actor(worker, id):
		finish()
		return
	var rows := await open_site(site.tile)
	var row := row_index(rows, "fetch_blueprint_planks")
	if not ck(row >= 0 and row_index(rows, "fetch_blueprint_logs") < 0
			and str(rows[row].label).contains(str(count)),
			"visible storage offers precisely the remaining planks for the exact blueprint"):
		finish()
		return
	await click_row(row)
	var key := "haul:%s:pickup:%s" % [site.site, plank]
	var scheduler: Object = game.get("scheduler")
	if not ck(str(scheduler.call("owner_of", key)) == id
			and int(colony.call("storage_total", depot, plank)) == count + 1 and not bool(other.get("has_work_target")),
			"click reserves the selected single worker without taking material remotely"):
		finish()
		return
	# The original destination can close while the named resident is still on
	# their collection leg. No stock may move before a legal outgoing route.
	var interaction: Vector2i = colony.call("building_interact_tile", site.site)
	var obstruction: Dictionary = game.call("place_building", Buildings.TYPE_WOOD_WALL, interaction)
	if not obstruction.get("ok", false):
		finish()
		return
	game.call("set_simulation_paused", false)
	for blocked_frame in range(600):
		if str(scheduler.call("owner_of", key)).is_empty():
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(str(scheduler.call("owner_of", key)).is_empty()
			and int(colony.call("storage_total", depot, plank)) == count + 1
			and int((colony.call("missing_materials", site.site) as Dictionary).get(plank, 0)) == count
			and bool((colony.call("cargo_of", id) as Dictionary).is_empty()),
			"new obstruction refuses pickup and releases only this order with all stock intact"):
		finish()
		return
	if not bool(game.call("demolish_building", str(obstruction.id))):
		finish()
		return
	rows = await open_site(site.tile)
	row = row_index(rows, "fetch_blueprint_planks")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	for i in range(900):
		if int((colony.call("missing_materials", site.site) as Dictionary).get(plank, 0)) == 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(int((colony.call("missing_materials", site.site) as Dictionary).get(plank, 0)) == 0
			and int(colony.call("storage_total", depot, plank)) == 1
			and str((colony.call("cargo_of", other_id) as Dictionary).get("item_type_id", "")) != plank,
			"the selected worker took and delivered exactly the required plank units"):
		finish()
		return
	rows = await open_site(site.tile)
	ck(row_index(rows, "fetch_blueprint_planks") < 0 and str(scheduler.call("owner_of", key)).is_empty(),
		"delivery leaves no reservation or stale fetch entry")
	finish()
