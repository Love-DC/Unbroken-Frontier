extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Plants := preload("res://scripts/world/plant_types.gd")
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
	print("UF_LOCAL_RIPE_HARVEST %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_LOCAL_RIPE_HARVEST passed=%d total=%d" % [passed, total])
	quit(0 if total == 6 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-local-ripe-harvest.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-local-ripe-harvest-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func screen(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func open_bush(origin: Vector2i) -> void:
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
		if entry == null or not entry.is_visible_in_tree() or not entry.text.begins_with(title_prefix):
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
	if not check(await menu_button("CreateColony"), "official menu opens a fresh fixture colony"):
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
	await frames(55)
	var actors := game.get_node("Colonists")
	var home: Vector2i = actors.get_child(0).call("world_tile")
	var other: Vector2i = actors.get_child(1).call("world_tile")
	var origin := Vector2i(32767, 32767)
	for dy in range(-3, 4):
		for dx in range(-3, 4):
			var tile := home + Vector2i(dx, dy)
			var okay := true
			for offset: Vector2i in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i(4, 0)]:
				var cell := tile + offset
				if cell == home or cell == other or game.call("tile_state", cell) != World.VISIBLE \
						or not bool(game.call("is_tile_walkable", cell)):
					okay = false
					break
			if okay:
				origin = tile
				break
		if origin.x != 32767:
			break
	if origin.x == 32767:
		finish()
		return
	const BERRY := Plants.BERRY_BUSH
	var near := origin + Vector2i.RIGHT
	var immature := origin + Vector2i.DOWN
	var beyond := origin + Vector2i(4, 0)
	# Controlled plant types and maturity; the later RMB click only designates.
	var ripe := Plants.max_biomass(BERRY)
	if not check(bool(game.call("debug_set_plant", origin, BERRY, ripe))
			and bool(game.call("debug_set_plant", near, BERRY, ripe))
			and bool(game.call("debug_set_plant", immature, BERRY, Plants.seedling_biomass(BERRY)))
			and bool(game.call("debug_set_plant", beyond, BERRY, ripe)),
			"staged two ripe bushes, one unripe neighbor, and one outside the radius"):
		finish()
		return
	for tile: Vector2i in [origin, near, immature, beyond]:
		game.call("debug_refresh_plant_tile", tile)
	await frames(12)
	await open_bush(origin)
	var menu := hud.find_child("Action_mark_nearby_ripe_berries", true, false) as Button
	if not check(menu != null and menu.is_visible_in_tree() and menu.text.begins_with("标记附近 "),
			"real Simplified Chinese right-click exposes the bounded batch action"):
		finish()
		return
	var settings: Object = game.call("work_settings_object")
	var berries := int(game.call("ground_item_count", origin, "food.berry"))
	check(await click_option("mark_nearby_ripe_berries", "标记附近 ")
		and settings.berry_marks.has(origin) and settings.berry_marks.has(near),
		"one real click designates both nearby ripe bushes")
	var in_range := true
	for tile: Vector2i in settings.berry_marks:
		if tile.distance_squared_to(origin) > 9 or game.call("tile_state", tile) != World.VISIBLE:
			in_range = false
	check(in_range and not settings.berry_marks.has(immature) and not settings.berry_marks.has(beyond)
		and int(game.call("ground_item_count", origin, "food.berry")) == berries,
		"unripe and out-of-range bushes are not marked, and no items are granted")
	await open_bush(origin)
	var remaining: Array = hud.call("context_menu_actions")
	check(not remaining.any(func(row): return row.get("id") == "mark_nearby_ripe_berries"),
		"another click does not offer a duplicate batch for already marked bushes")
	finish()
