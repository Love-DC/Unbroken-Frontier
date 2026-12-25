extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-wheel-delta-zoom"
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
	print("UF_WHEEL_DELTA_ZOOM denied=", code)
	finish()

func finish() -> void:
	print("UF_WHEEL_DELTA_ZOOM passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)

func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_WHEEL_DELTA_ZOOM_GATE gate=%d passed=%d" % [total, int(ok)])

func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var args := OS.get_cmdline_user_args()
	var baseline := args == PackedStringArray([CLI, "--comparison-baseline"])
	if (args != PackedStringArray([CLI]) and not baseline) or DirAccess.dir_exists_absolute("user://saves") \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-wheel-delta-zoom-") \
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
	var screen := Vector2(620, 300)
	var initial: float = game.call("camera_zoom")
	var origin: Vector2 = game.call("camera_position")
	var anchor: Vector2 = game.call("screen_to_world", screen)
	wheel(screen, MOUSE_BUTTON_WHEEL_UP, 1.0)
	await frames(3)
	var whole: float = game.call("camera_zoom")
	var whole_pos: Vector2 = game.call("camera_position")
	var whole_anchor: Vector2 = game.call("screen_to_world", screen)
	check(initial > 0.6 and initial < 1.6 and _near(whole, initial * 1.15)
		and anchor.distance_to(whole_anchor) < 0.1)
	wheel(screen, MOUSE_BUTTON_WHEEL_DOWN, 1.0)
	await frames(3)
	var ordinary_down: Vector2 = game.call("camera_position")
	check(_near(float(game.call("camera_zoom")), initial) and origin.distance_to(ordinary_down) < 0.1)
	for i in 4:
		wheel(screen, MOUSE_BUTTON_WHEEL_UP, 0.25)
	await frames(3)
	var partial: float = game.call("camera_zoom")
	var partial_pos: Vector2 = game.call("camera_position")
	var partial_anchor: Vector2 = game.call("screen_to_world", screen)
	var pass_equal := _near(partial, whole) and partial_pos.distance_to(whole_pos) < 0.1
	var pass_old := _near(partial, initial * pow(1.15, 4)) and not pass_equal
	check(anchor.distance_to(partial_anchor) < 0.1 and (pass_old if baseline else pass_equal))
	for i in 4:
		wheel(screen, MOUSE_BUTTON_WHEEL_DOWN, 0.25)
	await frames(3)
	var invert_pos: Vector2 = game.call("camera_position")
	var invert_ok := _near(float(game.call("camera_zoom")), initial) and invert_pos.distance_to(origin) < 0.1
	wheel(screen, MOUSE_BUTTON_WHEEL_UP, 0.0)
	await frames(3)
	var fallback: float = game.call("camera_zoom")
	wheel(screen, MOUSE_BUTTON_WHEEL_DOWN, 0.0)
	await frames(3)
	check(invert_ok and _near(fallback, whole) and _near(float(game.call("camera_zoom")), initial))
	var actors: Array = game.get("_colonists")
	if actors.is_empty():
		_refuse("actors")
		return
	var pawn: Node2D = actors[0]
	var at := root.get_canvas_transform() * pawn.global_position
	await click(at, MOUSE_BUTTON_RIGHT)
	var panel: Rect2 = hud.call("context_menu_rect")
	var before_hud: Vector2 = game.call("camera_position")
	var menu_open: bool = hud.call("context_menu_open")
	wheel(panel.get_center(), MOUSE_BUTTON_WHEEL_UP, 0.25)
	await frames(3)
	check(menu_open and panel.has_area() and bool(hud.call("context_menu_open")) \
		and _near(float(game.call("camera_zoom")), initial) \
		and before_hud.distance_to(game.call("camera_position") as Vector2) < 0.01)
	print("UF_WHEEL_DELTA_ZOOM_WITNESS equal=%d anchored=%d" % [int(pass_equal), int(anchor.distance_to(partial_anchor) < 0.1)])
	finish()

func wheel(at: Vector2, index: MouseButton, fraction: float) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = at
		e.global_position = at
		e.button_index = index
		e.factor = fraction
		e.pressed = down
		root.push_input(e, true)

func _near(a: float, b: float) -> bool:
	return absf(a - b) < 0.0001
