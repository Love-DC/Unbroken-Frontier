extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-hud-box-threshold"
var game: Node
var total := 0
var passed := 0
var captured_motions := 0
var captured_clicks := 0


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
	print("UF_HUD_BOX_THRESHOLD denied=", code)
	finish()

func finish() -> void:
	print("UF_HUD_BOX_THRESHOLD passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)

func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_HUD_BOX_THRESHOLD_GATE gate=%d passed=%d" % [total, int(ok)])

func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves") \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-hud-box-threshold-") \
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
	game.call("debug_move_camera", a.global_position)
	await frames(8)
	var ca := root.get_canvas_transform() * a.global_position
	var aid := str(a.get("stable_id"))
	var box := game.get("_world_selection_box") as Control
	var layer := CanvasLayer.new()
	layer.layer = 100
	game.add_child(layer)
	var panel := Panel.new()
	layer.add_child(panel)
	panel.position = ca + Vector2(12, -24)
	panel.size = Vector2(80, 48)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			captured_motions += 1
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			captured_clicks += 1
	)
	var over := panel.get_global_rect().get_center()
	await click(ca)
	var group: Array = game.call("selected_colonist_ids")
	check(group.size() == 1 and group.has(aid))
	await motion(ca, ca)
	await button(ca, MOUSE_BUTTON_LEFT, true, true)
	var pending := bool(game.get("_world_selection_pending"))
	await motion(over, ca, true)
	check(pending and captured_motions == 1 and not box.visible)
	await motion(ca, over, true)
	await button(ca, MOUSE_BUTTON_LEFT, false, true)
	await frames(3)
	var after: Array = game.call("selected_colonist_ids")
	var suppressed := after == group
	var toggled := not after.has(aid)
	print("UF_HUD_BOX_THRESHOLD_WITNESS suppressed=%d toggled=%d" % [int(suppressed), int(toggled)])
	check(suppressed and not toggled and not box.visible and not bool(game.get("_world_selection_pending")))
	await click(ca, MOUSE_BUTTON_LEFT, true)
	var clicked: Array = game.call("selected_colonist_ids")
	check(clicked.has(aid) != after.has(aid))
	await click(over)
	check(captured_clicks == 1 and game.call("selected_colonist_ids") == clicked)
	finish()
