extends "res://scripts/dev/test_portrait_walk_stop.gd"

## Targeted mouse repro; only the deliberate stale-menu mutation calls the
## queue API directly. Normal routes and undo use the real HUD/world input.
const UNDO_CLI := "--uf-remove-pending-walk"
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const BUTTON := "Action_portrait_remove_last_walk_waypoint"


func finish() -> void:
	print("UF_PORTRAIT_UNDO_WAYPOINT passed=%d total=%d" % [passed, total])
	quit(0 if total == 6 and passed == total else 1)


func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_PORTRAIT_UNDO_WAYPOINT_GATE gate=%d pass=%d" % [total, int(ok)])


func _abort(stage: int) -> void:
	print("UF_PORTRAIT_UNDO_WAYPOINT_SETUP stage=%d" % stage)
	finish()


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray([UNDO_CLI]) \
			or not Guard.exact_native_window("uf-remove-pending-walk") \
			or DirAccess.dir_exists_absolute("user://saves"):
		_abort(1)
		return
	if change_scene_to_file(MENU) != OK:
		_abort(2)
		return
	await frames(25)
	if not await menu_button("ColoniesButton"):
		_abort(2)
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		_abort(2)
		return
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or bool(game.call("load_failed")):
		_abort(3)
		return
	var hud := game.get_node("HUD")
	TranslationServer.set_locale("zh_CN")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(80)
	var actors := game.get_node("Colonists")
	if actors.get_child_count() < 2:
		_abort(3)
		return
	var a := actors.get_child(0) as Node2D
	var b := actors.get_child(1) as Node2D
	var id_a := str(a.get("stable_id"))
	var id_b := str(b.get("stable_id"))
	game.call("debug_move_camera", (a.global_position + b.global_position) * 0.5)
	await frames(7)
	var ap: Rect2 = hud.call("colonist_strip_button_rect", id_a)
	var bp: Rect2 = hud.call("colonist_strip_button_rect", id_b)
	var points := _destinations(a.call("world_tile"), b.call("world_tile"))
	if not ap.has_area() or not bp.has_area() or points.size() != 4:
		_abort(4)
		return
	await click(bp.get_center())
	await click(_screen(points[3]), MOUSE_BUTTON_RIGHT)
	await click(ap.get_center())
	await click(_screen(points[0]), MOUSE_BUTTON_RIGHT)
	await click(_screen(points[1]), MOUSE_BUTTON_RIGHT, true)
	await click(_screen(points[2]), MOUSE_BUTTON_RIGHT, true)
	var own_serial := int(a.get("move_order_serial"))
	var other_serial := int(b.get("move_order_serial"))
	var first_ok: bool = game.call("selected_colonist_ids") == [id_a] \
			and a.get("path_goal_tile") == points[0] and b.get("path_goal_tile") == points[3] \
			and _queued(id_a) == [points[1], points[2]]
	check(first_ok)
	if not first_ok:
		finish()
		return
	await click(ap.get_center(), MOUSE_BUTTON_RIGHT)
	var row := _undo_row(hud)
	var shown := row != null and row.text == "撤回最后一个待走点"
	check(shown)
	if not shown:
		finish()
		return
	await click(row.get_global_rect().get_center())
	check(_queued(id_a) == [points[1]] and a.get("path_goal_tile") == points[0] \
			and int(a.get("move_order_serial")) == own_serial and b.get("path_goal_tile") == points[3] \
			and int(b.get("move_order_serial")) == other_serial)

	await click(ap.get_center(), MOUSE_BUTTON_RIGHT)
	row = _undo_row(hud)
	if row == null:
		_abort(5)
		return
	game.call("_enqueue_walk_waypoint", points[2])
	await click(row.get_global_rect().get_center())
	check(_queued(id_a) == [points[1], points[2]] and int(a.get("move_order_serial")) == own_serial)

	await click(bp.get_center(), MOUSE_BUTTON_LEFT, true)
	await click(ap.get_center(), MOUSE_BUTTON_RIGHT)
	var selected: Array = game.call("selected_colonist_ids")
	check(selected.size() == 2 and selected.has(id_a) and selected.has(id_b)
			and _undo_row(hud) == null and _queued(id_a) == [points[1], points[2]])
	await key(KEY_ESCAPE)
	await click(ap.get_center())
	for _step in 2:
		await click(ap.get_center(), MOUSE_BUTTON_RIGHT)
		row = _undo_row(hud)
		if row == null:
			_abort(5)
			return
		await click(row.get_global_rect().get_center())
	await click(ap.get_center(), MOUSE_BUTTON_RIGHT)
	check(_undo_row(hud) == null and _queued(id_a).is_empty() \
			and bool(a.get("has_move_target")) and a.get("path_goal_tile") == points[0] \
			and int(a.get("move_order_serial")) == own_serial and int(b.get("move_order_serial")) == other_serial)
	finish()


func _queued(id: String) -> Array:
	var queues: Dictionary = game.get("_walk_waypoints")
	return (queues.get(id, []) as Array).duplicate()


func _undo_row(hud: Node) -> Button:
	var row := hud.find_child(BUTTON, true, false) as Button
	return row if row != null and row.is_visible_in_tree() and bool(hud.call("context_menu_open")) else null


func _destinations(from_a: Vector2i, from_b: Vector2i) -> Array[Vector2i]:
	var points: Array[Vector2i] = []
	for y in range(-6, 7):
		for x in range(-6, 7):
			var tile := from_a + Vector2i(x, y)
			if tile.distance_to(from_a) < 3.0 or tile.distance_to(from_b) < 3.0:
				continue
			var at := _screen(tile)
			if not Rect2(430, 180, 290, 210).has_point(at):
				continue
			var context: Dictionary = game.call("context_actions_at_screen", at)
			var target: Dictionary = context.get("target", {})
			if target.get("kind") != "tile" or not bool(target.get("visible", false)) \
					or not bool(target.get("walkable", false)) or not (context.get("actions", []) as Array).is_empty():
				continue
			var path_a: Dictionary = game.call("find_path", from_a, tile, 2000)
			var path_b: Dictionary = game.call("find_path", from_b, tile, 2000)
			if not bool(path_a.get("ok", false)) or not bool(path_b.get("ok", false)):
				continue
			points.append(tile)
			if points.size() == 4:
				return points
	return points
