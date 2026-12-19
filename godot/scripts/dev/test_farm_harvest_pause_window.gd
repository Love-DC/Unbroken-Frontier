extends SceneTree

## Native real harvest pause controls and two mature isolated berry plots.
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
	print("FARM_HARVEST_PAUSE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_FARM_HARVEST_PAUSE passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-farm-harvest-pause.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-farm-harvest-pause-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Food := preload("res://scripts/world/food_config.gd")
const Plant := preload("res://scripts/world/plant_types.gd")


func act(tile: Vector2i, action: String) -> bool:
	hud.call("close_context_menu")
	var i := row_index(await open_site(tile), action)
	if i < 0:
		return false
	await click_row(i)
	return true


func advance_until_harvest(tile: Vector2i, old: int) -> bool:
	game.call("set_simulation_paused", false)
	var got_output := false
	for _frame in 900:
		if int(game.call("ground_item_count", tile, Food.FOOD_ITEM_ID)) > old:
			got_output = true
			break
		await process_frame
	game.call("set_simulation_paused", true)
	return got_output


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-farm-harvest-pause"]) \
			or not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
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
	for _frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	await frames(120)
	game.call("set_simulation_paused", true)
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var worker: Node2D = game.call("_colonist_by_id", id)
	var other: Node2D = game.call("_colonist_by_id", str(ids[1]))
	var here: Vector2i = worker.call("world_tile")
	var other_tile: Vector2i = other.call("world_tile")
	hud = game.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	var settings: Object = game.get("work_settings")
	var scheduler: Object = game.get("scheduler")
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 1 if job == Settings.JOB_FORAGING else 0)
		var actor: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", actor)
		actor.call("stop")
	var plots: Array[Vector2i] = []
	for y in range(-3, 4):
		for x in range(-3, 4):
			var tile := here + Vector2i(x, y)
			if tile in [here, other_tile] or bool(game.call("has_ground_items", tile)) \
					or not bool(game.call("_plantable_farm_tile", tile)) \
					or not bool(game.call("_plan_adjacent", here, tile, 4, 1024).get("ok", false)):
				continue
			if plots.is_empty() or tile.distance_squared_to(plots[0]) >= 9:
				plots.append(tile)
			if plots.size() == 2:
				break
		if plots.size() == 2:
			break
	if plots.size() != 2:
		finish()
		return
	var a := plots[0]
	var b := plots[1]
	if not bool(game.call("debug_set_plant", a, Plant.BERRY_BUSH, 18.0)) \
			or not bool(game.call("debug_set_plant", b, Plant.BERRY_BUSH, 18.0)) \
			or int(game.call("mark_farm_rect", a, a, false)) != 1:
		finish()
		return
	var card: Rect2 = hud.call("colonist_strip_button_rect", id)
	if not card.has_area():
		finish()
		return
	await mouse(card.get_center())
	game.call("_dispatch_pass")
	var source_a: String = game.call("_berry_key", a)
	var owner: String = str(scheduler.call("owner_of", source_a))
	var assigned: Node2D = game.call("_colonist_by_id", owner)
	if not ck(is_instance_valid(assigned) and str(assigned.get("work_kind")) == "forage" and assigned.get("work_tile") == a,
			"first mature plot already has a genuine ordinary automatic harvest ticket"):
		finish()
		return
	if not ck(await act(a, "farm_pause_harvest_tile") and bool(settings.call("farm_pause_active", a, Settings.FARM_PAUSE_HARVEST)) \
			and not bool(settings.call("farm_pause_active", a, Settings.FARM_PAUSE_SOW)) \
			and str(scheduler.call("owner_of", source_a)).is_empty() and not bool(assigned.get("has_work_target")) \
			and bool(game.call("plant_info", a).get("mature", false)) and int(game.call("ground_item_count", a, Food.FOOD_ITEM_ID)) == 0,
			"real click cancels only local ordinary harvesting without losing crop, roots or sowing policy"):
		finish()
		return
	if not await act(a, "farm_pause_tile") or int(game.call("mark_farm_rect", b, b, false)) != 1:
		finish()
		return
	game.call("_dispatch_pass")
	if not ck(await advance_until_harvest(b, 0) and int(game.call("ground_item_count", a, Food.FOOD_ITEM_ID)) == 0 \
			and bool(game.call("plant_info", a).get("mature", false)),
			"the separate ordinary farm actually harvests while the paused crop stays ripe"):
		finish()
		return
	if not ck(await act(a, "priority_berry_harvest") and await advance_until_harvest(a, 0) \
			and bool(settings.call("farm_pause_active", a, Settings.FARM_PAUSE_HARVEST)),
			"an explicit manual harvest of the paused plot produces actual berries without clearing its preference"):
		finish()
		return
	var stored: Dictionary = settings.call("serialize")
	var restored := Settings.new()
	var exact := restored.deserialize(stored) and restored.farm_pause_active(a, Settings.FARM_PAUSE_SOW) \
		and restored.farm_pause_active(a, Settings.FARM_PAUSE_HARVEST) and not restored.farm_pause_active(b, Settings.FARM_PAUSE_HARVEST)
	var old: Dictionary = stored.duplicate(true)
	(old.berries as Dictionary)["paused_farms"] = [[a.x, a.y]]
	var legacy := Settings.new()
	var old_ok := legacy.deserialize(old) and legacy.farm_pause_active(a, Settings.FARM_PAUSE_SOW) \
		and not legacy.farm_pause_active(a, Settings.FARM_PAUSE_HARVEST)
	if not ck(exact and old_ok, "both pause controls share one save record; extant two-coordinate records still mean sow-only"):
		finish()
		return
	var old_count: int = game.call("ground_item_count", a, Food.FOOD_ITEM_ID)
	if not bool(game.call("debug_set_plant", a, Plant.BERRY_BUSH, 18.0)) \
			or not await act(a, "farm_pause_harvest_tile"):
		finish()
		return
	game.call("_dispatch_pass")
	ck(await advance_until_harvest(a, old_count) and bool(settings.call("farm_pause_active", a, Settings.FARM_PAUSE_SOW)) \
		and not bool(settings.call("farm_pause_active", a, Settings.FARM_PAUSE_HARVEST)),
		"resuming the local automatic harvest really produces another crop yield and leaves sowing pause on")
	finish()
