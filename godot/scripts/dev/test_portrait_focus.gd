extends SceneTree

## Native-window portrait focus probe, launched from the official new-colony menu.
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

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false, double := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	event.double_click = double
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
	print("PORTRAIT_FOCUS %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_PORTRAIT_FOCUS passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 11 else 1)

func portrait(id: String) -> Vector2:
	return (hud.call("colonist_strip_button_rect", id) as Rect2).get_center()

func second_click(at: Vector2) -> void:
	await motion(at, at)
	await button(at, MOUSE_BUTTON_LEFT, true, false, true)
	await button(at, MOUSE_BUTTON_LEFT, false)
	await frames(2)

func run() -> void:
	if DisplayServer.get_name() != "X11" or Guard.exact_home("uf-portrait-focus.") == "" \
			or DirAccess.dir_exists_absolute("user://saves"):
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
	if not check(await menu_button("CreateColony"), "official new colony through existing menu"):
		finish()
		return
	for i in 360:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	if not check(current_scene != null and current_scene.has_method("session_slot") \
			and not current_scene.call("load_failed") and root.get_visible_rect().size == Vector2(900, 600),
			"formal world enters fresh rendered 900x600"):
		finish()
		return
	game = current_scene
	hud = game.get_node("HUD")
	await frames(25)
	if hud.call("guide_visible"):
		await key(KEY_ENTER)
		await frames(8)
	var ids: Array = game.call("colonist_ids")
	if ids.size() < 2:
		finish()
		return
	var a := str(ids[0])
	var b := str(ids[1])
	var first: Node2D = game.get_node("Colonists").get_child(0)
	var second: Node2D = game.get_node("Colonists").get_child(1)
	game.call("set_simulation_paused", true)
	game.call("pan_camera", Vector2(330, 200))
	await frames(6)
	var displaced: Vector2 = game.call("camera_position")
	var one_spot := portrait(b)
	var card := (hud.get("_colonist_strip_buttons") as Dictionary).get(b) as Button
	var tooltips := card != null
	var old_locale := TranslationServer.get_locale()
	if card != null:
		for language in ["en", "zh_CN"]:
			TranslationServer.set_locale(language)
			hud.call("refresh_now")
			await frames(2)
			var label := "Double-click: focus colonist" if language == "en" else "双击：定位殖民者"
			tooltips = tooltips and card.tooltip_text.ends_with(label) and root.get_visible_rect().encloses(card.get_global_rect())
	TranslationServer.set_locale(old_locale)
	hud.call("refresh_now")
	check(tooltips, "English and simplified Chinese live portrait hints preserve the narrow viewport card")
	var actions: Array[String] = []
	game.connect("player_action", func(action: String) -> void: actions.append(action))
	await click(one_spot)
	check(game.call("selected_colonist_id") == b and (game.call("camera_position") as Vector2).is_equal_approx(displaced),
		"ordinary portrait click selects without moving the displaced camera")
	var before_focus := actions.count("select")
	await second_click(one_spot)
	check((game.call("camera_position") as Vector2).is_equal_approx(second.global_position),
		"double click focuses the same live colonist")
	check(game.call("selected_colonist_id") == b and actions.count("select") == before_focus,
		"double click did not emit a second selection action")
	var focus_position: Vector2 = game.call("camera_position")
	game.call("debug_move_colonist_keep_work", 1, second.global_position + Vector2(32, 0))
	await frames(3)
	check((game.call("camera_position") as Vector2).is_equal_approx(focus_position) and second.global_position != focus_position,
		"subsequent actor movement does not make the camera follow")
	game.call("pan_camera", Vector2(220, 160))
	await frames(4)
	await key(KEY_F)
	check((game.call("camera_position") as Vector2).is_equal_approx(second.global_position), "F still focuses the same live actor once")
	game.call("pan_camera", Vector2(250, 130))
	await frames(4)
	var before_switch: Vector2 = game.call("camera_position")
	await click(portrait(a))
	await second_click(one_spot)
	check((game.call("camera_position") as Vector2).is_equal_approx(before_switch),
		"second-click event for the old card does not jump when a different actor became selected")
	await click(one_spot)
	game.call("apply_colonist_damage", b, 10000.0)
	await frames(3)
	var before_dead: Vector2 = game.call("camera_position")
	await second_click(one_spot)
	check((game.call("camera_position") as Vector2).is_equal_approx(before_dead)
		and not (game.call("selected_colonist_ids") as Array).has(b),
		"second-click event on a dead card never jumps to another actor")
	check((game.call("selected_colonist_ids") as Array).size() <= 1 and first.is_inside_tree() \
		and not bool(game.get("_world_selection_pending")),
		"portrait mouse input did not start a world drag selection")
	finish()
