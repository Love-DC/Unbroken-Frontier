extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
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
	print("UF_LOCATE_BLUEPRINT_LOGS passed=%d total=%d" % [passed, total])
	quit(0 if total == 3 and passed == total else 1)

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
	if not exact_native_window("uf-locate-logs") \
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
	await click_named("BuildButton")
	await frames(12)
	var wall := visible_button("Building_wood_wall")
	if wall == null:
		finish()
		return
	await click(wall.get_global_rect().get_center())
	var colony: Object = game.call("colony_object")
	var actor: Node = game.get_node("Colonists").get_child(0)
	var origin: Vector2i = actor.call("world_tile")
	var source := await choose_copy_site(colony, origin)
	if source.x == 32767:
		finish()
		return
	await click(await copy_point(source))
	var original: Dictionary = game.call("building_at", source)
	var original_id := str(original.get("id", ""))
	if not check(original_id != "" and original.get("type") == "wood_wall" and game.call("building_ids").size() == 1,
			"actual Architect pointer places one original wall"):
		finish()
		return
	await key_escape()
	if (game.call("architect_status") as Dictionary).get("active", false):
		await key_escape()
	var pile := Vector2i(32767, 32767)
	for offset: Vector2i in [Vector2i(-3, 0), Vector2i(3, 0), Vector2i(0, -3), Vector2i(0, 3)]:
		var tile := source + offset
		if game.call("tile_state", tile) == World.VISIBLE and bool(game.call("is_tile_walkable", tile)) \
				and (game.call("building_at", tile) as Dictionary).is_empty():
			pile = tile
			break
	if pile.x == 32767:
		finish()
		return
	# Controlled ground fixture; test does not claim natural source discovery.
	var added: Dictionary = game.call("_add_ground_items", pile, "wood.log", 1)
	if not bool(added.get("ok", false)):
		finish()
		return
	await click(await copy_point(source), MOUSE_BUTTON_RIGHT)
	var actions: Array = hud.call("context_menu_actions")
	var row := -1
	for k in actions.size():
		if actions[k].get("id") == "locate_blueprint_logs" and actions[k].get("label") == tr("Locate nearby logs"):
			row = k
			break
	var context: Dictionary = game.call("context_target")
	var offer: Dictionary = context.get("offered_blueprint_logs", {})
	if row < 0 or offer.get("id") != original_id or offer.get("tile") != pile:
		finish()
		return
	var claims: Dictionary = game.call("work_claims")
	var missing: Dictionary = colony.call("missing_materials", original_id)
	var actor_tile: Vector2i = actor.call("world_tile")
	var selection: Array = game.call("selected_colonist_ids")
	var before: Vector2 = game.call("camera_position")
	await click((hud.call("context_menu_row_rect", row) as Rect2).get_center())
	await frames(5)
	var after: Vector2 = game.call("camera_position")
	check(before.distance_to(after) > 1.0 and after.distance_to(World.tile_center_world(pile)) < 1.0 \
			and game.call("work_claims") == claims and game.call("selected_colonist_ids") == selection \
			and actor.call("world_tile") == actor_tile and colony.call("missing_materials", original_id) == missing \
			and game.call("ground_item_count", pile, "wood.log") == 1,
			"real menu locates visible logs without changing actor, reservations, cargo source, or blueprint")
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
				if game.call("tile_state", tile) == World.VISIBLE and bool(colony.call("can_place", "wood_wall", tile).get("ok", false)):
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
