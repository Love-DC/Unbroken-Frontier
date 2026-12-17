extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var actor: Array[Node2D] = []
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
	print("GROUP_INPUT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_GROUP_INPUT passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 12 else 1)

func id_list() -> Array:
	if game.has_method("selected_colonist_ids"):
		return game.call("selected_colonist_ids")
	var id := str(game.call("selected_colonist_id"))
	return [] if id.is_empty() else [id]

func screen(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)

func actor_screen(index: int) -> Vector2:
	return root.get_canvas_transform() * actor[index].global_position

func drag(from: Vector2, to: Vector2, cancel := false, shot_name := "") -> void:
	await motion(from, from)
	await button(from, MOUSE_BUTTON_LEFT, true)
	var last := from
	for i in range(1, 7):
		var p := from.lerp(to, float(i) / 6.0)
		await motion(p, last, true)
		last = p
	if not shot_name.is_empty():
		await shot(shot_name)
	if cancel:
		await key(KEY_ESCAPE)
	await button(to, MOUSE_BUTTON_LEFT, false)

func shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var photo := root.get_texture().get_image()
	if photo != null and not photo.is_empty():
		photo.save_png("user://group-input-%s.png" % name)

func goals() -> Array:
	return [actor[0].get("path_goal_tile"), actor[1].get("path_goal_tile")]

func open_target(origin: Vector2i) -> Vector2i:
	for offset in [Vector2i(2, 3), Vector2i(1, 3), Vector2i(0, 3), Vector2i(-1, 3), Vector2i(2, -3), Vector2i(1, -3)]:
		var target: Vector2i = origin + offset
		var hit: Dictionary = game.call("world_hit_at_screen", screen(target))
		if hit.get("visible", false) and hit.get("walkable", false) \
				and hit.get("kind", "") == "tile" and (game.call("context_actions_for_target", hit).get("actions", []) as Array).is_empty():
			return target
	return Vector2i(30000, 30000)

## Keep the proved X11 path. The Windows runner must name the same fresh,
## disposable APPDATA explicitly; neither the default profile nor headless
## is allowed to launch a real save-writing scene.
func isolated_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-group-input.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_GROUP_INPUT_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-group-input-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func run() -> void:
	if not isolated_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(24)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not check(await menu_button("CreateColony"), "official colonies picker accepts real new-colony click"):
		finish()
		return
	for i in 360:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	if not check(current_scene != null and current_scene.has_method("session_slot") \
			and not current_scene.call("load_failed") and str(current_scene.call("session_slot")).begins_with("colony_"), "real world enters isolated new colony"):
		finish()
		return
	game = current_scene
	hud = game.get_node("HUD")
	await frames(25)
	if hud.call("guide_visible"):
		await key(KEY_ENTER)
		await frames(8)
	actor.append(game.get_node("Colonists").get_child(0) as Node2D)
	actor.append(game.get_node("Colonists").get_child(1) as Node2D)
	game.call("set_simulation_paused", true)
	var origin: Vector2i = actor[0].call("world_tile")
	game.call("debug_move_camera", World.tile_center_world(origin))
	game.call("debug_set_camera_zoom", 2.4)
	await frames(8)
	var p0 := actor_screen(0)
	var p1 := actor_screen(1)
	var top := p0.min(p1) - Vector2(22, 22)
	var bottom := p0.max(p1) + Vector2(22, 22)
	await click(p0)
	check(id_list() == [str(actor[0].get("stable_id"))], "world left click selects one actor")
	await drag(top, bottom, false, "drag")
	check(id_list().size() == 2, "world drag box selects both actors")
	await click(p1, MOUSE_BUTTON_LEFT, true)
	check(id_list() == [str(actor[0].get("stable_id"))], "Shift click removes one from box")
	await click(p1, MOUSE_BUTTON_LEFT, true)
	check(id_list().size() == 2, "Shift click adds one back")
	# A canceled in-progress drag must not reinterpret its release as a click.
	var before := id_list()
	var was_tree_paused := paused
	await drag(top, p0, true)
	check(id_list() == before and paused == was_tree_paused, "Escape during marquee neither selects nor opens game pause")
	if paused != was_tree_paused:
		await key(KEY_ESCAPE)
	if hud.call("world_map_open"):
		await key(KEY_ESCAPE)
	var map_button := hud.find_child("MapButton", true, false) as Button
	if map_button != null:
		await click(map_button.get_global_rect().get_center())
	var opened := bool(hud.call("world_map_open"))
	before = id_list()
	var prior_goals := goals()
	await drag(top, bottom)
	await click(bottom, MOUSE_BUTTON_RIGHT)
	check(opened and hud.call("world_map_open") and id_list() == before and goals() == prior_goals, "map owns pointer and leaves world selection/orders untouched")
	if hud.call("world_map_open"):
		await key(KEY_ESCAPE)
	await click(p0)
	await drag(top, bottom)
	var target := open_target(origin)
	var found: bool = target.x != 30000
	if found:
		await click(screen(target), MOUSE_BUTTON_RIGHT)
	var reached := goals()
	check(found and bool(actor[0].get("path_active")) and bool(actor[1].get("path_active")) and reached[0] != reached[1], "single right click orders both to distinct walkable destinations")
	if found:
		await shot("order")
	var selected := id_list()
	var where := goals()
	await key(KEY_B)
	await key(KEY_1)
	var architect: Object = game.get("architect")
	var was_placing := bool(architect.call("placing"))
	if found:
		await click(screen(target), MOUSE_BUTTON_RIGHT)
	check(was_placing and not architect.call("placing") and id_list() == selected and goals() == where, "architect placement owns right click without changing selection or orders")
	if architect.call("menu_open"):
		await key(KEY_ESCAPE)
	game.call("debug_set_camera_zoom", 1.0)
	await frames(5)
	var was_fog_protected := false
	for x in [8, -8, 10, -10, 12, -12, 13, -13]:
		var at: Vector2i = origin + Vector2i(int(x), 0)
		var pixel := screen(at)
		if not Rect2(Vector2(205, 130), root.get_visible_rect().size - Vector2(410, 260)).has_point(pixel):
			continue
		var hit: Dictionary = game.call("world_hit_at_screen", pixel)
		if bool(hit.get("visible", true)):
			continue
		var old := goals()
		await click(pixel, MOUSE_BUTTON_RIGHT)
		was_fog_protected = goals() == old
		break
	check(was_fog_protected, "hidden ground right click does not send a group through fog")
	if hud.has_method("close_context_menu"):
		hud.call("close_context_menu")
	var move_started: bool = found and reached[0] != reached[1] and actor[0].get("path_active") and actor[1].get("path_active")
	game.call("set_simulation_paused", false)
	game.call("set_player_simulation_speed", 3.0)
	var arrived := [false, false]
	var resumed := false
	if move_started:
		for i in 650:
			for j in 2:
				arrived[j] = arrived[j] or actor[j].call("world_tile") == reached[j]
				if arrived[j] and str(actor[j].get("work_source")) == "auto":
					resumed = true
			if arrived[0] and arrived[1] and resumed:
				break
			await process_frame
	check(arrived[0] and arrived[1] and resumed, "both walk to their distinct goals and normal work resumes")
	finish()
