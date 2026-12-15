extends Node

## Acceptance driver for the multi-select / chained-order / fog-policy overhaul.
## Runs against the real colony controller with real mouse & key events where
## the player would use them. Headless by default; pass --uf-ctrl-shots=<dir>
## in a windowed run to also save screenshots.
##
## Checks:
##   selection  : click, Shift add/remove, drag box, Ctrl+1..9 save, 1..9 recall
##   command    : multi-colonist move, Shift+right-click queue, order status
##   fog orders : explored-but-hidden move, unexplored directional explore
##   no-fog     : toggle off/on without breaking rendering or orders
##   persistence: save -> reload keeps fog history and orders still work

const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")

var _controller: Object
var _hud: Object
var _checks: Dictionary = {}
var _order: Array[String] = []
var _shots: String = ""
var _saved_priorities: Dictionary = {}


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-ctrl-shots="):
			_shots = str(arg.trim_prefix("--uf-ctrl-shots="))
	_controller = get_parent()
	_hud = _controller.get_node_or_null("HUD")
	call_deferred("_run")


func _check(name: String, ok: bool, detail: String = "") -> void:
	_checks[name] = {"ok": ok, "detail": detail}
	_order.append(name)
	if not ok:
		print("[CTRL_FAIL] %s %s" % [name, detail])
	else:
		print("[CTRL_PASS] %s %s" % [name, detail])


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 400) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false


func _shot(tag: String) -> void:
	if _shots == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	if img == null:
		return
	var path: String = "%s%s.png" % [_shots, tag]
	img.save_png(path)


func _push_mouse(point: Vector2, button: MouseButton, pressed: bool, shift: bool = false) -> void:
	var ev := InputEventMouseButton.new()
	ev.position = point
	ev.global_position = point
	ev.button_index = button
	ev.pressed = pressed
	ev.shift_pressed = shift
	if pressed:
		if button == MOUSE_BUTTON_LEFT:
			ev.button_mask = MOUSE_BUTTON_MASK_LEFT
		elif button == MOUSE_BUTTON_RIGHT:
			ev.button_mask = MOUSE_BUTTON_MASK_RIGHT
	get_viewport().push_input(ev, true)


func _click_mouse(point: Vector2, button: MouseButton, shift: bool = false) -> void:
	_push_mouse(point, button, true, shift)
	await get_tree().process_frame
	_push_mouse(point, button, false, shift)
	await get_tree().process_frame


func _drag_mouse(from: Vector2, to: Vector2, shift: bool = false) -> void:
	_push_mouse(from, MOUSE_BUTTON_LEFT, true, shift)
	await get_tree().process_frame
	for step in range(1, 6):
		var p: Vector2 = from.lerp(to, float(step) / 5.0)
		var mm := InputEventMouseMotion.new()
		mm.position = p
		mm.global_position = p
		mm.relative = (to - from) / 5.0
		mm.button_mask = MOUSE_BUTTON_MASK_LEFT
		get_viewport().push_input(mm, true)
		await get_tree().process_frame
	_push_mouse(to, MOUSE_BUTTON_LEFT, false, shift)
	await get_tree().process_frame
	await get_tree().process_frame


func _push_key(keycode: int, ctrl: bool = false, shift: bool = false) -> void:
	var down := InputEventKey.new()
	down.keycode = keycode
	down.physical_keycode = keycode
	down.pressed = true
	down.ctrl_pressed = ctrl
	down.shift_pressed = shift
	Input.parse_input_event(down)
	await get_tree().process_frame
	var up := InputEventKey.new()
	up.keycode = keycode
	up.physical_keycode = keycode
	up.pressed = false
	up.ctrl_pressed = ctrl
	up.shift_pressed = shift
	Input.parse_input_event(up)
	await get_tree().process_frame


func _ids() -> Array:
	return _controller.call("selected_colonist_ids") as Array


func _fog() -> Object:
	return _controller.get("fog") as Object


func _colonist(index: int) -> Object:
	return _controller.get_node("Colonists/Colonist%d" % index) as Object


func _focus(tile: Vector2i, zoom: float = 1.6) -> void:
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(tile))
	_controller.call("debug_set_camera_zoom", zoom)
	await _wait_frames(2)


