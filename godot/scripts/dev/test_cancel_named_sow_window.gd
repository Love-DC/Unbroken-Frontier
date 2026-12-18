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
	print("UF_CANCEL_NAMED_SOW %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_CANCEL_NAMED_SOW passed=%d total=%d" % [passed, total])
	quit(0 if total == 4 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-cancel-named-sow.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-cancel-named-sow-") and home.to_lower() == expected.to_lower() \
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
			if plots.size() == 2:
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
	var orchard := candidates(actor.call("world_tile"))
	if orchard.size() != 2:
		finish()
		return
	var a := orchard[0]
	var b := orchard[1]
	var colony: Object = game.call("colony_object")
	var settings: Object = game.call("work_settings_object")
	game.call("select_colonist", 0)
	game.call("set_sowing_paused", true)
	var marked := int(game.call("mark_farm_rect", a, a, false)) == 1
	var added: Dictionary = colony.call("add_cargo", id, Food.FOOD_ITEM_ID, 1)
	if not marked or not bool(added.get("ok", false)):
		finish()
		return
	await open_tile(a)
	if not check(await click_option("sow_berry", "种") and str(actor.get("work_kind")) == "sow"
		and actor.get("work_tile") == a and colony.call("carried_count", id) == 1,
		"named actor receives ordinary native sow order without spending seed yet"):
		finish()
		return
	await open_tile(a)
	var renewed: Dictionary = game.call("command_selected_sow", a)
	check(bool(renewed.get("ok", false)) and not bool((game.call("execute_context_action", "cancel_named_sow") as Dictionary).get("ok", false))
		and bool(actor.get("has_work_target")) and actor.get("work_tile") == a,
		"stale cancellation cannot cancel even a fresh order matching the same resident and plot")
	await open_tile(a)
	if not check(await click_option("cancel_named_sow", "取消这次播种")
		and not bool(actor.get("has_work_target")) and colony.call("carried_count", id) == 1
		and (settings.get("farm_marks") as Dictionary).has(a)
		and species_at(a) == Plant.NONE,
		"native cancellation stops just this order and keeps the same seed and shared mark"):
		finish()
		return
	await open_tile(b)
	if not await click_option("sow_berry", "种"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for i in range(900):
		if species_at(b) == Plant.BERRY_BUSH and colony.call("carried_count", id) == 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	check(species_at(b) == Plant.BERRY_BUSH
		and species_at(a) == Plant.NONE and colony.call("carried_count", id) == 0,
		"same worker plants in second plot and consumes its retained seed exactly once")
	finish()
