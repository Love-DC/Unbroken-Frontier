extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-stop-selected-walks"
const Tiles := preload("res://scripts/world/exploration_state.gd")
const PlayerText := preload("res://scripts/ui/player_text.gd")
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
	print("UF_STOP_SELECTED_WALKS denied=", code)
	finish()

func finish() -> void:
	print("UF_STOP_SELECTED_WALKS passed=%d total=%d" % [passed, total])
	quit(0 if passed == 6 and total == 6 else 1)

func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_STOP_SELECTED_WALKS_GATE gate=%d passed=%d" % [total, int(ok)])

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

func _start_box() -> bool:
	var a := Vector2(540, 248)
	var b := Vector2(620, 318)
	await motion(a, a)
	await button(a, MOUSE_BUTTON_LEFT, true)
	await motion(b, a, true)
	await frames(3)
	var box: Control = game.get("_world_selection_box")
	return box != null and box.visible and bool(game.get("_world_selection_crossed_threshold"))

func _clean_box() -> bool:
	var box: Control = game.get("_world_selection_box")
	return box != null and not box.visible and not bool(game.get("_world_selection_pending"))

func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves") \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-stop-selected-walks-") \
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
	await frames(7)
	await click(root.get_canvas_transform() * a.global_position)
	await click(root.get_canvas_transform() * b.global_position, MOUSE_BUTTON_LEFT, true)
	var group: Array = game.call("selected_colonist_ids")
	var none := Vector2i(-999, -999)
	var t1 := _target(a, b, none)
	var t2 := _target(a, b, t1)
	if t1 == none or t2 == none:
		_refuse("targets")
		return
	var help: String = hud.call("help_text")
	check(group.size() == 2 and help.contains(tr("%s: stop selected walking orders") % PlayerText._shortcut("stop_selected_walks", "Backspace")))
	await click(_screen(t1), MOUSE_BUTTON_RIGHT)
	var initial_a: Vector2i = a.get("path_goal_tile")
	var initial_b: Vector2i = b.get("path_goal_tile")
	var box := await _start_box()
	await key(KEY_BACKSPACE)
	var stable_box: bool = box and bool(game.get("_world_selection_pending")) and a.get("path_goal_tile") == initial_a \
		and b.get("path_goal_tile") == initial_b and bool(a.get("has_move_target")) and bool(b.get("has_move_target"))
	await key(KEY_ESCAPE)
	await button(Vector2(620, 318), MOUSE_BUTTON_LEFT, false)
	check(stable_box and _clean_box())

	var start_a := a.global_position
	var start_b := b.global_position
	game.call("set_simulation_paused", false)
	for _i in 100:
		if a.global_position.distance_to(start_a) >= 1.5 and b.global_position.distance_to(start_b) >= 1.5:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	check(a.global_position.distance_to(start_a) >= 1.5 and b.global_position.distance_to(start_b) >= 1.5
		and bool(a.get("has_move_target")) and bool(b.get("has_move_target")))
	game.call("pan_camera", Vector2(980, 620))
	await frames(5)
	var offscreen := root.get_visible_rect()
	var both_off := not offscreen.has_point(root.get_canvas_transform() * a.global_position) \
		and not offscreen.has_point(root.get_canvas_transform() * b.global_position)
	await key(KEY_BACKSPACE)
	check(both_off and not bool(a.get("has_move_target")) and not bool(b.get("has_move_target"))
		and group == game.call("selected_colonist_ids") and bool(game.call("is_simulation_paused")))

	game.call("debug_move_camera", center)
	await frames(7)
	await click(_screen(t1), MOUSE_BUTTON_RIGHT)
	var hold := hud.find_child("Combat_hold", true, false) as Button
	if hold == null or not hold.is_visible_in_tree() or hold.disabled:
		_refuse("hold")
		return
	await click(hold.get_global_rect().get_center())
	await click(_screen(t2), MOUSE_BUTTON_RIGHT)
	var orders: Dictionary = game.get("_combat_orders")
	var protected_id := str(game.call("selected_colonist_id"))
	var protected := b if protected_id == str(b.get("stable_id")) else a
	var ordinary := a if protected == b else b
	var protected_goal: Vector2i = protected.get("path_goal_tile")
	var protected_serial := int(protected.get("move_order_serial"))
	var armed := orders.has(protected_id) and bool(protected.get("has_move_target")) and bool(ordinary.get("has_move_target"))
	var text_layer := CanvasLayer.new()
	text_layer.layer = 200
	game.add_child(text_layer)
	var editor := LineEdit.new()
	editor.position = Vector2(550, 100)
	editor.size = Vector2(170, 38)
	editor.text = "ab"
	text_layer.add_child(editor)
	editor.grab_focus()
	editor.caret_column = 2
	await frames(3)
	await key(KEY_BACKSPACE)
	check(armed and editor.text == "a" and bool(ordinary.get("has_move_target"))
		and protected.get("path_goal_tile") == protected_goal)
	editor.release_focus()
	text_layer.queue_free()
	await frames(3)
	await key(KEY_BACKSPACE)
	check(not bool(ordinary.get("has_move_target")) and bool(protected.get("has_move_target"))
		and orders.has(protected_id) and protected.get("path_goal_tile") == protected_goal
		and int(protected.get("move_order_serial")) == protected_serial and group == game.call("selected_colonist_ids"))
	finish()
