extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Plant := preload("res://scripts/world/plant_types.gd")
const Work := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	if pressed:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if dragging else 0
	root.push_input(event, true)
	await process_frame

func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, shift := false) -> void:
	await motion(at, at)
	await button(at, which, true, shift)
	await button(at, which, false, shift)

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("UF_OFF_DUTY_FIELD_HARVEST %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_OFF_DUTY_FIELD_HARVEST passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-off-duty-field-harvest.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-off-duty-field-harvest-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func screen(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func open_tile(origin: Vector2i) -> void:
	hud.call("close_context_menu")
	var world := World.tile_center_world(origin)
	game.call("debug_move_camera", world)
	await frames(4)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (screen(world) - aim) / zoom)
	await frames(4)
	await click(screen(world), MOUSE_BUTTON_RIGHT)





func click_option(action: String, title_prefix: String) -> bool:
	var actions: Array = hud.call("context_menu_actions")
	for i in actions.size():
		if str(actions[i].get("id", "")) != action:
			continue
		var entry := hud.find_child("Action_" + action, true, false) as Button
		if entry == null or not entry.is_visible_in_tree() or not entry.text.contains(title_prefix):
			return false
		await click((hud.call("context_menu_row_rect", i) as Rect2).get_center())
		return true
	return false

func candidates(here: Vector2i) -> Array[Vector2i]:
	var plots: Array[Vector2i] = []
	for dx in range(-4, 5):
		for dy in range(-4, 5):
			if absi(dx) + absi(dy) < 2 or absi(dx) + absi(dy) > 5:
				continue
			# The second plot needs an isolated approach ring that does not contain the actor.
			if plots.size() == 1 and maxi(absi(dx), absi(dy)) < 2:
				continue
			var tile := here + Vector2i(dx, dy)
			if not bool(game.call("_plantable_farm_tile", tile)):
				continue
			var path: Dictionary = game.call("_plan_adjacent", here, tile, 8, 256)
			if not bool(path.get("ok", false)):
				continue
			plots.append(tile)
			if plots.size() == 3:
				return plots
	return plots


func species_at(tile: Vector2i) -> int:
	var data: Dictionary = game.call("plant_cell_anywhere", tile)
	return int(data.get("species", -1))


func run() -> void:
	if not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(20)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not await menu_button("CreateColony"):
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
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	game.call("set_simulation_paused", true)
	await frames(45)
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var id := str(actor.get("stable_id"))
	var nearby := candidates(actor.call("world_tile"))
	if nearby.size() != 3:
		finish()
		return
	var crop := nearby[0]
	var wild := nearby[1]
	var stock := nearby[2]
	var colony: Object = game.call("colony_object")
	var ids: Array = game.call("_living_ids")
	for other_id in ids:
		var resident: Object = game.call("_colonist_by_id", str(other_id))
		game.call("_release_auto", resident)
		resident.call("stop")
		for job in Work.KNOWN_JOBS:
			game.call("set_work_priority", str(other_id), job, 0)
	game.call("select_colonist", 0)
	game.call("set_sowing_paused", true)
	var marked := int(game.call("mark_farm_rect", crop, crop, false)) == 1 \
		and int(game.call("mark_stockpile_rect", stock, stock, false)) == 1
	if not marked or not bool(game.call("debug_set_plant", crop, Plant.BERRY_BUSH, 13.0)) \
		or not bool(game.call("debug_set_plant", wild, Plant.BERRY_BUSH, 13.0)):
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	var key := str(game.call("_berry_key", crop))
	game.call("_dispatch_pass")
	await open_tile(wild)
	var work_off_note := tr("Foraging is off for this resident. Open Work to enable it.")
	var wild_order := hud.find_child("Action_priority_berry_harvest", true, false) as Button
	if not check(wild_order == null and (hud.call("context_menu_notes") as Array).has(work_off_note)
		and work_off_note == "此居民的采集工作已关闭。请在工作面板开启。"
		and str(scheduler.call("owner_of", key)).is_empty()
		and game.call("work_priority_of", id, Work.JOB_FORAGING) == 0,
		"disabled work starts no automatic harvest and offers no override on unmarked wild berries"):
		finish()
		return
	var blocked_cells: Array[Vector2i] = []
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			if dx == 0 and dy == 0:
				continue
			var approach := wild + Vector2i(dx, dy)
			if bool(game.call("is_tile_walkable", approach)) and bool(game.call("debug_block_tile", approach)):
				blocked_cells.append(approach)
	var wild_route: Dictionary = game.call("_plan_adjacent", actor.call("world_tile"), wild, 8, 4096)
	await open_tile(wild)
	var closed_menu_ok := not blocked_cells.is_empty() and not bool(wild_route.get("ok", false)) \
		and bool(hud.call("context_menu_open")) \
		and not (hud.call("context_menu_notes") as Array).has(work_off_note) \
		and hud.find_child("Action_priority_berry_harvest", true, false) == null
	for approach in blocked_cells:
		game.call("debug_unblock_tile", approach)
	if not check(closed_menu_ok, "the same ripe bush with every approach blocked does not blame disabled work"):
		finish()
		return
	await open_tile(crop)
	if not check(not (hud.call("context_menu_notes") as Array).has(work_off_note)
		and await click_option("priority_berry_harvest", "收")
		and str(scheduler.call("owner_of", key)) == id and str(actor.get("work_source")) == "manual"
		and game.call("work_priority_of", id, Work.JOB_FORAGING) == 0,
		"player gives one named harvest on their ripe field without enabling foraging"):
		finish()
		return
	const BERRY := Food.FOOD_ITEM_ID
	game.call("set_simulation_paused", false)
	for i in range(750):
		if int(game.call("ground_item_count", crop, BERRY)) > 0 and str(scheduler.call("owner_of", key)).is_empty():
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var harvested_count := int(game.call("ground_item_count", crop, BERRY))
	var ripe: Dictionary = game.call("plant_info", wild)
	if not check(harvested_count >= 1 and str(scheduler.call("owner_of", key)).is_empty()
		and not bool((game.call("plant_info", crop) as Dictionary).get("mature", true))
		and bool(ripe.get("mature", false)) and game.call("work_priority_of", id, Work.JOB_FORAGING) == 0,
		"field produces real berries while the wild bush and disabled Foraging remain unchanged"):
		finish()
		return
	game.call("set_work_priority", id, Work.JOB_HAULING, 1)
	game.call("set_simulation_paused", false)
	for i in range(1000):
		if int(game.call("ground_item_count", stock, BERRY)) > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var stored := int(game.call("ground_item_count", stock, BERRY))
	check(stored > 0 and stored + int(game.call("ground_item_count", crop, BERRY))
		+ int(colony.call("cargo_total", BERRY)) == harvested_count
		and game.call("work_priority_of", id, Work.JOB_FORAGING) == 0,
		"ordinary hauling physically stores the same field output without duplication or enabling foraging")
	finish()
