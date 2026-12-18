extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-camera-release"
var game: Node
var total := 0
var passed := 0
var hud_middle_release := 0
var hud_middle_capture := 0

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
	print("UF_CAMERA_RELEASE denied=", code)
	finish()


func finish() -> void:
	print("UF_CAMERA_RELEASE gui_releases=%d passed=%d total=%d" % [hud_middle_release, passed, total])
	quit(0 if passed == 6 and total == 6 else 1)


func _gate(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_CAMERA_RELEASE_GATE gate=%d passed=%d" % [total, int(ok)])


func _camera() -> Vector2:
	return game.call("camera_position")


func _dragging() -> bool:
	return bool(game.get("_camera_dragging"))


func _consume_middle(event: InputEvent, control: Control) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_MIDDLE:
		if event.pressed:
			hud_middle_capture += 1
		else:
			hud_middle_release += 1
		control.accept_event()


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves") \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-camera-release-") \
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
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	await frames(75)
	var actors := game.get_node("Colonists")
	if actors.get_child_count() < 2:
		_refuse("actors")
		return
	var a := actors.get_child(0) as Node2D
	var b := actors.get_child(1) as Node2D
	game.call("select_colonist", 0)
	game.call("debug_move_camera", (a.global_position + b.global_position) * 0.5)
	await frames(6)
	var catcher := ColorRect.new()
	catcher.position = Vector2(690, 140)
	catcher.size = Vector2(90, 70)
	catcher.color = Color(0.20, 0.35, 0.45)
	catcher.mouse_filter = Control.MOUSE_FILTER_STOP
	catcher.z_index = 80
	catcher.gui_input.connect(_consume_middle.bind(catcher))
	var fixture_hud := CanvasLayer.new()
	fixture_hud.layer = 200
	game.add_child(fixture_hud)
	fixture_hud.add_child(catcher)
	await frames(4)

	var start := root.get_visible_rect().get_center()
	var move := start + Vector2(24, 12)
	var before := _camera()
	await button(start, MOUSE_BUTTON_MIDDLE, true)
	await motion(move, start, false, true)
	var moved := _camera()
	_gate(_dragging() and moved.distance_to(before) > 8.0)
	# Deliberately release inside a *real* GUI hit target that accepts the
	# release, so the later unhandled world callback does not receive it.
	var release := catcher.get_global_rect().get_center()
	await motion(release, move, false, true)
	moved = _camera()
	# Godot dispatches a GUI mouse-up to an owner of the mouse-down. Transfer
	# capture within the fixture while the already-armed world latch persists;
	# the GUI must consume both events and not itself end the world gesture.
	await button(release, MOUSE_BUTTON_MIDDLE, true)
	var captured := hud_middle_capture == 1 and _dragging()
	await button(release, MOUSE_BUTTON_MIDDLE, false)
	_gate(captured and hud_middle_release == 1 and not _dragging() and moved.is_equal_approx(_camera()))
	await motion(start + Vector2(35, 1), start)
	_gate(moved.is_equal_approx(_camera()) and not _dragging())

	var actor_at := root.get_canvas_transform() * b.global_position
	if not Rect2(295, 90, 380, 365).has_point(actor_at):
		_refuse("actor_point")
		return
	await click(actor_at)
	_gate(str(game.call("selected_colonist_id")) == str(b.get("stable_id")) and moved.is_equal_approx(_camera()))
	before = _camera()
	await button(start, MOUSE_BUTTON_MIDDLE, true)
	await motion(move, start, false, true)
	_gate(_dragging() and _camera().distance_to(before) > 8.0)
	# Test the missing-release fallback with a maskless motion, then the
	# focus-out notification itself on a newly armed world drag.
	before = _camera()
	await motion(start, move)
	var fallback := not _dragging() and _camera().is_equal_approx(before)
	await button(start, MOUSE_BUTTON_MIDDLE, true)
	game.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	await motion(move, start, false, true)
	var focus := not _dragging() and _camera().is_equal_approx(before)
	await button(move, MOUSE_BUTTON_MIDDLE, false)
	_gate(fallback and focus)
	finish()
