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
	print("UF_STOCKPILE_TO_FIELD %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_STOCKPILE_TO_FIELD passed=%d total=%d" % [passed, total])
	quit(0 if total == 4 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-stockpile-to-field.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-stockpile-to-field-") and home.to_lower() == expected.to_lower() \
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
	var nearby := candidates(actor.call("world_tile"))
	if nearby.is_empty():
		finish()
		return
	var tile := nearby[0]
	var colony: Object = game.call("colony_object")
	var settings: Object = game.call("work_settings_object")
	var stock: Dictionary = settings.get("stockpile_tiles")
	var fields: Dictionary = settings.get("farm_marks")
	game.call("select_colonist", 0)
	game.call("set_sowing_paused", true)
	var marked := int(game.call("mark_stockpile_rect", tile, tile, false)) == 1
	var seed: Dictionary = colony.call("add_cargo", id, Food.FOOD_ITEM_ID, 1)
	var rejected: Dictionary = game.call("command_selected_sow", tile)
	if not check(marked and bool(seed.get("ok", false)) and not bool(rejected.get("ok", false))
		and int(game.call("mark_farm_rect", tile, tile, false)) == 0 and stock.has(tile) and not fields.has(tile),
		"ordinary farm painting and manual sow cannot overwrite the stockpile"):
		finish()
		return
	await open_tile(tile)
	var action := hud.find_child("Action_stockpile_to_farm", true, false) as Button
	if action == null or not action.is_visible_in_tree():
		finish()
		return
	var log_id := "wood.log"
	var dropped: Dictionary = game.call("debug_add_ground_items", tile, log_id, 2)
	var stale: Dictionary = game.call("execute_context_action", "stockpile_to_farm")
	if not check(bool(dropped.get("ok", false)) and not bool(stale.get("ok", false))
		and stock.has(tile) and not fields.has(tile) and game.call("ground_item_count", tile, log_id) == 2,
		"when actual goods arrive after the menu opens, conversion does not move them or the zone"):
		finish()
		return
	var cleared: Dictionary = game.call("debug_remove_ground_items", tile, log_id, 2)
	if not bool(cleared.get("ok", false)):
		finish()
		return
	await open_tile(tile)
	if not check(await click_option("stockpile_to_farm", "把空堆放格改为浆果田")
		and not stock.has(tile) and fields.has(tile) and game.call("ground_item_count", tile, log_id) == 0,
		"native click switches an empty stockpile to a real berry-field mark"):
		finish()
		return
	await open_tile(tile)
	if not await click_option("sow_berry", "种植浆果"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for i in range(900):
		if species_at(tile) == Plant.BERRY_BUSH and colony.call("carried_count", id) == 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	check(species_at(tile) == Plant.BERRY_BUSH and colony.call("carried_count", id) == 0
		and fields.has(tile) and not stock.has(tile), "same berry actually becomes the first planted crop on the converted field")
	finish()
