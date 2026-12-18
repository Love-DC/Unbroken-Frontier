extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Text := preload("res://scripts/ui/player_text.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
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
	print("GROUP_INPUT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_FLOOR_BLUEPRINT_CONTEXT passed=%d total=%d" % [passed, total])
	quit(0 if total == 4 and passed == total else 1)

func visible_button(name: String) -> Button:
	var b := hud.find_child(name, true, false) as Button
	return b if b != null and b.is_visible_in_tree() and not b.disabled else null

func click_named(name: String) -> bool:
	var b := visible_button(name)
	if b == null:
		return false
	await click(b.get_global_rect().get_center())
	return true

func run() -> void:
	if not exact_native_window("uf-floor-context") \
			or DirAccess.dir_exists_absolute("user://saves"):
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
	if not check(await menu_button("CreateColony"), "official menu fresh colony with original identities"):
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
	TranslationServer.set_locale("en")
	await frames(55)
	if bool(hud.call("guide_visible")):
		if not await click_named("GuideStartButton"):
			finish()
			return
	if not bool(game.call("is_simulation_paused")):
		await click_named("PauseButton")
	var colony: Object = game.call("colony_object")
	var actor: Node = game.get_node("Colonists").get_child(0)
	var origin: Vector2i = actor.call("world_tile")
	var source := await choose_copy_site(colony, origin)
	if source.x == 32767:
		finish()
		return
	# Material and source blueprint are controlled fixtures; actual menu click is the case under test.
	var fixture: Dictionary = game.call("place_building", "wood_floor", source)
	if not bool(fixture.get("ok", false)):
		finish()
		return
	var original: Dictionary = colony.call("floor_at_tile", source)
	var original_id := str(original.get("id", ""))
	if not check(original_id != "" and original.get("type") == "wood_floor" and game.call("building_ids").size() == 1,
			"controlled fixture uses a real unfinished floor"):
		finish()
		return
	var before := await copy_point(source)
	var normal: Dictionary = game.call("world_hit_at_screen", before)
	await click(before, MOUSE_BUTTON_RIGHT)
	var actions: Array = hud.call("context_menu_actions")
	var floor_cancel := -1
	for k in actions.size():
		if actions[k].get("id") == "demolish" and actions[k].get("label") == tr("Cancel floor blueprint"):
			floor_cancel = k
			break
	var context: Dictionary = game.call("context_target")
	var bill: Dictionary = colony.call("build_materials", original_id)
	var detail := false
	for material in bill:
		var expected := tr("Floor blueprint: %s %d/%d delivered") % [
			Text.item_name(str(material)), 0, int(bill[material])]
		detail = detail or (hud.call("context_menu_notes") as Array).has(expected)
	if not check(normal.get("kind") == "tile" and floor_cancel >= 0 and detail
			and context.get("floor_blueprint_id") == original_id,
			"ordinary hit stays bare ground; actual right click shows unfinished floor bill and exact action"):
		finish()
		return
	await click((hud.call("context_menu_row_rect", floor_cancel) as Rect2).get_center())
	check((colony.call("floor_at_tile", source) as Dictionary).is_empty()
		and not (game.call("building_ids") as Array).has(original_id),
		"real context action cancels only that unfinished floor")
	finish()

func key_escape() -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ESCAPE
		event.physical_keycode = KEY_ESCAPE
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func copy_point(tile: Vector2i) -> Vector2:
	var world := World.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await frames(5)
	return root.get_canvas_transform() * world

func choose_copy_site(colony: Object, origin: Vector2i) -> Vector2i:
	for radius in range(2, 9):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := origin + Vector2i(x, y)
				if game.call("tile_state", tile) == World.VISIBLE and bool(colony.call("can_place", "wood_floor", tile).get("ok", false)):
					var at := await copy_point(tile)
					if not bool(game.call("_world_pointer_blocks_selection", at)):
						return tile
	return Vector2i(32767, 32767)

static func exact_native_window(prefix: String) -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home(prefix + ".") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with(prefix + "-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()
