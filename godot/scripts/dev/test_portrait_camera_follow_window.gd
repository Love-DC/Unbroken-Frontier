extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-portrait-camera-follow"
const Tiles := preload("res://scripts/world/exploration_state.gd")
var game: Node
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
		event.button_mask = MOUSE_BUTTON_MASK_MIDDLE if which == MOUSE_BUTTON_MIDDLE else (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT)
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false, middle := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_MIDDLE if middle else (MOUSE_BUTTON_MASK_LEFT if dragging else 0)
	root.push_input(event, true)
	await process_frame

func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, shift := false) -> void:
	await motion(at, at)
	await button(at, which, true, shift)
	await button(at, which, false, shift)

func key(code: Key, control := false, shift := false) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.ctrl_pressed = control
		event.shift_pressed = shift
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true



func _refuse(code: String) -> void:
	print("UF_PORTRAIT_CAMERA_FOLLOW denied=", code)
	finish()

func finish() -> void:
	print("UF_PORTRAIT_CAMERA_FOLLOW passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)

func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("PORTRAIT_CAMERA_FOLLOW %s gate=%d" % ["PASS" if ok else "FAIL", total])

func _screen(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * Tiles.tile_center_world(tile)

func _target(pawn_a: Node2D, pawn_b: Node2D, exclude: Vector2i) -> Vector2i:
	var from_a: Vector2i = pawn_a.call("world_tile")
	var from_b: Vector2i = pawn_b.call("world_tile")
	for dy in range(-6, 7):
		for dx in range(-6, 7):
			var at := from_a + Vector2i(dx, dy)
			if at.distance_to(from_a) < 4.0 or at.distance_to(from_b) < 4.0 \
					or (exclude != Vector2i(-999, -999) and at.distance_to(exclude) < 3.5):
				continue
			var px := _screen(at)
			if not Rect2(430, 180, 290, 210).has_point(px):
				continue
			var menu: Dictionary = game.call("context_actions_at_screen", px)
			var spot: Dictionary = menu.get("target", {})
			if str(spot.get("kind")) != "tile" or not bool(spot.get("visible")) \
					or not bool(spot.get("walkable")) or not (menu.get("actions", []) as Array).is_empty():
				continue
			var one: Dictionary = game.call("find_path", from_a, at, 2000)
			var two: Dictionary = game.call("find_path", from_b, at + Vector2i.UP, 2000)
			if bool(one.get("ok")) and bool(two.get("ok")) \
					and int(game.call("tile_state", at + Vector2i.UP)) == Tiles.VISIBLE:
				return at
	return Vector2i(-999, -999)

func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves") \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-portrait-camera-follow-") \
			or app.to_lower() != home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower():
		_refuse("profile")
		return
	if change_scene_to_file(MENU) != OK:
		_refuse("menu")
		return
	await frames(25)
	if not await menu_button("ColoniesButton"):
		_refuse("menu")
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		_refuse("new_colony")
		return
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or bool(game.call("load_failed")):
		_refuse("world")
		return



	var hud := game.get_node("HUD")
	TranslationServer.set_locale("zh_CN")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(90)
	var actors := game.get_node("Colonists")
	if actors.get_child_count() < 2:
		_refuse("actors")
		return
	var a := actors.get_child(0) as Node2D
	var b := actors.get_child(1) as Node2D
	var center := (a.global_position + b.global_position) * 0.5
	game.call("debug_move_camera", center)
	await frames(8)
	var ca := root.get_canvas_transform() * a.global_position
	var cb := root.get_canvas_transform() * b.global_position
	await click(ca)
	await click(cb, MOUSE_BUTTON_LEFT, true)
	var group: Array = game.call("selected_colonist_ids")

	var target := _target(a, b, Vector2i(-999, -999))
	if target == Vector2i(-999, -999):
		_refuse("targets")
		return
	await click(_screen(target), MOUSE_BUTTON_RIGHT)
	await click(cb)
	var bid := str(b.get("stable_id"))
	var portrait: Rect2 = hud.call("colonist_strip_button_rect", bid)
	game.call("debug_move_camera", center + Vector2(480, 350))
	await frames(8)
	var away: Vector2 = game.call("camera_position")
	var orders := _orders(a, b)
	await click(portrait.get_center(), MOUSE_BUTTON_RIGHT)
	var follow := row(hud, "portrait_camera_follow", "跟随此居民")
	check(portrait.has_area() and follow >= 0 and row(hud, "stop_selected_walk", "停止此居民移动") >= 0 \
		and bool(b.get("has_move_target")) and away.is_equal_approx(game.call("camera_position")) \
		and not bool(game.call("camera_follow_enabled")))
	if follow < 0:
		finish()
		return
	await click((hud.call("context_menu_row_rect", follow) as Rect2).get_center())
	var snapped: Vector2 = game.call("camera_position")
	check(snapped.is_equal_approx(b.global_position) and bool(game.call("camera_follow_enabled")) and _orders(a, b) == orders)
	game.call("set_simulation_paused", false)
	await frames(20)
	game.call("set_simulation_paused", true)
	var traveled: Vector2 = game.call("camera_position")
	check(traveled.is_equal_approx(b.global_position) and not traveled.is_equal_approx(snapped))
	await click(portrait.get_center(), MOUSE_BUTTON_RIGHT)
	var stop := row(hud, "portrait_camera_unfollow", "停止跟随此居民")
	if stop < 0:
		finish()
		return
	var before_stop: Vector2 = game.call("camera_position")
	await click((hud.call("context_menu_row_rect", stop) as Rect2).get_center())
	check(not bool(game.call("camera_follow_enabled")) and before_stop.is_equal_approx(game.call("camera_position")))
	await click(portrait.get_center(), MOUSE_BUTTON_RIGHT)
	follow = row(hud, "portrait_camera_follow", "跟随此居民")
	if follow < 0:
		finish()
		return
	await click((hud.call("context_menu_row_rect", follow) as Rect2).get_center())
	var before_drag: Vector2 = game.call("camera_position")
	var was_following := bool(game.call("camera_follow_enabled"))
	# The native camera-drag witness uses the actual viewport center as its map hit.
	var from := root.get_visible_rect().get_center()
	var to := from + Vector2(24, 12)
	await motion(from, from)
	await button(from, MOUSE_BUTTON_MIDDLE, true)
	var armed := bool(game.get("_camera_dragging"))
	var released_follow := not bool(game.call("camera_follow_enabled"))
	await motion(to, from, false, true)
	var after_drag: Vector2 = game.call("camera_position")
	await button(to, MOUSE_BUTTON_MIDDLE, false)
	# A synthetic GUI-up may not be routed for a world-only gesture. As in
	# the camera-release probe, the next real maskless motion must not pan.
	await motion(to + Vector2(18, 6), to)
	var panned := before_drag.distance_to(after_drag) > 1.0
	var settled := after_drag.is_equal_approx(game.call("camera_position")) \
		and not bool(game.get("_camera_dragging")) and not bool(game.call("camera_follow_enabled"))
	print("UF_PORTRAIT_CAMERA_DRAG prior=%d armed=%d follow_off=%d panned=%d settled=%d" % [
		int(was_following), int(armed), int(released_follow), int(panned), int(settled)])
	check(was_following and armed and released_follow and panned and settled)
	finish()

func row(hud: Node, id: String, label: String) -> int:
	var actions: Array = hud.call("context_menu_actions")
	var controls := hud.get("_context_rows") as Control
	if controls == null:
		return -1
	for i in actions.size():
		if i >= controls.get_child_count() or actions[i].get("id") != id:
			continue
		# The controller's raw existing stop label is English; the actual Button
		# translates it when drawn. Require the real visible localized action.
		var button_control := controls.get_child(i) as Button
		if button_control != null and button_control.is_visible_in_tree() and button_control.text == label:
			return i
	return -1

func _orders(a: Node2D, b: Node2D) -> Array:
	return [a.get("has_move_target"), a.get("path_goal_tile"), a.get("move_order_serial"),
		b.get("has_move_target"), b.get("path_goal_tile"), b.get("move_order_serial")]
