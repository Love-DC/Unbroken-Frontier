extends SceneTree

## Inspect a real bench while its named researcher walks and starts work.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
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
	print("BENCH_INSPECTION %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_BENCH_INSPECTION passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-bench-inspection.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-bench-inspection-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()



func run() -> void:
	TranslationServer.set_locale("en")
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
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var first_id := str(ids[0])
	var first: Node2D = game.call("_colonist_by_id", first_id)
	var from: Vector2i = first.call("world_tile")
	var colony: Object = game.call("colony_object")
	game.call("toggle_architect")
	var chosen: Dictionary = game.call("choose_building", Buildings.TYPE_RESEARCH_BENCH)
	var place := {}
	var tile := from
	if bool(chosen.get("ok", false)):
		for offset in [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2),
			Vector2i(2, 1), Vector2i(-2, -1), Vector2i(3, 0), Vector2i(0, 3)]:
			var candidate: Vector2i = from + Vector2i(offset)
			if not bool((game.call("blueprint_preview_at", candidate) as Dictionary).get("valid", false)):
				continue
			place = game.call("place_blueprint_at", candidate)
			if bool(place.get("ok", false)):
				tile = candidate
				break
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	var site := str(place.get("id", ""))
	var ledger: Dictionary = game.call("building_bill", site)
	if site.is_empty() or ledger.is_empty():
		finish()
		return
	for item in ledger:
		colony.call("deliver_material", site, item, int(ledger[item]))
	colony.call("advance_construction", site, 1000.0)
	var available: Array = colony.call("available_research")
	if not ck(not available.is_empty() and bool(game.call("is_building_complete", site))
		and await choose_actor(first, first_id), "normal world plus one controlled finished bench"):
		finish()
		return
	var tech := str(available[0])
	game.call("set_colonist_work_period", 0, 0.5)
	await mouse(point(tile))
	hud.call("refresh_now")
	if not ck(str(hud.call("inspect_text")).contains("No research assigned to this bench"),
		"finished visible bench is not falsely marked as active"):
		finish()
		return
	var rows: Array = await open_site(tile)
	var row := row_index(rows, "research")
	if row < 0:
		finish()
		return
	await click_row(row)
	await mouse(point(tile))
	hud.call("refresh_now")
	var snap: Dictionary = game.call("inspect_target")
	var studies: Array = snap.get("bench_research", [])
	var during_walk := str(hud.call("inspect_text"))
	if not ck(studies.size() == 1 and studies[0].get("tech") == tech
		and studies[0].get("stage") == "moving"
		and during_walk.contains("Heading here to research: " + str(studies[0].name)),
		"real bench inspection names only the approaching assigned researcher"):
		finish()
		return
	var before: float = game.call("research_seconds", tech)
	game.call("set_simulation_paused", false)
	for elapsed in range(660):
		if float(game.call("research_seconds", tech)) > before:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	hud.call("refresh_now")
	snap = game.call("inspect_target")
	studies = snap.get("bench_research", [])
	var active := str(hud.call("inspect_text"))
	ck(studies.size() == 1 and studies[0].get("tech") == tech and studies[0].get("stage") == "working"
		and int(studies[0].percent) > 0 and active.contains("Researching here: " + str(studies[0].name))
		and active.contains("%d%%" % int(studies[0].percent))
		and float(game.call("research_seconds", tech)) > before
		and first.call("world_tile") == colony.call("building_interact_tile", site),
		"same open card shows real researched progress after the worker arrives")
	finish()
