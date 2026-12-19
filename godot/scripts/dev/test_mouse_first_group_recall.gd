extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-mouse-first-group-recall"
const Tiles := preload("res://scripts/world/exploration_state.gd")
var game: Node
var total := 0
var passed := 0
var menu_activated := false
var clicked_slot := 0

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
	print("UF_MOUSE_FIRST_GROUP_RECALL denied=", code)
	finish()

func finish() -> void:
	print("UF_MOUSE_FIRST_GROUP_RECALL passed=%d total=%d" % [passed, total])
	quit(0 if passed == 1 and total == 1 else 1)

func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_MOUSE_FIRST_GROUP_RECALL_GATE gate=%d passed=%d" % [total, int(ok)])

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
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-mouse-first-group-recall-") \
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
	if not popup.visible or popup.item_count != 1 or popup.get_item_id(0) != 101:
		_refuse("save_menu")
		return
	await choose_popup_row(popup, 0)
	var groups: Dictionary = game.get("_session_control_groups")
	var stored: Dictionary = groups.get(1, {})
	if stored.get("ids", []) != group or stored.get("primary", "") != primary or _orders(a, b) != orders:
		_refuse("save_state")
		return
	var aid := str(a.get("stable_id"))
	var portraits: Dictionary = hud.get("_colonist_strip_buttons")
	var portrait := portraits.get(aid) as Button
	if portrait == null or not portrait.is_visible_in_tree() or portrait.disabled:
		_refuse("portrait")
		return
	var center_point: Vector2 = portrait.get_global_rect().get_center()
	await motion(center_point, center_point)
	var hover := root.gui_get_hovered_control()
	if hover != portrait and (hover == null or not portrait.is_ancestor_of(hover)):
		_refuse("portrait_hover")
		return
	await click(center_point)
	var sole: bool = game.call("selected_colonist_ids") == [aid]
	if not sole:
		_refuse("sole")
		return
	await click(menu.get_global_rect().get_center())
	await frames(8)
	var recall_available := popup.visible and popup.item_count == 1 and popup.get_item_id(0) == 1
	if not recall_available:
		_refuse("recall_menu")
		return
	popup.id_pressed.connect(_record_slot)
	var hit := Vector2(-1, -1)
	for y in range(8, mini(56, popup.size.y - 3), 3):
		var point := Vector2(popup.size.x * 0.5, y)
		if root.gui_embed_subwindows:
			var root_point := Vector2(popup.position) + point
			await motion(root_point, root_point)
		else:
			var entered := InputEventMouseMotion.new()
			entered.position = point
			entered.global_position = point
			popup.push_input(entered, true)
			await frames(2)
		if popup.get_focused_item() == 0:
			hit = point
			break
	if hit.x < 0.0:
		_refuse("recall_hover")
		return
	if root.gui_embed_subwindows:
		await click(Vector2(popup.position) + hit)
	else:
		await _click_popup(popup, hit)
	await frames(8)
	var selected: bool = game.call("selected_colonist_ids") == group
	var same_primary := str(game.call("selected_colonist_id")) == primary
	var unchanged_orders := _orders(a, b) == orders
	var unchanged_camera: bool = game.call("camera_position") == camera
	print("UF_MOUSE_FIRST_GROUP_RECALL_DETAIL sole=%d menu=%d hover=%d clicked=%d selected=%d primary=%d orders=%d camera=%d" % [
		int(sole), int(recall_available), int(hit.x >= 0.0), clicked_slot, int(selected), int(same_primary),
		int(unchanged_orders), int(unchanged_camera)])
	check(clicked_slot == 1 and selected and same_primary and unchanged_orders and unchanged_camera \
			and bool(a.get("has_move_target")) and bool(b.get("has_move_target")))
	finish()


func _record_slot(slot: int) -> void:
	clicked_slot = slot


func choose_popup_row(popup: PopupMenu, index: int) -> void:
	var point := Vector2(popup.size.x * 0.5, popup.size.y * (index + 0.5) / popup.item_count)
	if root.gui_embed_subwindows:
		await click(Vector2(popup.position) + point)
	else:
		await _click_popup(popup, point)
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
