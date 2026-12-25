extends SceneTree

# Controlled resource-control fixture with real menus, worker dispatch and inspector.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const RAW := "food.raw_meat"
var game: Node
var colony: Object
var passed := 0
var checks := 0


func _initialize() -> void:
	run.call_deferred()


func ck(ok: bool, label: String) -> bool:
	checks += 1
	if ok:
		passed += 1
	print("PANTRY_PAUSE %s %s" % ["PASS" if ok else "FAIL", label])
	return ok


func finish() -> void:
	print("UF_STORAGE_CONTROLS %d/%d" % [passed, checks])
	quit(0 if checks == 9 and passed == checks else 1)


func frames(n: int) -> void:
	for i in n:
		await process_frame


func press(name: String) -> bool:
	var button := current_scene.find_child(name, true, false) as Button
	if button == null or not button.is_visible_in_tree():
		return false
	button.pressed.emit()
	return true


func menu_action(tile: Vector2i, action: String) -> bool:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(6)
	var payload: Dictionary = game.call("context_actions_at_screen", root.get_canvas_transform() * World.tile_center_world(tile))
	for row in payload.get("actions", []):
		if row.get("id", "") == action:
			return bool(game.call("execute_context_action", action).get("ok", false))
	return false


func run() -> void:
	if Guard.exact_home("uf-pantry-raw-pause.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	root.size = Vector2i(900, 600)
	change_scene_to_file(MENU)
	await frames(20)
	if not press("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not press("CreateColony"):
		finish()
		return
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	await frames(65)
	game.call("set_simulation_paused", true)
	game.get_node("HUD").call("dismiss_guide")
	TranslationServer.set_locale("en")
	colony = game.call("colony_object")
	var ids: Array = game.call("colonist_ids")
	game.call("debug_reset_work_state")
	game.call("debug_split_profiles")
	for id in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(id), str(job), 0)
	var worker := str(ids[0])
	game.call("set_work_priority", worker, "hauling", 1)
	game.call("set_colonist_work_period", 0, 0.5)
	game.call("select_colonist", 0)
	var actor: Node = game.call("_colonist_by_id", worker)
	var origin: Vector2i = actor.call("world_tile")
	var pantry := ""
	var tile := origin
	for offset in [Vector2i(2,0),Vector2i(-2,0),Vector2i(0,3),Vector2i(0,-3),Vector2i(3,2)]:
		var spot: Vector2i = origin + offset
		if int(game.call("tile_state", spot)) != World.VISIBLE:
			continue
		var made: Dictionary = game.call("place_building", "wood_food_bin", spot)
		if made.get("ok", false):
			pantry = str(made.id)
			tile = spot
			break
	if not ck(not pantry.is_empty() and bool(colony.call("add_cargo", worker, RAW, 1).get("ok", false)), "real storage and carried-meat fixture"):
		finish()
		return
	if not ck(await menu_action(tile, "pantry_meals_only") and not game.call("_automatic_storage_allows", pantry, RAW)
			and game.call("_automatic_storage_allows", pantry, "food.meal"), "meals-only controls the existing policy"):
		finish()
		return
	if not ck(await menu_action(tile, "pantry_mixed") and game.call("_automatic_storage_allows", pantry, RAW), "mixed mode restores raw meat"):
		finish()
		return
	if not ck(await menu_action(tile, "pantry_pause_intake") and colony.call("pantry_intake_paused", pantry), "player pauses intake"):
		finish()
		return
	game.set_process(false)
	game.call("set_simulation_paused", false)
	game.call("_dispatch_pass")
	for i in 12:
		game.call("_advance_simulation", 0.5)
	if not ck(int(colony.call("cargo_total", RAW)) == 1 and int(colony.call("storage_total", pantry, RAW)) == 0
			and not game.call("_automatic_storage_allows", pantry, RAW), "paused bin leaves carried raw meat intact"):
		finish()
		return
	game.call("set_simulation_paused", true)
	if not await menu_action(tile, "pantry_resume_intake"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for i in 100:
		game.call("_advance_simulation", 0.5)
		if int(colony.call("storage_total", pantry, RAW)) == 1:
			break
	if not ck(int(colony.call("storage_total", pantry, RAW)) == 1 and int(colony.call("cargo_total", RAW)) == 0
		and not colony.call("pantry_intake_paused", pantry), "resumed automatic worker deposits exactly the one meat"):
		finish()
		return
	game.call("set_simulation_paused", true)
	var work_site := ""
	var work_tile := origin
	for offset in [Vector2i(4,0),Vector2i(-4,0),Vector2i(0,4),Vector2i(0,-4),Vector2i(4,3),Vector2i(-4,3)]:
		var spot: Vector2i = origin + offset
		if int(game.call("tile_state", spot)) != World.VISIBLE:
			continue
		var made: Dictionary = game.call("place_building", "wood_workshop", spot)
		if made.get("ok", false):
			work_site = str(made.id)
			work_tile = spot
			break
	var unlocked: Dictionary = colony.call("add_research_seconds", "stock_planning", ResearchTree.required_seconds("stock_planning"))
	if not ck(not work_site.is_empty() and unlocked.get("completed", false) and await menu_action(work_tile, "plank_reserve_start"), "existing stock research and reserve action create the mode"):
		finish()
		return
	game.call("_apply_world_inspection", {"kind": "building", "id": work_site, "tile": work_tile}, false)
	var inspected: Dictionary = game.call("inspect_target")
	var expected := TranslationServer.translate("Plank reserve target: %d")
	var lines := PlayerText.inspection_lines(inspected)
	if not ck(inspected.get("production", {}).get("output_reserve", {}).get("target", 0) == 4
			and lines.contains(expected % 4) and not lines.contains("Continuous order"), "left inspection reflects real four-plank order"):
		finish()
		return
	var changed := await menu_action(work_tile, "plank_reserve_change")
	game.call("_apply_world_inspection", {"kind": "building", "id": work_site, "tile": work_tile}, false)
	inspected = game.call("inspect_target")
	lines = PlayerText.inspection_lines(inspected)
	ck(changed and int(colony.call("plank_reserve_target", work_site)) == 8
		and inspected.get("production", {}).get("output_reserve", {}).get("target", 0) == 8
		and lines.contains(expected % 8) and not lines.contains(expected % 4), "left inspection updates to actual eight-plank target")
	finish()