func _run() -> void:
	await _wait_frames(25)
	# A brand-new save opens the first-entry guide, which is modal and eats
	# pointer input. Dismiss it with a real Enter keypress, as a player would.
	if _hud != null and _hud.has_method("guide_visible") and bool(_hud.call("guide_visible")):
		await _push_key(KEY_ENTER)
		await _wait_frames(6)
		_check("guide_dismissed_with_enter", not bool(_hud.call("guide_visible")))
	_freeze_autonomous_work()
	await _test_selection_and_groups()
	await _test_multi_move_and_queue()
	await _test_fog_orders()
	await _test_auto_work_resumes()
	await _test_no_fog_mode()
	await _test_save_reload()
	_finish()


## Autonomous labour must keep running when the player gives no orders. Park
## every priority at 0 for the deterministic command checks, then restore the
## real new-game profile in `_test_auto_work_resumes`.
func _freeze_autonomous_work() -> void:
	for id_v in (_controller.call("colonist_ids") as Array):
		var id: String = str(id_v)
		for job in PlayerTextScript.JOB_ORDER:
			if _saved_priorities.is_empty():
				_saved_priorities["%s|%s" % [id, str(job)]] = int(_controller.call("work_priority_of", id, str(job)))
			_controller.call("set_work_priority", id, str(job), 0)
	_controller.call("debug_reset_work_state")


func _test_auto_work_resumes() -> void:
	for c in [_colonist(0), _colonist(1)]:
		c.call("stop")
	await _wait_frames(2)
	# Hand the original job profile back; an idle colonist with no player
	# orders must pick up autonomous work again on its own.
	for id_v in (_controller.call("colonist_ids") as Array):
		var id: String = str(id_v)
		for job in PlayerTextScript.JOB_ORDER:
			var weight: int = int(_saved_priorities.get("%s|%s" % [id, str(job)], 2))
			_controller.call("set_work_priority", id, str(job), weight)
	var resumed: bool = await _wait_until(func() -> bool:
		return (bool(_colonist(0).get("has_work_target")) or bool(_colonist(1).get("has_work_target"))
			or bool(_colonist(0).get("has_move_target")) or bool(_colonist(1).get("has_move_target"))), 300)
	_check("autonomous_work_resumes_without_orders", resumed,
		"c0 work=%s move=%s c1 work=%s move=%s" % [str(_colonist(0).get("work_kind")), str(_colonist(0).get("has_move_target")),
			str(_colonist(1).get("work_kind")), str(_colonist(1).get("has_move_target"))])
	# Freeze again so the fog-order checks below stay deterministic.
	_freeze_autonomous_work()


func _test_selection_and_groups() -> void:
	# Keep the camera left of the pair so both colonists and the drag box stay
	# clear of the HUD panels even at 900x600.
	await _focus(Vector2i(0, 3), 1.4)
	# Put both colonists at known distinct spots in view.
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(Vector2i(2, 3)))
	_controller.call("teleport_colonist", 1, ExplorationScript.tile_center_world(Vector2i(4, 3)))
	await _wait_frames(4)
	var p0: Vector2 = _controller.call("world_to_screen", _colonist(0).global_position)
	var p1: Vector2 = _controller.call("world_to_screen", _colonist(1).global_position)

	# 1) Plain click selects one.
	await _click_mouse(p0, MOUSE_BUTTON_LEFT)
	_check("click_selects_single", _ids() == ["Colonist0"], str(_ids()))

	# 2) Shift+click adds the second, Shift+click again removes it.
	await _click_mouse(p1, MOUSE_BUTTON_LEFT, true)
	_check("shift_click_adds", (_ids() as Array).size() == 2 and _ids().has("Colonist1"), str(_ids()))
	await _click_mouse(p1, MOUSE_BUTTON_LEFT, true)
	_check("shift_click_removes", _ids() == ["Colonist0"], str(_ids()))
	await _shot("01-single-selection")

	# 3) Drag box across both colonists selects both.
	var a: Vector2 = p0.min(p1) - Vector2(30, 40)
	var b: Vector2 = p0.max(p1) + Vector2(30, 40)
	await _drag_mouse(a, b)
	_check("box_select_selects_both", (_ids() as Array).size() == 2
		and _ids().has("Colonist0") and _ids().has("Colonist1"), str(_ids()))
	await _wait_frames(2)
	await _shot("02-box-selection")

	# 4) Ctrl+1 saves the group; click single then press 1 recalls both.
	await _push_key(KEY_1, true)
	var groups: Dictionary = _controller.call("group_bindings_report") as Dictionary
	_check("ctrl_digit_saves_group", (groups.get(1, []) as Array).size() == 2, str(groups))
	await _click_mouse(p0, MOUSE_BUTTON_LEFT)
	_check("single_after_group", _ids() == ["Colonist0"], str(_ids()))
	await _push_key(KEY_1)
	_check("digit_recalls_group", (_ids() as Array).size() == 2, str(_ids()))
	await _wait_frames(2)
	await _shot("03-group-recalled")


