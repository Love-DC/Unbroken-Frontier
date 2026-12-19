extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-mouse-group-recall"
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
	print("UF_MOUSE_GROUP_RECALL denied=", code)
	finish()

func finish() -> void:
	print("UF_MOUSE_GROUP_RECALL passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)

func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_MOUSE_GROUP_RECALL_GATE gate=%d passed=%d" % [total, int(ok)])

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
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-mouse-group-recall-") \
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
	var recall := hud.find_child("ControlGroupsMenu", true, false) as MenuButton
	var strip := hud.find_child("ColonistStripPanel", true, false) as Control
	var deselect := hud.find_child("DeselectResidentsButton", true, false) as Button
	var build := hud.find_child("BuildButton", true, false) as Button
	var map := hud.find_child("MapButton", true, false) as Button
	if recall == null or strip == null or deselect == null or build == null or map == null:
		_refuse("targets")
		return
	var no_groups := (game.call("session_control_group_options") as Array).is_empty()
	var initial_width := strip.size.x
	var initial_height := strip.size.y
	await key(KEY_2, true)
	hud.call("refresh_now")
	await frames(8)
	var aid := str(a.get("stable_id"))
	var bid := str(b.get("stable_id"))
	check(group.size() == 2 and group.has(aid) and group.has(bid) and no_groups \
		and recall.is_visible_in_tree() and recall.text == "编组")
	var target := _target(a, b, Vector2i(-999, -999))
	if target == Vector2i(-999, -999):
		_refuse("targets")
		return
	await click(_screen(target), MOUSE_BUTTON_RIGHT)
	var orders := _orders(a, b)
	await click(cb)
	check(bool(a.get("has_move_target")) and bool(b.get("has_move_target")) \
		and (game.call("selected_colonist_ids") as Array) == [bid] and _orders(a, b) == orders)
	await click(recall.get_global_rect().get_center())
	await frames(12)
	var popup := recall.get_popup()
	popup.id_pressed.connect(func(id: int) -> void: menu_activated = id == 2)
	var popup_size := popup.size
	var menu_open := popup.visible and popup.item_count == 1 \
		and popup.get_item_id(0) == 2 and popup.get_item_text(0) == "编组 2（2 人存活）"
	if menu_open:
		if root.gui_embed_subwindows:
			await click(Vector2(popup.position) + Vector2(popup_size) * 0.5)
		else:
			await _click_popup(popup, Vector2(popup_size) * 0.5)
	await frames(6)
	var restored_group := (game.call("selected_colonist_ids") as Array) == group
	check(menu_open and menu_activated and not popup.visible and restored_group and _orders(a, b) == orders)
	var view := root.get_visible_rect()
	var buttons: Dictionary = hud.get("_colonist_strip_buttons")
	var ar: Rect2 = (buttons[aid] as Button).get_global_rect()
	var br: Rect2 = (buttons[bid] as Button).get_global_rect()
	var dr := deselect.get_global_rect()
	var rr := recall.get_global_rect()
	var scroll := hud.get("_colonist_strip_scroll") as Control
	var stable_bounds := strip.size.x == initial_width and strip.size.y <= initial_height + 24.0
	var portraits_fit := scroll.get_global_rect().encloses(ar) and scroll.get_global_rect().encloses(br)
	var disjoint := not rr.intersects(dr) and not rr.intersects(ar) and not rr.intersects(br)
	var time_panel := hud.get("_time_controls_panel") as Control
	var entries_fit := view.encloses(dr) and view.encloses(rr) \
		and view.encloses(build.get_global_rect()) and view.encloses(map.get_global_rect()) \
		and view.encloses(time_panel.get_global_rect()) and not strip.get_global_rect().intersects(time_panel.get_global_rect())
	var old_buttons_unchanged := stable_bounds and portraits_fit and disjoint and entries_fit
	print("UF_MOUSE_GROUP_RECALL_LAYOUT bounds=%d portraits=%d disjoint=%d entries=%d" % [
		int(stable_bounds), int(portraits_fit), int(disjoint), int(entries_fit)])
	await click(dr.get_center())
	var can_clear := (game.call("selected_colonist_ids") as Array).is_empty()
	await key(KEY_2, true, true)
	var keyboard_recall := (game.call("selected_colonist_ids") as Array) == group
	print("UF_MOUSE_GROUP_RECALL_DETAIL embed=%d menu=%d activate=%d selected=%d layout=%d clear=%d keys=%d" % [
		int(root.gui_embed_subwindows), int(menu_open), int(menu_activated), int(restored_group),
		int(old_buttons_unchanged), int(can_clear), int(keyboard_recall)])
	check(old_buttons_unchanged and can_clear and keyboard_recall and _orders(a, b) == orders)
	await click(build.get_global_rect().get_center())
	var status: Dictionary = game.call("architect_status")
	var entered_build := bool(status.get("active", false))
	await key(KEY_ESCAPE)
	await click(map.get_global_rect().get_center())
	check(entered_build and bool(hud.call("world_map_open")) and _orders(a, b) == orders)
	finish()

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
