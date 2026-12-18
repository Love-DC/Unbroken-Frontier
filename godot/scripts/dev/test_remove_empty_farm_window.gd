extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Plant := preload("res://scripts/world/plant_types.gd")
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
	print("UF_REMOVE_EMPTY_FARM %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_REMOVE_EMPTY_FARM passed=%d total=%d" % [passed, total])
	quit(0 if total == 4 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-remove-empty-farm.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-remove-empty-farm-") and home.to_lower() == expected.to_lower() \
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
	var target := nearby[0]
	var crop := nearby[1]
	var stock := nearby[2]
	var colony: Object = game.call("colony_object")
	var settings: Object = game.call("work_settings_object")
	var fields: Dictionary = settings.get("farm_marks")
	var stockpiles: Dictionary = settings.get("stockpile_tiles")
	var marked := int(game.call("mark_farm_rect", target, target, false)) == 1 \
		and int(game.call("mark_farm_rect", crop, crop, false)) == 1 \
		and int(game.call("mark_stockpile_rect", stock, stock, false)) == 1
	if not marked:
		finish()
		return
	await open_tile(crop)
	var button := hud.find_child("Action_remove_empty_farm_square", true, false) as Button
	if not check(button != null and button.is_visible_in_tree(), "empty field shows its precise removal action"):
		finish()
		return
	var streamer: Object = game.get("_streamer")
	var planted: Dictionary = streamer.call("sow_berry", crop, game.call("simulation_time"))
	var stale: Dictionary = game.call("execute_context_action", "remove_empty_farm_square")
	if not check(bool(planted.get("ok", false)) and not bool(stale.get("ok", false)) and fields.has(crop)
		and species_at(crop) == Plant.BERRY_BUSH, "new crop rejects stale removal and keeps both the living plant and field mark"):
		finish()
		return
	game.call("_release_auto", actor)
	actor.call("stop")
	game.call("set_work_priority", id, "foraging", 1)
	var seed: Dictionary = colony.call("add_cargo", id, Food.FOOD_ITEM_ID, 1)
	game.call("_dispatch_pass")
	var scheduler: Object = game.get("scheduler")
	var key := str(game.call("_sow_key", target))
	if not check(bool(seed.get("ok", false)) and scheduler.call("owner_of", key) == id
		and str(actor.get("work_source")) == "auto" and str(actor.get("work_kind")) == "sow",
		"existing dispatcher really assigns the actor to sow in the empty marked square"):
		finish()
		return
	await open_tile(target)
	check(await click_option("remove_empty_farm_square", "取消该空地的农区标记")
		and not fields.has(target) and fields.has(crop) and stockpiles.has(stock)
		and not bool(actor.get("has_work_target")) and str(scheduler.call("owner_of", key)).is_empty()
		and colony.call("carried_count", id) == 1 and species_at(crop) == Plant.BERRY_BUSH
		and species_at(target) == Plant.NONE, "native removal releases only that auto-sow claim and does not consume seed, touch crop or storage")
	finish()
