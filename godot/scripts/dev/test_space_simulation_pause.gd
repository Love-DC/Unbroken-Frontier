extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-space-time-pause"
var game: Node
var total := 0
var passed := 0
var gui_accepts := 0

func _initialize() -> void:
	create_timer(65.0, true).timeout.connect(func():
		print("UF_SPACE_PAUSE stalled_after=", total)
		finish())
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



func _refuse(code: String) -> void:
	print("UF_SPACE_PAUSE denied=", code)
	finish()

func finish() -> void:
	print("UF_SPACE_PAUSE passed=%d total=%d" % [passed, total])
	quit(0 if passed == 9 and total == 9 else 1)

func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_SPACE_PAUSE_GATE gate=%d passed=%d" % [total, int(ok)])

func _paused() -> bool:
	return bool(game.call("is_simulation_paused"))

func _time() -> float:
	return float(game.call("simulation_time"))

func _speed() -> float:
	return float(game.call("player_simulation_speed"))

func _space(pressed: bool, repeat := false, ctrl := false) -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_SPACE
	event.physical_keycode = KEY_SPACE
	event.unicode = 32
	event.pressed = pressed
	event.echo = repeat
	event.ctrl_pressed = ctrl
	root.push_input(event, true)
	await process_frame

func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves") \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-space-time-pause-") \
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
	await frames(65)
	var speed_rect: Rect2 = hud.call("time_control_button_rect", "2x")
	var pause_rect: Rect2 = hud.call("time_control_button_rect", "pause")
	if not speed_rect.has_area() or not pause_rect.has_area():
		_refuse("controls")
		return
	await click(speed_rect.get_center())
	await frames(4)
	var settings: Object = game.get("work_settings")
	var snapshot := JSON.stringify(settings.call("serialize"), "", true)
	var before := _time()
	await _space(true)
	var frozen := _time()
	await frames(7)
	check(_paused() and _speed() == 2.0 and frozen >= before and is_equal_approx(_time(), frozen))
	await _space(true, true)
	await _space(false)
	await _space(true, false, true)
	await _space(false, false, true)
	await frames(3)
	check(_paused() and is_equal_approx(_time(), frozen) and snapshot == JSON.stringify(settings.call("serialize"), "", true))
	await _space(true)
	await _space(false)
	await frames(6)
	check(not _paused() and _time() > frozen and _speed() == 2.0)
	await click(pause_rect.get_center())
	check(_paused() and _speed() == 2.0)
	var fixture := CanvasLayer.new()
	fixture.layer = 200
	game.add_child(fixture)
	var field := LineEdit.new()
	field.position = Vector2(510, 100)
	field.size = Vector2(150, 36)
	field.text = "a"
	fixture.add_child(field)
	field.grab_focus()
	field.caret_column = 1
	await frames(3)
	await _space(true)
	await _space(false)
	check(field.text == "a " and _paused())
	field.release_focus()
	var button_control := Button.new()
	button_control.position = Vector2(510, 150)
	button_control.size = Vector2(100, 38)
	button_control.text = "Fixture"
	fixture.add_child(button_control)
	button_control.pressed.connect(func(): gui_accepts += 1)
	button_control.grab_focus()
	await frames(3)
	await _space(true)
	await _space(false)
	check(gui_accepts == 1 and _paused())
	button_control.release_focus()
	fixture.queue_free()
	await frames(3)
	await key(KEY_M)
	var map_open: bool = hud.call("world_map_open")
	await _space(true)
	await _space(false)
	var map_kept: bool = hud.call("world_map_open")
	await key(KEY_ESCAPE)
	await key(KEY_B)
	var arch_open: bool = (game.call("architect_status") as Dictionary).get("state") == "menu"
	await _space(true)
	await _space(false)
	var arch_kept: bool = (game.call("architect_status") as Dictionary).get("state") == "menu"
	await key(KEY_ESCAPE)
	check(map_open and map_kept and arch_open and arch_kept and _paused())
	# Create a real save through the player's shortcut before inducing only
	# the input-visible restore refusal. Never clear it manually in the test.
	var slot: String = game.call("session_slot")
	await key(KEY_F5)
	await frames(8)
	var session: Object = game.get("_session")
	var saved := session != null and bool(session.call("has_save_file"))
	game.set("_actor_location_restore_failed", true)
	var before_error := _time()
	await _space(true)
	await _space(false)
	check(saved and _paused() and _speed() == 2.0 and is_equal_approx(_time(), before_error)
		and bool(game.get("_actor_location_restore_failed")))
	# F9 is the real recovery path. It resets pause and speed by contract.
	await key(KEY_F9)
	var allowed := false
	for _i in 420:
		var actual_button := hud.find_child("PauseButton", true, false) as Button
		allowed = not bool(game.get("_actor_location_restore_failed")) \
			and not bool(game.call("actor_location_restore_pending")) and actual_button != null \
			and actual_button.is_visible_in_tree() and not actual_button.disabled
		if allowed:
			break
		await process_frame
	var clean_restore := allowed and str(game.call("session_slot")) == slot \
		and not _paused() and _speed() == 1.0
	var restored_pause_rect: Rect2 = hud.call("time_control_button_rect", "pause")
	if clean_restore and restored_pause_rect.has_area():
		await click(restored_pause_rect.get_center())
		var mouse_paused := _paused()
		await click(restored_pause_rect.get_center())
		check(mouse_paused and not _paused() and _speed() == 1.0)
	else:
		check(false)
	finish()