func _test_multi_move_and_queue() -> void:
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(Vector2i(4, 2)))
	_controller.call("teleport_colonist", 1, ExplorationScript.tile_center_world(Vector2i(4, 4)))
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(Vector2i(6, 3)))
	_controller.call("debug_set_camera_zoom", 1.6)
	await _wait_frames(6)
	var c0: Object = _colonist(0)
	var c1: Object = _colonist(1)
	# Group 1 still holds both colonists. Right-click visible open ground at
	# (9,3), inside both colonists' vision. Slow-motion (0.25x) is only for
	# legible evidence frames; the command path and status are the real ones.
	_controller.call("set_player_simulation_speed", 0.25)
	var target_tile := Vector2i(9, 3)
	var target_state: int = int(_controller.call("tile_state", target_tile))
	await _click_mouse(_controller.call("world_to_screen", ExplorationScript.tile_center_world(target_tile)),
		MOUSE_BUTTON_RIGHT)
	var both_move: bool = bool(c0.get("has_move_target")) and bool(c1.get("has_move_target"))
	_check("right_click_moves_all_selected", both_move and target_state == ExplorationScript.VISIBLE,
		"tile_state=%d c0=%s c1=%s selected=%s note=%s" % [target_state, str(c0.get("has_move_target")),
			str(c1.get("has_move_target")), str(_ids()), str(_controller.call("order_status_for", "Colonist0"))])
	var status0: Dictionary = _controller.call("order_status_for", "Colonist0") as Dictionary
	_check("order_status_visible", str(status0.get("current", "")) == "Moving", str(status0))
	await _wait_frames(2)
	await _shot("04-multi-move-order")
	_controller.call("set_player_simulation_speed", 1.0)

	# Stop both, then Shift+right-click twice on two tiles: the first order
	# starts right away, the second one is queued behind it.
	c0.call("stop")
	c1.call("stop")
	await _wait_frames(2)
	var t1 := Vector2i(7, 3)
	var t2 := Vector2i(8, 4)
	_controller.call("set_player_simulation_speed", 0.25)
	await _click_mouse(_controller.call("world_to_screen", ExplorationScript.tile_center_world(t1)),
		MOUSE_BUTTON_RIGHT, true)
	await _click_mouse(_controller.call("world_to_screen", ExplorationScript.tile_center_world(t2)),
		MOUSE_BUTTON_RIGHT, true)
	var q0: int = int(_controller.call("queued_order_count", "Colonist0"))
	var qstatus: Dictionary = _controller.call("order_status_for", "Colonist0") as Dictionary
	_check("shift_right_click_queues_orders", q0 >= 1 and bool(c0.get("has_move_target")),
		"queued=%d has_move=%s status=%s" % [q0, str(c0.get("has_move_target")), str(qstatus)])
	_check("queued_status_lists_next", (qstatus.get("queued", []) as Array).size() >= 1, str(qstatus))
	await _shot("04b-queued-order")
	_controller.call("set_player_simulation_speed", 1.0)
	# Let the whole chain play out at 3x: both orders must finish in sequence.
	_controller.call("set_player_simulation_speed", 3.0)
	var finished_first: bool = await _wait_until(func() -> bool:
		return _controller.call("queued_order_count", "Colonist0") == 0 and not bool(_colonist(0).get("has_move_target")),
		1200)
	_controller.call("set_player_simulation_speed", 1.0)
	_check("queued_orders_execute_in_sequence", finished_first and _controller.call("order_status_for", "Colonist0").get("queued_count", -1) == 0,
		str(_controller.call("order_status_for", "Colonist0")))


func _find_tile_with_state(wanted: int, near: Vector2i, max_radius: int = 40) -> Vector2i:
	for radius in range(1, max_radius):
		for y in range(near.y - radius, near.y + radius + 1):
			for x in range(near.x - radius, near.x + radius + 1):
				if maxi(absi(x - near.x), absi(y - near.y)) != radius:
					continue
				var tile := Vector2i(x, y)
				if int(_controller.call("tile_state", tile)) == wanted:
					return tile
	return Vector2i(-9999, -9999)


