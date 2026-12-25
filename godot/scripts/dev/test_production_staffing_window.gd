extends SceneTree

## Controlled carpentry fixture; enter production staffing through the real workshop menu.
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
	print("PRODUCTION_STAFFING %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_PRODUCTION_STAFFING passed=%d total=%d" % [passed, total])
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


func mouse(pos: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT) -> void:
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-production-staffing.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-production-staffing-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func finished_near(colony: Object, here: Vector2i, type_id: String) -> Dictionary:
	for y in range(-4, 5):
		for x in range(-4, 5):
			var tile := here + Vector2i(x, y)
			if tile == here or game.call("tile_state", tile) != World.VISIBLE:
				continue
			if not bool((colony.call("can_place", type_id, tile) as Dictionary).get("ok", false)):
				continue
			var placed: Dictionary = colony.call("place_building", type_id, tile)
			if bool(placed.get("ok", false)):
				return {"id": str(placed.id), "tile": tile}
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


	var site := finished_near(colony, here, Buildings.TYPE_WOOD_WORKSHOP)
	var box := finished_near(colony, here, Buildings.TYPE_WOOD_STORAGE)
	if site.is_empty() or box.is_empty():
		finish()
		return
	var copy: Dictionary = game.call("duplicate_work_profile", game.call("work_profile_of", id))
	if not copy.get("ok", false) or not bool(game.call("assign_work_profile", [id], copy.id).get("ok", false)):
		finish()
		return
	for actor in [worker, other]:
		game.call("_release_auto", actor)
		actor.call("stop")
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 0)
	game.call("set_work_priority", other_id, Settings.JOB_PRODUCTION, 0)
	var stored: Dictionary = colony.call("add_storage", box.id, Items.ID_WOOD_LOG, 1)
	var bill: Dictionary = game.call("command_set_production", site.id, true, 1)
	if not stored.get("ok", false) or not bill.get("ok", false) or not await choose_actor(worker, id):
		finish()
		return
	TranslationServer.set_locale("zh_CN")
	game.call("debug_move_camera", World.tile_center_world(site.tile))
	await frames(8)
	await mouse(point(site.tile))
	await create_timer(0.35).timeout
	var instruction: String = hud.call("inspect_text")
	var rows := await open_site(site.tile)
	var row := row_index(rows, "production_staffing_work")
	if not ck(row >= 0 and instruction.contains("右键工坊打开生产分工"),
			"unstaffed visible workshop tells the player the same direct entry its menu provides"):
		finish()
		return
	await click_row(row)
	if not ck(bool(hud.call("roster_visible")) and hud.call("roster_selection") == [id]
			and str(hud.call("marked_job")) == Settings.JOB_PRODUCTION
			and int(game.call("work_priority_of", id, Settings.JOB_PRODUCTION)) == 0
			and int(game.call("work_priority_of", other_id, Settings.JOB_PRODUCTION)) == 0
			and int(colony.call("production_remaining", site.id)) == 1,
			"opens exact resident and production job, changes no work or order"):
		finish()
		return
	if not ck(await click_node("WorkPriority1", hud)
			and int(game.call("work_priority_of", id, Settings.JOB_PRODUCTION)) == 1
			and int(game.call("work_priority_of", other_id, Settings.JOB_PRODUCTION)) == 0,
			"player enables production for this resident only"):
		finish()
		return
	await key(KEY_ESCAPE)
	rows = await open_site(site.tile)
	ck(row_index(rows, "production_staffing_work") == -1, "no shortcut once production is staffed")
	finish()
