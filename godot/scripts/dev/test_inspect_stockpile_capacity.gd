extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Items := preload("res://scripts/world/item_types.gd")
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
	print("UF_STOCKPILE_CAPACITY_INSPECT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_STOCKPILE_CAPACITY_INSPECT passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-stockpile-capacity-inspect.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-stockpile-capacity-inspect-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func screen(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func open_tile(origin: Vector2i) -> void:
	var world := World.tile_center_world(origin)
	game.call("debug_move_camera", world)
	await frames(4)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (screen(world) - aim) / zoom)
	await frames(4)
	await click(screen(world))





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
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var here: Vector2i = actor.call("world_tile")
	var marked: Array[Vector2i] = []
	for dx in range(-4, 5):
		for dy in range(-4, 5):
			var tile := here + Vector2i(dx, dy)
			if abs(dx) + abs(dy) < 3 or abs(dx) + abs(dy) > 5:
				continue
			if str((game.call("world_hit_at_screen", screen(World.tile_center_world(tile))) as Dictionary).get("kind", "")) != "tile":
				continue
			if bool(game.call("_stockpile_ground", tile)) and not bool(game.call("has_ground_items", tile)):
				if int(game.call("mark_stockpile_rect", tile, tile, false)) == 1:
					marked.append(tile)
					break
		if not marked.is_empty():
			break
	if marked.is_empty():
		finish()
		return
	var chosen := marked[0]
	await open_tile(chosen)
	if not check(str(hud.call("inspect_text")).contains("单一品类最多 %d 份（如原木或生肉）" % Items.MAX_STACK_COUNT),
			"left-clicking an empty mark shows capacity for one accepted type and examples"):
		finish()
		return
	game.call("debug_add_ground_items", chosen, Items.ID_FOOD_RAW_MEAT, 1)
	await frames(12)
	if not check(str(hud.call("inspect_text")).contains("仅能再放 %d × 生肉" % (Items.MAX_STACK_COUNT - 1)),
			"without reclicking the visible raw meat pile restricts intake to that type"):
		finish()
		return
	game.call("debug_remove_ground_items", chosen, Items.ID_FOOD_RAW_MEAT, 1)
	game.call("debug_add_ground_items", chosen, Items.ID_WOOD_LOG, Items.MAX_STACK_COUNT)
	await frames(12)
	if not check(str(hud.call("inspect_text")).contains("储存区：已满"),
			"same inspected mark updates to full without reclicking"):
		finish()
		return
	game.call("debug_remove_ground_items", chosen, Items.ID_WOOD_LOG, Items.MAX_STACK_COUNT)
	game.call("debug_add_ground_items", chosen, Items.ID_WOOD_PLANK, 1)
	await frames(12)
	check(str(hud.call("inspect_text")).contains("储存区：此格有不兼容物品"),
			"same inspected mark reports a stack that ground storage cannot accept")
	finish()
