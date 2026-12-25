extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Labels := preload("res://scripts/ui/player_text.gd")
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

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame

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
	print("UF_PANTRY_MEAL_RETRIEVE %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_PANTRY_MEAL_RETRIEVE passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-pantry-meal-retrieve.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-pantry-meal-retrieve-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func screen(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func open_pantry(origin: Vector2i) -> void:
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
	if not check(await menu_button("CreateColony"), "official menu opens a new colony"):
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
	const BERRY := "food.berry"
	const MEAL := "food.meal"
	var colony: Object = game.call("colony_object")
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var id := str(actor.get("stable_id"))
	var here: Vector2i = actor.call("world_tile")
	var origin := Vector2i(32767, 32767)
	var storage := ""
	for dx in range(-4, 5):
		for dy in range(-4, 5):
			var tile := here + Vector2i(dx, dy)
			if abs(dx) + abs(dy) < 3 or game.call("tile_state", tile) != World.VISIBLE:
				continue
			if not bool((colony.call("can_place", "wood_food_bin", tile) as Dictionary).get("ok", false)):
				continue
			if not bool((game.call("_plan_direct", here, tile + Vector2i(0, 1), 2000) as Dictionary).get("ok", false)):
				continue
			var placed: Dictionary = game.call("place_building", "wood_food_bin", tile)
			if bool(placed.get("ok")):
				storage = str(placed.id)
				origin = tile
				break
		if not storage.is_empty():
			break
	# Completed pantry and both kinds of stock are a controlled fixture.
	if not check(not storage.is_empty()
			and int((colony.call("add_storage", storage, BERRY, 2) as Dictionary).get("accepted", 0)) == 2
			and int((colony.call("add_storage", storage, MEAL, 2) as Dictionary).get("accepted", 0)) == 2,
			"reachable mixed pantry fixture has berries and cooked meals"):
		finish()
		return
	await frames(12)
	var strip := hud.find_child("ColonistStripPanel", true, false)
	var rows: Node = strip.find_child("Rows", true, false) if strip != null else null
	if rows != null:
		for card in rows.get_children():
			if card is Button and card.get_meta("colonist_id", "") == id and card.is_visible_in_tree():
				await click(card.get_global_rect().get_center())
				break
	await open_pantry(origin)
	# This public HUD projection intentionally exposes action IDs and labels,
	# not the internal controller item snapshot. Check the actual UI buttons.
	var berry := hud.find_child("Action_retrieve", true, false) as Button
	var meal := hud.find_child("Action_retrieve_pantry_meal", true, false) as Button
	var berry_choice: bool = berry != null and berry.is_visible_in_tree() and berry.text.contains(Labels.item_name(BERRY))
	var meal_choice: bool = meal != null and meal.is_visible_in_tree() and meal.text.contains(Labels.item_name(MEAL))
	check(game.call("selected_colonist_ids") == [id] and (colony.call("cargo_of", id) as Dictionary).is_empty()
		and berry_choice and meal_choice, "real right-click offers two exact named items for the selected empty carrier")
	if not check(await click_option("retrieve_pantry_meal", Labels.item_name(MEAL))
			and actor.get("work_kind") == "retrieve" and actor.get("work_tech") == MEAL
			and actor.get("work_building_id") == storage and bool(actor.get("has_move_target"))
			and colony.call("storage_total", storage, MEAL) == 2,
			"mouse orders the same resident to walk for one cooked meal without teleporting contents"):
		finish()
		return
	var pause_rect: Rect2 = hud.call("time_control_button_rect", "pause")
	await click(pause_rect.get_center())
	for i in 500:
		if int(colony.call("storage_total", storage, MEAL)) == 1:
			break
		await process_frame
	var cargo: Dictionary = colony.call("cargo_of", id)
	check(colony.call("storage_total", storage, MEAL) == 1 and colony.call("storage_total", storage, BERRY) == 2
		and cargo.get("item_type_id") == MEAL and int(cargo.get("count", 0)) == 1,
		"actual arrival withdraws exactly one meal into that resident's cargo without touching berries")
	finish()
