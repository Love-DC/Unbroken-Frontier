extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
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
	print("UF_TIME_HELP passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 12 else 1)

func run() -> void:
	if DisplayServer.get_name() != "X11" or Guard.exact_home("uf-time-help.") == "" or DirAccess.dir_exists_absolute("user://saves"):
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
	if not check(await menu_button("CreateColony"), "formal menu enters a fresh colony"):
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
	await frames(15)
	TranslationServer.set_locale("en")
	var guide := hud.find_child("FirstEntryGuide", true, false) as Control
	var panel := hud.find_child("HelpPanel", true, false) as Control
	var body := panel.get_node("Body") as Label
	check(guide != null and guide.visible and (guide.get_node("Body") as Label).text.contains("F1"), "first open guide teaches F1")
	await key(KEY_F1)
	await frames(5)
	check(panel.visible and not guide.visible, "F1 opens from modal guide")
	check(body.text.contains("wheel zooms") and body.text.contains("middle drag") and body.text.contains("Esc"), "camera and pause menu instructions retained")
	check(body.text.contains("Bottom right: Pause / Resume; 1x, 2x, 3x speed"), "English time controls visibly explained")
	var viewport_rect := root.get_visible_rect()
	print("HELP_LAYOUT ", viewport_rect, " panel=", panel.get_global_rect(), " body=", body.get_global_rect(), " min=", body.get_minimum_size(), " window=", DisplayServer.window_get_size())
	check(viewport_rect.encloses(panel.get_global_rect()) and body.get_line_count() == body.get_visible_line_count(), "English panel and every line fit 900×600")
	check(body.text.contains("save control group") and body.text.contains("recall"), "English #344 group help is present")
	TranslationServer.set_locale("zh_CN")
	await frames(5)
	check(body.text.contains("右下角：暂停／继续；1x、2x、3x 倍速"), "Chinese time controls visibly explained")
	print("HELP_LAYOUT_ZH ", viewport_rect, " panel=", panel.get_global_rect(), " lines=", body.get_visible_line_count(), "/", body.get_line_count())
	check(viewport_rect.encloses(panel.get_global_rect()) and body.get_line_count() == body.get_visible_line_count(), "Chinese panel and every line fit 900×600")
	check(body.text.contains("记组") and body.text.contains("召回编组"), "Chinese #344 group help is present")
	await key(KEY_ENTER)
	check(guide.visible and not panel.visible, "Enter returns to the original guide")
	await key(KEY_ENTER)
	await frames(5)
	var pause: Rect2 = hud.call("time_control_button_rect", "pause")
	var speed: Rect2 = hud.call("time_control_button_rect", "3x")
	var before := bool(game.call("is_simulation_paused"))
	if pause.has_area() and speed.has_area():
		await click(pause.get_center())
		await click(speed.get_center())
	check(pause.has_area() and speed.has_area() and bool(game.call("is_simulation_paused")) != before and is_equal_approx(float(game.call("player_simulation_speed")), 3.0), "following help reaches genuine time buttons")
	finish()