func _test_fog_orders() -> void:
	# Refresh fog for the two colonists at their current positions.
	await _wait_frames(3)
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(Vector2i(2, 3)))
	_controller.call("teleport_colonist", 1, ExplorationScript.tile_center_world(Vector2i(5, 3)))
	_fog().call("refresh_visible", true)
	await _wait_frames(2)
	# Reveal a patch around these two, then walk far away so it becomes EXPLORED.
	var explored: Vector2i = _find_tile_with_state(ExplorationScript.EXPLORED, Vector2i(4, 3), 30)
	if explored == Vector2i(-9999, -9999):
		# Create explored memory: stand somewhere, then move away.
		_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(Vector2i(12, 3)))
		_controller.call("teleport_colonist", 1, ExplorationScript.tile_center_world(Vector2i(15, 3)))
		_fog().call("refresh_visible", true)
		await _wait_frames(1)
		_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(Vector2i(2, 3)))
		_controller.call("teleport_colonist", 1, ExplorationScript.tile_center_world(Vector2i(5, 3)))
		_fog().call("refresh_visible", true)
		await _wait_frames(1)
		explored = _find_tile_with_state(ExplorationScript.EXPLORED, Vector2i(12, 3), 24)
	_check("has_explored_hidden_tile", explored != Vector2i(-9999, -9999), str(explored))

	# Select both again via group 1.
	await _push_key(KEY_1)
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(Vector2i(2, 3)))
	_controller.call("teleport_colonist", 1, ExplorationScript.tile_center_world(Vector2i(5, 3)))
	_colonist(0).call("stop")
	_colonist(1).call("stop")
	await _focus(explored, 1.6)
	await _wait_frames(2)
	# Explored hidden tile: right click issues a move order, no context menu.
	_controller.call("set_player_simulation_speed", 0.25)
	var before_sel: Array = _ids()
	await _click_mouse(_controller.call("world_to_screen", ExplorationScript.tile_center_world(explored)),
		MOUSE_BUTTON_RIGHT)
	var state_during: int = int(_controller.call("tile_state", explored))
	var move_ok: bool = bool(_colonist(0).get("has_move_target")) or bool(_colonist(1).get("has_move_target"))
	_check("explored_hidden_right_click_moves", move_ok and state_during == ExplorationScript.EXPLORED,
		"state=%d move=%s sel=%s status=%s" % [state_during, str(move_ok), str(before_sel),
			str(_controller.call("order_status_for", "Colonist0"))])
	await _shot("05-explored-move-order")
	_controller.call("set_player_simulation_speed", 1.0)

	# Unexplored tile at the edge of vision: right click issues exploration.
	_colonist(0).call("stop")
	_colonist(1).call("stop")
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(Vector2i(2, 3)))
	_controller.call("teleport_colonist", 1, ExplorationScript.tile_center_world(Vector2i(5, 3)))
	_fog().call("refresh_visible", true)
	await _wait_frames(2)
	var unexplored: Vector2i = _find_tile_with_state(ExplorationScript.UNEXPLORED, Vector2i(2, 3), 30)
	_check("has_unexplored_tile", unexplored != Vector2i(-9999, -9999), str(unexplored))
	await _focus(unexplored, 1.6)
	await _wait_frames(2)
	var state_before: int = int(_controller.call("tile_state", unexplored))
	var hit: Dictionary = _controller.call("world_hit_at_screen",
		_controller.call("world_to_screen", ExplorationScript.tile_center_world(unexplored))) as Dictionary
	_check("unexplored_hit_hides_details", not bool(hit.get("visible", true)) and not hit.has("ore_id")
		and not hit.has("terrain") and not hit.has("items"), str(hit))
	_controller.call("set_player_simulation_speed", 0.25)
	await _click_mouse(_controller.call("world_to_screen", ExplorationScript.tile_center_world(unexplored)),
		MOUSE_BUTTON_RIGHT)
	var exploring: bool = bool(_colonist(0).get("has_move_target")) or bool(_colonist(1).get("has_move_target"))
	var note: String = str(_colonist(0).get("auto_note")) + " " + str(_colonist(1).get("auto_note"))
	var state_after_click: int = int(_controller.call("tile_state", unexplored))
	_check("unexplored_right_click_explores", exploring and state_after_click == ExplorationScript.UNEXPLORED,
		"move=%s state_after_click=%d note=%s status=%s" % [str(exploring), state_after_click, note,
			str(_controller.call("order_status_for", "Colonist0"))])
	await _shot("06-unexplored-explore-order")
	_controller.call("set_player_simulation_speed", 1.0)

	# Walking actually reveals the target area: at 3x sim speed wait until the
	# colonist reaches the tile or vision covers it.
	_controller.call("set_player_simulation_speed", 3.0)
	var revealed: bool = await _wait_until(func() -> bool:
		return int(_controller.call("tile_state", unexplored)) != ExplorationScript.UNEXPLORED, 1500)
	_controller.call("set_player_simulation_speed", 1.0)
	_check("exploration_reveals_new_tiles", revealed,
		"state_after=%d" % int(_controller.call("tile_state", unexplored)))
	await _wait_frames(2)
	await _shot("07-exploration-revealed")


