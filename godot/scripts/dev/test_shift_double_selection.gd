extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-shift-double-selection"
var game: Node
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
	print("UF_SHIFT_DOUBLE_SELECTION denied=", code)
	finish()

func finish() -> void:
	print("UF_SHIFT_DOUBLE_SELECTION passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)

func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_SHIFT_DOUBLE_SELECTION_GATE gate=%d passed=%d" % [total, int(ok)])

func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var args := OS.get_cmdline_user_args()
	var baseline := args == PackedStringArray([CLI, "--comparison-baseline"])
	if (args != PackedStringArray([CLI]) and not baseline) or DirAccess.dir_exists_absolute("user://saves") \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-shift-double-selection-") \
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
	var aid := str(a.get("stable_id"))
	var bid := str(b.get("stable_id"))
	game.call("debug_move_camera", (a.global_position + b.global_position) * 0.5)
	await frames(6)
	var ca := root.get_canvas_transform() * a.global_position
	var cb := root.get_canvas_transform() * b.global_position
	await click(ca)
	check(_is_selection([aid]))
	await _double_at(cb, true)
	var united := _is_selection([aid, bid])
	var old_dropped := _is_selection([aid])
	print("UF_SHIFT_DOUBLE_SELECTION_WITNESS united=%d old_dropped=%d" % [int(united), int(old_dropped)])
	check(old_dropped if baseline else united)
	await click(cb)
	check(_is_selection([bid]))
	await click(ca, MOUSE_BUTTON_LEFT, true)
	check(_is_selection([aid, bid]))
	await click(ca)
	await _double_at(cb, false)
	check(_is_selection([aid, bid]) and str(game.call("selected_colonist_id")) == bid)
	finish()

func _double_at(at: Vector2, shift: bool) -> void:
	await click(at, MOUSE_BUTTON_LEFT, shift)
	await button(at, MOUSE_BUTTON_LEFT, true, shift, true)
	await button(at, MOUSE_BUTTON_LEFT, false, shift)

func _is_selection(ids: Array) -> bool:
	var selected: Array = game.call("selected_colonist_ids")
	if selected.size() != ids.size():
		return false
	for id in ids:
		if not selected.has(id):
			return false
	return true
