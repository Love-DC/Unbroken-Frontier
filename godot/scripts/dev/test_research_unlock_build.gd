extends SceneTree

## Real research order, earned unlock and normal click-to-place through a bench shortcut.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Research := preload("res://scripts/world/research_tree.gd")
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
	print("RESEARCH_UNLOCK_BUILD %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_RESEARCH_UNLOCK_BUILD passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 6 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-research-unlock-build.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-research-unlock-build-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()



func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	print("UF_RESEARCH_UNLOCK_STAGE scene")
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	print("UF_RESEARCH_UNLOCK_STAGE menu")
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
	print("UF_RESEARCH_UNLOCK_STAGE ordinary_world")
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
	print("UF_RESEARCH_UNLOCK_STAGE bench")
	var site := str(place.get("id", ""))
	var ledger: Dictionary = game.call("building_bill", site)
	if site.is_empty() or ledger.is_empty():
		finish()
		return
	for item in ledger:
		colony.call("deliver_material", site, item, int(ledger[item]))
	colony.call("advance_construction", site, 1000.0)
	TranslationServer.set_locale("zh_CN")
	for id in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
		var resident: Node = game.call("_colonist_by_id", id)
		game.call("_release_auto", resident)
		resident.call("stop")
	print("UF_RESEARCH_UNLOCK_STAGE selection")
	if not await choose_actor(first, first_id):
		finish()
		return
	var drill := "plan_research_building:" + Buildings.TYPE_DEEP_DRILLER
	var scanner := "plan_research_building:" + Buildings.TYPE_UNDERGROUND_SCANNER
	print("UF_RESEARCH_UNLOCK_STAGE research_menu")
	var rows: Array = await open_site(tile)
	var research_row := row_index(rows, "research")
	if not ck(research_row >= 0 and row_index(rows, drill) < 0 and row_index(rows, scanner) < 0
		and not bool(colony.call("is_unlocked", Research.TECH_DEEP_DRILLING)),
		"visible finished bench offers research but neither locked building"):
		finish()
		return
	await click_row(research_row)
	if not ck(first.get("work_source") == "manual" and first.get("work_building_id") == site
		and first.get("work_tech") == Research.TECH_DEEP_DRILLING,
		"real menu assigns deep drilling to the selected resident"):
		finish()
		return
	print("UF_RESEARCH_UNLOCK_STAGE research_work")
	game.call("set_simulation_paused", false)
	for frame in range(1300):
		if bool(colony.call("is_unlocked", Research.TECH_DEEP_DRILLING)):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(bool(colony.call("is_unlocked", Research.TECH_DEEP_DRILLING))
		and not bool(colony.call("is_unlocked", Research.TECH_SCANNER)),
		"the resident actually works and earns exactly the first technology"):
		finish()
		return
	rows = await open_site(tile)
	var drill_row := row_index(rows, drill)
	if not ck(drill_row >= 0 and row_index(rows, scanner) < 0
		and str(rows[drill_row].get("label", "")).contains("深层钻机"),
		"only the earned building is offered in Chinese"):
		finish()
		return
	var before: int = colony.call("building_count")
	await click_row(drill_row)
	var placement: Dictionary = game.call("architect_status")
	if not ck(placement.state == "placing" and placement.type_id == Buildings.TYPE_DEEP_DRILLER
		and int(colony.call("building_count")) == before and str(game.call("selected_colonist_id")) == first_id,
		"shortcut enters regular Architect preview without creating a building or changing the selected resident"):
		finish()
		return
	print("UF_RESEARCH_UNLOCK_STAGE placement_target")
	var placement_tile := Vector2i.ZERO
	var found := false
	for x in range(-5, 6):
		for y in range(-5, 6):
			var candidate := from + Vector2i(x, y)
			if game.call("tile_state", candidate) == World.VISIBLE \
					and bool((game.call("blueprint_preview_at", candidate) as Dictionary).get("valid", false)):
				placement_tile = candidate
				found = true
				break
		if found:
			break
	if not found:
		finish()
		return
	game.call("debug_move_camera", World.tile_center_world(placement_tile))
	await frames(8)
	await mouse(point(placement_tile))
	var built: Dictionary = game.call("building_at", placement_tile)
	ck(str(built.get("type", "")) == Buildings.TYPE_DEEP_DRILLER
		and int(colony.call("building_count")) == before + 1
		and not bool(colony.call("is_unlocked", Research.TECH_SCANNER)),
		"the normal final left click actually places a deep drill and grants no other research")
	finish()