func _test_no_fog_mode() -> void:
	_colonist(0).call("stop")
	_colonist(1).call("stop")
	_controller.call("set_fog_enabled", false)
	await _wait_frames(6)
	_check("fog_off_flag", not bool(_controller.call("fog_enabled")))
	var far_tile := Vector2i(40, 12)
	await _focus(far_tile, 1.0)
	# Let streamer load chunks around the camera.
	await _wait_frames(120)
	var state: int = int(_controller.call("tile_state", far_tile))
	_check("fog_off_resident_tiles_visible", state == ExplorationScript.VISIBLE, "state=%d" % state)
	await _push_key(KEY_1)
	await _focus(Vector2i(4, 3), 1.0)
	_colonist(0).call("stop")
	_colonist(1).call("stop")
	await _wait_frames(3)
	await _click_mouse(_controller.call("world_to_screen", ExplorationScript.tile_center_world(Vector2i(7, 3))),
		MOUSE_BUTTON_RIGHT)
	await _wait_frames(3)
	_check("fog_off_orders_work", bool(_colonist(0).get("has_move_target")) or bool(_colonist(1).get("has_move_target")))
	await _shot("08-fog-off")
	_controller.call("set_fog_enabled", true)
	await _wait_frames(4)
	_check("fog_on_again_flag", bool(_controller.call("fog_enabled")))
	var near_state: int = int(_controller.call("tile_state", Vector2i(3, 3)))
	_check("fog_on_again_visible_near_colonists", near_state == ExplorationScript.VISIBLE, "state=%d" % near_state)
	var hidden_state: int = int(_controller.call("tile_state", Vector2i(40, 12)))
	_check("fog_on_again_hides_far_no_fog_reveal", hidden_state != ExplorationScript.VISIBLE, "state=%d" % hidden_state)
	await _shot("09-fog-on-again")


func _test_save_reload() -> void:
	_colonist(0).call("stop")
	_colonist(1).call("stop")
	await _wait_frames(2)
	var save_result: Dictionary = _controller.call("player_save") as Dictionary
	_check("save_ok", bool(save_result.get("ok", false)), str(save_result))
	var explored: Vector2i = _find_tile_with_state(ExplorationScript.EXPLORED, Vector2i(4, 3), 40)
	var load_result: Dictionary = _controller.call("player_load") as Dictionary
	_check("reload_ok", bool(load_result.get("ok", false)), str(load_result))
	await _wait_frames(10)
	await _push_key(KEY_1)
	var recalled: bool = (_ids() as Array).size() == 2
	_check("group_recall_works_after_reload", recalled, str(_ids()))
	_colonist(0).call("stop")
	_colonist(1).call("stop")
	await _wait_frames(2)
	if explored != Vector2i(-9999, -9999):
		await _focus(explored, 1.0)
		await _wait_frames(2)
		var after_state: int = int(_controller.call("tile_state", explored))
		await _click_mouse(_controller.call("world_to_screen", ExplorationScript.tile_center_world(explored)),
			MOUSE_BUTTON_RIGHT)
		await _wait_frames(3)
		_check("explored_memory_survives_reload", after_state != ExplorationScript.UNEXPLORED and
			(bool(_colonist(0).get("has_move_target")) or bool(_colonist(1).get("has_move_target"))),
			"state=%d" % after_state)
	else:
		_check("explored_memory_survives_reload", false, "no explored tile")
	await _shot("10-after-reload")


func _finish() -> void:
	var passed: int = 0
	for k in _order:
		if bool((_checks[k] as Dictionary).get("ok", false)):
			passed += 1
	var total: int = _order.size()
	var ok: bool = passed == total
	var payload: Dictionary = {"ok": ok, "passed": passed, "total": total, "checks": _checks}
	print("[CTRL_RESULT] ok=%s passed=%d/%d" % [str(ok), passed, total])
	print("[UF_SUITE_RESULT] suite=controls_fog total=%d passed=%d failed=%d ok=%s" % [total, passed, total - passed, str(ok)])
	get_tree().quit(0 if ok else 1)
