extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-mouse-group-save"
const Tiles := preload("res://scripts/world/exploration_state.gd")
var game: Node
var total := 0
var passed := 0
var menu_activated := false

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
	print("UF_MOUSE_GROUP_SAVE denied=", code)
	finish()

func finish() -> void:
	print("UF_MOUSE_GROUP_SAVE passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)

func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_MOUSE_GROUP_SAVE_GATE gate=%d passed=%d" % [total, int(ok)])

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
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-mouse-group-save-") \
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
	var group: Array[String] = game.call("selected_colonist_ids")
	var menu := hud.find_child("ControlGroupsMenu", true, false) as MenuButton
	if menu == null or group.size() != 2:
		_refuse("targets")
		return
	var target := _target(a, b, Vector2i(-999, -999))
	if target == Vector2i(-999, -999):
		_refuse("targets")
		return
	await click(_screen(target), MOUSE_BUTTON_RIGHT)
	var orders := _orders(a, b)
	var camera: Vector2 = game.call("camera_position")
	var primary := str(game.call("selected_colonist_id"))
	var before: Dictionary = game.get("_session_control_groups")
	if not menu.is_visible_in_tree():
		_refuse("starter")
		return
	await click(menu.get_global_rect().get_center())
	await frames(8)
	var popup := menu.get_popup()
	popup.id_pressed.connect(func(id: int) -> void: menu_activated = id == 101 or id == 102)
	if not check_popup(popup, 0, 101, "将当前选中的居民保存为编组 1", before.is_empty()):
		finish()
		return
	await choose_popup_row(popup, 0)
	var saved: Dictionary = game.get("_session_control_groups")
	var first_snapshot: Dictionary = (saved.get(1, {}) as Dictionary).duplicate(true)
	check(menu_activated and first_snapshot.get("ids", []) == group and first_snapshot.get("primary", "") == primary \
			and game.call("selected_colonist_ids") == group and game.call("camera_position") == camera \
			and _orders(a, b) == orders and bool(a.get("has_move_target")) and bool(b.get("has_move_target")))
	if first_snapshot.is_empty():
		finish()
		return
	menu_activated = false
	await click(menu.get_global_rect().get_center())
	await frames(8)
	if not popup.visible or popup.item_count != 2 or popup.get_item_id(1) != 102:
		_refuse("stale_setup")
		return
	# Controlled race: the existing keyboard save implementation occupies slot 2
	# through its own shared store while the mouse popup still advertises slot 2.
	game.call("select_colonist", 0)
	var single: Array[String] = game.call("selected_colonist_ids")
	game.call("_store_session_control_group", 2, single)
	game.call("_set_world_selection", group, primary)
	await choose_popup_row(popup, 1)
	saved = game.get("_session_control_groups")
	check(menu_activated and saved.get(1, {}) == first_snapshot \
			and saved.get(2, {}).get("ids", []) == single and saved.size() == 2 \
			and game.call("selected_colonist_ids") == group and _orders(a, b) == orders \
			and str(game.call("toast_text")) == "编组 2 已保存，请重新打开菜单。")
	await click(menu.get_global_rect().get_center())
	await frames(8)
	check(popup.visible and popup.item_count == 3 and popup.get_item_id(0) == 1 \
			and popup.get_item_id(1) == 2 and popup.get_item_id(2) == 103 \
			and popup.get_item_text(2) == "将当前选中的居民保存为编组 3")
	popup.hide()
	await frames(3)
	await click(ca)
	var sole: Array = game.call("selected_colonist_ids")
	await click(menu.get_global_rect().get_center())
	await frames(8)
	var recall_available := popup.visible and popup.item_count == 2 and popup.get_item_id(0) == 1
	if recall_available:
		await choose_popup_row(popup, 0)
	check(sole.size() == 1 and recall_available and game.call("selected_colonist_ids") == group \
			and str(game.call("selected_colonist_id")) == primary and _orders(a, b) == orders \
			and game.call("camera_position") == camera)
	finish()


func check_popup(popup: PopupMenu, index: int, command: int, label: String, empty: bool) -> bool:
	var ok := empty and popup.visible and popup.item_count == 1 \
		and popup.get_item_id(index) == command and popup.get_item_text(index) == label
	check(ok)
	return ok


func choose_popup_row(popup: PopupMenu, index: int) -> void:
	var at := Vector2(popup.size.x * 0.5, popup.size.y * (index + 0.5) / popup.item_count)
	if root.gui_embed_subwindows:
		await click(Vector2(popup.position) + at)
	else:
		await _click_popup(popup, at)
	await frames(6)


func _click_popup(popup: PopupMenu, at: Vector2) -> void:
	var hover := InputEventMouseMotion.new()
	hover.position = at
	hover.global_position = at
	popup.push_input(hover, true)
	await frames(2)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = at
		event.global_position = at
		event.pressed = down
		popup.push_input(event, true)
		await process_frame

func _orders(a: Node2D, b: Node2D) -> Array:
	return [a.get("has_move_target"), a.get("path_goal_tile"), a.get("move_order_serial"),
		b.get("has_move_target"), b.get("path_goal_tile"), b.get("move_order_serial")]
