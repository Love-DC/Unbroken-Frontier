extends Node

## MVP-03 autonomous mining regression driver.
##
## Runs inside the real dev scene (ChunkStreamer + ChunkView + OreView +
## FogController + colonists + controller). Modes (--uf-03-mode=):
##   full         in-scene acceptance suite
##   prepare      enable auto-mining, mine one unit, save the restart slot
##   verify       separate process: --uf-autoload-save reads that slot back
##   broken-start pre-write a v3 save with a malformed work_settings payload
##
## Every assertion prints [PASS]/[FAIL] and lands in a JSON report. Test-only
## hooks used here are controller.debug_set_surface_ore(),
## debug_replace_exploration(), debug_live_ore() and teleport_colonist(); none
## of them is reachable from gameplay input.

const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")

const SLOT: String = "mvp03_auto_mining"
const RESTART_SLOT: String = "mvp03_restart"
const BROKEN_SLOT: String = "mvp03_broken"
const REPORT_PATH: String = "user://mvp03_report.json"
const PREPARE_REPORT_PATH: String = "user://mvp03_prepare_report.json"
const RESTART_REPORT_PATH: String = "user://mvp03_restart_report.json"
const EXPECTED_PATH: String = "user://mvp03_expected.json"
const BROKEN_REPORT_PATH: String = "user://mvp03_broken_report.json"

## Controlled veins. A and B are inside the initial visible radius; HIDDEN is
## in the same active chunk but deliberately outside every colonist's vision.
const ORE_A: Vector2i = Vector2i(3, 3)
const ORE_B: Vector2i = Vector2i(6, 3)
const ORE_HIDDEN: Vector2i = Vector2i(28, 28)
## Explored and dim, with a remembered "empty" record but a live vein that was
## never observed from the fog. A live-chunk read here would leak information.
const ORE_STALE: Vector2i = Vector2i(14, 14)
const C0_HOME: Vector2i = Vector2i(1, 1)
const C1_HOME: Vector2i = Vector2i(10, 1)
const C0_ID: String = "c-01"
const C1_ID: String = "c-02"
const JOB_MINING: String = "mining"

const WORK_PERIOD: float = 0.12
const MOVE_SPEED: float = 600.0

var _report: Dictionary = {"checks": {}, "ok": false, "engine": "", "os": "", "mode": "", "notes": []}
var _controller: Object = null
var _mode: String = "full"
var _shot_prefix: String = ""
var _expected: Dictionary = {}
var _broken_hash: String = ""


func _ready() -> void:
	_controller = get_parent()
	_report["engine"] = Engine.get_version_info().get("string", "unknown")
	_report["os"] = OS.get_name()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-03-mode="):
			_mode = str(arg.trim_prefix("--uf-03-mode="))
		elif arg.begins_with("--uf-03-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-03-shot-prefix="))
	_report["mode"] = _mode
	if _shot_prefix != "":
		var cam: Camera2D = get_parent().get_node_or_null("Camera2D") as Camera2D
		if cam != null:
			cam.zoom = Vector2(2.0, 2.0)
	if _mode == "broken-start":
		# Child _ready precedes the controller's, so the corrupt file is in
		# place before autoload tries to read it.
		_prepare_broken_slot()
	call_deferred("_dispatch")


func _dispatch() -> void:
	match _mode:
		"prepare":
			await _run_prepare()
		"verify":
			await _run_verify()
		"broken-start":
			await _run_broken_start()
		_:
			await _run_full()


# ------------------------------------------------------------------ helpers

func _check(name: String, ok: bool, detail: String = "") -> void:
	_report["checks"][name] = {"ok": ok, "detail": detail}


func _note(text: String) -> void:
	(_report["notes"] as Array).append(text)


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 400) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false


func _all_checks_ok() -> bool:
	for k in (_report["checks"] as Dictionary).keys():
		if not bool((_report["checks"] as Dictionary)[k].get("ok", false)):
			return false
	return true


func _print_summary(tag: String) -> void:
	var passed: int = 0
	var total: int = 0
	var lines: String = ""
	for k in (_report["checks"] as Dictionary).keys():
		var c: Dictionary = (_report["checks"] as Dictionary)[k]
		total += 1
		if bool(c.get("ok", false)):
			passed += 1
		lines += ("[PASS] " if bool(c.get("ok", false)) else "[FAIL] ") + str(k) + " " + str(c.get("detail", "")) + "\n"
	print("[%s_CHECKS]\n%s" % [tag, lines])
	print("[%s_RESULT] ok=%s passed=%d/%d mode=%s" % [tag, str(_report["ok"]), passed, total, _mode])


func _write_report(path: String) -> void:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()


func _shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	_check("shot_" + tag, img.save_png(path) == OK, path)


func _slot_dir(slot: String) -> String:
	return "user://saves/%s" % slot


func _slot_path(slot: String) -> String:
	return "%s/world.json" % _slot_dir(slot)


func _clear_slot(slot: String) -> void:
	var dir: String = _slot_dir(slot)
	if DirAccess.dir_exists_absolute(dir):
		for name in DirAccess.get_files_at(dir):
			DirAccess.remove_absolute("%s/%s" % [dir, name])
		DirAccess.remove_absolute(dir)
	elif FileAccess.file_exists(dir):
		DirAccess.remove_absolute(dir)


func _write_raw_slot(slot: String, data: Dictionary) -> bool:
	return _write_raw_text(slot, JSON.stringify(data, "  "))


func _write_raw_text(slot: String, text: String) -> bool:
	_clear_slot(slot)
	if DirAccess.make_dir_recursive_absolute(_slot_dir(slot)) != OK:
		return false
	var f: FileAccess = FileAccess.open(_slot_path(slot), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	return true


func _read_raw_slot(slot: String) -> Dictionary:
	if not FileAccess.file_exists(_slot_path(slot)):
		return {}
	var f: FileAccess = FileAccess.open(_slot_path(slot), FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed as Dictionary if parsed is Dictionary else {}


func _slot_hash(slot: String) -> String:
	if not FileAccess.file_exists(_slot_path(slot)):
		return "MISSING"
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(FileAccess.get_file_as_bytes(_slot_path(slot)))
	return ctx.finish().hex_encode()


func live_remaining(tile: Vector2i) -> int:
	return int((_controller.call("debug_live_ore", tile) as Dictionary).get("remaining", -1))


func cell(tile: Vector2i, ore_id: int, remaining: int) -> Array:
	return [tile.x, tile.y, 1, ore_id, remaining, 0, 0]


func _set_ore(tile: Vector2i, ore_id: int, remaining: int) -> bool:
	return bool(_controller.call("debug_set_surface_ore", tile, ore_id, remaining))


## Wipe every vein in the two chunks around the colonists, then place exactly
## the controlled veins and an explicit exploration memory. Starting from a
## known world is what makes the claim/target assertions deterministic.
func _reset_world() -> void:
	_controller.call("set_auto_mine", 0, false)
	_controller.call("set_auto_mine", 1, false)
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(C0_HOME))
	_controller.call("teleport_colonist", 1, ExplorationScript.tile_center_world(C1_HOME))
	for x in range(-16, 32):
		for y in range(-16, 32):
			var tile := Vector2i(x, y)
			if live_remaining(tile) > 0:
				_set_ore(tile, SurfaceOreScript.ORE_NONE, 0)
	_set_ore(ORE_A, SurfaceOreScript.ORE_IRON, 2)
	_set_ore(ORE_B, SurfaceOreScript.ORE_COPPER, 2)
	_set_ore(ORE_HIDDEN, SurfaceOreScript.ORE_IRON, 2)
	_set_ore(ORE_STALE, SurfaceOreScript.ORE_IRON, 2)
	_controller.call("debug_replace_exploration", [cell(ORE_A, 1, 2), cell(ORE_B, 2, 2)])
	await _wait_frames(3)


func _move_camera(tile: Vector2i) -> void:
	var cam: Camera2D = get_parent().get_node_or_null("Camera2D") as Camera2D
	if cam != null:
		cam.global_position = ExplorationScript.tile_center_world(tile)


# ---------------------------------------------------------------- full suite

func _run_full() -> void:
	_clear_slot(SLOT)
	_clear_slot(RESTART_SLOT)
	_clear_slot(BROKEN_SLOT)
	_move_camera(Vector2i.ZERO)
	for i in 2:
		_controller.call("set_colonist_speed", i, MOVE_SPEED)
		_controller.call("set_colonist_work_period", i, WORK_PERIOD)
	var ready: bool = await _wait_until(func():
		var s: Dictionary = _controller.call("get_streamer_stats")
		return int(s.get("active_chunks", 0)) >= 9 and int(s.get("pending_chunks", -1)) == 0, 1200)
	_check("setup_active_chunks", ready, str(_controller.call("get_streamer_stats")))
	await _reset_world()
	_check("setup_hidden_ore", live_remaining(ORE_HIDDEN) == 2, "H=%d" % live_remaining(ORE_HIDDEN))

	_run_data_checks()
	await _run_toggle_checks()
	await _run_interaction_checks()
	await _run_hidden_checks()
	await _run_mining_checks()
	await _run_exclusivity_checks()
	await _run_manual_checks()
	await _run_persistence_checks()
	_run_rejection_checks()

	_report["ok"] = _all_checks_ok()
	_write_report(REPORT_PATH)
	_print_summary("MVP03")
	get_tree().quit()


func _run_data_checks() -> void:
	var ws: Object = WorkSettingsScript.new()
	_check("data_default_off", int(ws.call("job_priority", C0_ID, JOB_MINING)) == 0 and (ws.call("ids_with_job", JOB_MINING) as Array).is_empty(), "empty")
	_check("data_set_priority", bool(ws.call("set_priority", C0_ID, JOB_MINING, 2)) and bool(ws.call("set_priority", C1_ID, JOB_MINING, 3)), "c-01=2 c-02=3")
	_check("data_reject_bad_job", not bool(ws.call("set_priority", C0_ID, "haul", 1)), "unknown job")
	_check("data_reject_bad_value", not bool(ws.call("set_priority", C0_ID, JOB_MINING, 99)), "out of range")
	var payload: Dictionary = ws.call("serialize")
	var rows: Dictionary = payload.get("priorities", {}) as Dictionary
	_check("data_serialize", int(payload.get("version", -1)) == 2 and (payload.get("jobs", []) as Array) == [JOB_MINING]
		and int((rows.get(C0_ID, {}) as Dictionary).get(JOB_MINING, -1)) == 2
		and int((rows.get(C1_ID, {}) as Dictionary).get(JOB_MINING, -1)) == 3, str(payload))
	var restored: Object = WorkSettingsScript.new()
	_check("data_roundtrip", bool(restored.call("deserialize", payload))
		and int(restored.call("job_priority", C0_ID, JOB_MINING)) == 2
		and int(restored.call("job_priority", C1_ID, JOB_MINING)) == 3, str(payload))
	var legacy: Object = WorkSettingsScript.new()
	_check("data_legacy_missing", bool(legacy.call("deserialize", null)) and int(legacy.call("job_priority", C0_ID, JOB_MINING)) == 0, "null -> off")

	# First MVP-03 build stored scene indices. They must migrate to ids, not be
	# guessed onto a colonist after a reorder.
	var old_payload: Object = WorkSettingsScript.new()
	_check("data_legacy_decode", bool(old_payload.call("deserialize", {"version": 1, "auto_mine": [1, 0]}))
		and (old_payload.get("legacy_indices") as Array) == [1, 0], "v1 list")
	var migrate_ok: bool = bool(old_payload.call("migrate_legacy_indices", [C0_ID, C1_ID]))
	var migrate_diag: Dictionary = {
		"ok": migrate_ok,
		"legacy": old_payload.get("legacy_indices"),
		"c0": int(old_payload.call("job_priority", C0_ID, JOB_MINING)),
		"c1": int(old_payload.call("job_priority", C1_ID, JOB_MINING)),
		"prios": old_payload.get("priorities"),
		"error": str(old_payload.get("last_error")),
	}
	_check("data_legacy_migrate", migrate_ok
		and int(old_payload.call("job_priority", C0_ID, JOB_MINING)) == 1 and int(old_payload.call("job_priority", C1_ID, JOB_MINING)) == 1
		and (old_payload.get("legacy_indices") as Array).is_empty(), str(migrate_diag))

	for bad in [{"version": 3, "jobs": [], "priorities": {}},
			{"version": 2, "jobs": ["haul"], "priorities": {}},
			{"version": 2, "jobs": ["mining", "mining"], "priorities": {}},
			{"version": 2, "jobs": ["mining"], "priorities": []},
			{"version": 2, "jobs": ["mining"], "priorities": {"": {"mining": 1}}},
			{"version": 2, "jobs": ["mining"], "priorities": {C0_ID: {"haul": 1}}},
			{"version": 2, "jobs": ["mining"], "priorities": {C0_ID: {"mining": 10}}},
			{"version": 2, "jobs": ["mining"], "priorities": {C0_ID: {"mining": 1.5}}},
			{"version": 1, "auto_mine": "0"}, {"version": 1, "auto_mine": [-1]},
			{"version": 1, "auto_mine": [64]}, {"version": 1, "auto_mine": [0, 0]}]:
		var probe: Object = WorkSettingsScript.new()
		_check("data_reject_" + str(bad), not bool(probe.call("deserialize", bad)), str(probe.get("last_error")))


func _run_toggle_checks() -> void:
	_check("toggle_default_off", not bool(_controller.call("auto_mine_enabled", 0)) and not bool(_controller.call("auto_mine_enabled", 1)), "both off")
	_check("toggle_on", bool(_controller.call("set_auto_mine", 0, true)) and bool(_controller.call("auto_mine_enabled", 0)), "c0 on")
	_check("toggle_independent", not bool(_controller.call("auto_mine_enabled", 1)), "c1 still off")
	_check("toggle_toggle_back", bool(_controller.call("toggle_auto_mine", 0)) and not bool(_controller.call("auto_mine_enabled", 0)), "c0 off")
	_check("toggle_out_of_range", not bool(_controller.call("set_auto_mine", 99, true)), "rejected")
	var before: Vector2 = (_controller.call("colonist_positions") as Array)[0]
	await _wait_frames(30)
	var after: Vector2 = (_controller.call("colonist_positions") as Array)[0]
	_check("toggle_disabled_no_move", before.distance_to(after) < 0.001, "pos=%s" % str(after))


func _run_interaction_checks() -> void:
	# Camera is independent by default; F is a re-centre, not a follow toggle.
	_check("camera_default_no_follow", not bool(_controller.call("camera_follow_enabled")), "no follow")

	_controller.call("set_camera_follow", true)
	var cam_start: Vector2 = _controller.call("camera_position")
	var people_start: Array = _controller.call("colonist_positions")
	await _hold_key(KEY_D, 10)
	var cam_after_d: Vector2 = _controller.call("camera_position")
	var people_after_d: Array = _controller.call("colonist_positions")
	_check("camera_wasd_moves_view", cam_after_d.x - cam_start.x > 1.0, "dx=%f" % (cam_after_d.x - cam_start.x))
	_check("camera_wasd_not_colonist", (people_start[0] as Vector2).distance_to(people_after_d[0] as Vector2) < 0.001
		and (people_start[1] as Vector2).distance_to(people_after_d[1] as Vector2) < 0.001, "colonists unchanged")
	_check("camera_wasd_clears_follow", not bool(_controller.call("camera_follow_enabled")), "follow off")

	await _hold_key(KEY_DOWN, 10)
	var cam_after_down: Vector2 = _controller.call("camera_position")
	_check("camera_arrows_move_view", cam_after_down.y - cam_after_d.y > 1.0, "dy=%f" % (cam_after_down.y - cam_after_d.y))

	var zoom_before: float = float(_controller.call("camera_zoom"))
	await _send_mouse_button(MOUSE_BUTTON_WHEEL_UP, get_viewport().get_visible_rect().size * 0.5, true)
	var zoom_after: float = float(_controller.call("camera_zoom"))
	_check("camera_wheel_zoom", zoom_after > zoom_before, "%f -> %f" % [zoom_before, zoom_after])

	_controller.call("set_camera_follow", true)
	var drag_before: Vector2 = _controller.call("camera_position")
	var centre: Vector2 = get_viewport().get_visible_rect().size * 0.5
	await _send_mouse_button(MOUSE_BUTTON_MIDDLE, centre, true)
	await _send_mouse_motion(centre + Vector2(48, 12), Vector2(48, 12))
	await _send_mouse_button(MOUSE_BUTTON_MIDDLE, centre + Vector2(48, 12), false)
	var drag_after: Vector2 = _controller.call("camera_position")
	_check("camera_middle_drag", drag_before.distance_to(drag_after) > 1.0, "delta=%f" % drag_before.distance_to(drag_after))
	_check("camera_drag_clears_follow", not bool(_controller.call("camera_follow_enabled")), "follow off")

	_controller.call("select_colonist", 1)
	_controller.call("pan_camera", Vector2(200.0, 0.0))
	await _send_key(KEY_F)
	var c1_pos: Vector2 = (_controller.call("colonist_positions") as Array)[1]
	_check("camera_f_refocus", _controller.call("camera_position").distance_to(c1_pos) < 1.0, str(_controller.call("camera_position")))
	_check("camera_f_does_not_follow", not bool(_controller.call("camera_follow_enabled")), "one-shot only")

	# Left click selects a colonist by world position, not by child index.
	_controller.call("select_colonist", 0)
	_controller.call("focus_selected")
	_controller.call("select_colonist", 1)
	var c0_pos: Vector2 = (_controller.call("colonist_positions") as Array)[0]
	await _send_mouse_button(MOUSE_BUTTON_LEFT, _world_to_screen(c0_pos), true)
	_check("select_left_click", str(_controller.call("selected_colonist_id")) == C0_ID, str(_controller.call("selected_colonist_id")))

	# Right click keeps the existing context behaviour: plain ground moves, a
	# visible vein mines. Neither one grants the order to autonomous work.
	await _send_mouse_button(MOUSE_BUTTON_RIGHT, _world_to_screen(ExplorationScript.tile_center_world(Vector2i(4, 6))), true)
	var moved: Dictionary = _colonist_raw(0)
	_check("right_click_move", bool(moved.get("has_move_target", false)) and str(_controller.call("colonist_work_kind", 0)) == "", str(moved))
	_check("right_click_ore_visible", int(_controller.call("tile_state", ORE_A)) == ExplorationScript.VISIBLE, "tile=%d" % int(_controller.call("tile_state", ORE_A)))
	await _send_mouse_button(MOUSE_BUTTON_RIGHT, _world_to_screen(ExplorationScript.tile_center_world(ORE_A)), true)
	var kind: String = str(_controller.call("colonist_work_kind", 0))
	var mined_manual: Dictionary = _colonist_raw(0)
	_check("right_click_mine", kind == "mine" and not bool(mined_manual.get("auto_mining", true)), "kind=%s auto=%s" % [kind, str(mined_manual)])

	# The panel is a normal CanvasLayer control, visible without the debug HUD.
	var hud: Object = get_parent().get_node_or_null("HUD")
	await _wait_frames(2)
	if hud != null and hud.has_method("work_panel_snapshot"):
		var snapshot: Dictionary = hud.call("work_panel_snapshot")
		_check("work_panel_visible", bool(snapshot.get("visible", false)), str(snapshot))
		var buttons: Array = snapshot.get("buttons", [])
		_check("work_panel_rows", buttons.size() == 2 and str(buttons[0]).contains(C0_ID) and str(buttons[1]).contains(C1_ID), str(buttons))
		hud.call("cycle_work_priority", C0_ID)
		_check("work_panel_cycles_priority", int(_controller.call("work_priority", C0_ID, JOB_MINING)) == 1,
			"priority=%d" % int(_controller.call("work_priority", C0_ID, JOB_MINING)))
		for i in 3:
			hud.call("cycle_work_priority", C0_ID)
		_check("work_panel_cycles_back_to_off", int(_controller.call("work_priority", C0_ID, JOB_MINING)) == 0, "off")
		_controller.call("set_work_priority", C0_ID, JOB_MINING, 2)
		_check("work_panel_priority_enables_worker", bool(_controller.call("auto_mine_enabled", 0))
			and int(_controller.call("work_priority", C0_ID, JOB_MINING)) == 2, "priority 2")
		await _shot("04_work_panel")
		_controller.call("set_work_priority", C0_ID, JOB_MINING, 0)
	else:
		_check("work_panel_visible", false, "HUD missing")
		_check("work_panel_rows", false, "HUD missing")

	await _reset_world()


func _hold_key(keycode: int, frames: int) -> void:
	var press: InputEventKey = InputEventKey.new()
	press.keycode = keycode
	press.pressed = true
	Input.parse_input_event(press)
	await _wait_frames(frames)
	var release: InputEventKey = InputEventKey.new()
	release.keycode = keycode
	release.pressed = false
	Input.parse_input_event(release)
	await _wait_frames(1)


func _send_key(keycode: int) -> void:
	var press: InputEventKey = InputEventKey.new()
	press.keycode = keycode
	press.pressed = true
	Input.parse_input_event(press)
	await _wait_frames(2)
	var release: InputEventKey = InputEventKey.new()
	release.keycode = keycode
	release.pressed = false
	Input.parse_input_event(release)
	await _wait_frames(1)


func _send_mouse_button(button: int, pos: Vector2, pressed: bool) -> void:
	var event: InputEventMouseButton = InputEventMouseButton.new()
	event.button_index = button
	event.position = pos
	event.global_position = pos
	event.pressed = pressed
	_controller.call("debug_inject_input", event)
	await _wait_frames(2)


func _send_mouse_motion(pos: Vector2, relative: Vector2) -> void:
	var event: InputEventMouseMotion = InputEventMouseMotion.new()
	event.position = pos
	event.global_position = pos
	event.relative = relative
	_controller.call("debug_inject_input", event)
	await _wait_frames(2)


func _world_to_screen(world_pos: Vector2) -> Vector2:
	return get_viewport().get_canvas_transform() * world_pos


func _run_hidden_checks() -> void:
	# HIDDEN has real ore in an active chunk but is not in exploration memory.
	# The other veins are emptied so "no target" is unambiguous.
	_set_ore(ORE_A, SurfaceOreScript.ORE_NONE, 0)
	_set_ore(ORE_B, SurfaceOreScript.ORE_NONE, 0)
	# ORE_STALE stays live but is remembered as empty and is now out of vision.
	_controller.call("debug_replace_exploration", [cell(ORE_STALE, 0, 0)])
	_check("stale_memory_is_explored", int(_controller.call("tile_state", ORE_STALE)) == ExplorationScript.EXPLORED, "state=%d" % int(_controller.call("tile_state", ORE_STALE)))
	_check("stale_memory_live_ore_exists", live_remaining(ORE_STALE) == 2, "remaining=%d" % live_remaining(ORE_STALE))
	await _wait_frames(2)
	_check("hidden_unexplored", int(_controller.call("tile_state", ORE_HIDDEN)) == ExplorationScript.UNEXPLORED, "state=%d" % int(_controller.call("tile_state", ORE_HIDDEN)))
	_check("hidden_live_ore_exists", live_remaining(ORE_HIDDEN) == 2, "remaining=%d" % live_remaining(ORE_HIDDEN))
	_check("hidden_enable", bool(_controller.call("set_auto_mine", 0, true)), "enabled")
	var before: Vector2 = (_controller.call("colonist_positions") as Array)[0]
	await _wait_frames(60)
	var after: Vector2 = (_controller.call("colonist_positions") as Array)[0]
	var summary: Dictionary = _controller.call("auto_work_summary")
	_check("hidden_not_selected", not bool((summary["0"] as Dictionary).get("has_target", false)), str(summary))
	_check("stale_memory_not_selected", not bool((summary["0"] as Dictionary).get("has_target", false)), str(summary))
	_check("hidden_no_wander", before.distance_to(after) < 0.001, "pos=%s" % str(after))
	_check("hidden_still_unknown", int(_controller.call("tile_state", ORE_HIDDEN)) == ExplorationScript.UNEXPLORED, "fog not leaked")
	_controller.call("set_auto_mine", 0, false)


func _run_mining_checks() -> void:
	await _reset_world()
	_check("mine_setup", live_remaining(ORE_A) == 2 and live_remaining(ORE_B) == 2, "A=%d B=%d" % [live_remaining(ORE_A), live_remaining(ORE_B)])
	_check("mine_enable", bool(_controller.call("set_auto_mine", 0, true)), "c0 on")
	var found: bool = await _wait_until(func():
		var s: Dictionary = _controller.call("auto_work_summary")
		var e: Dictionary = s["0"]
		return bool(e.get("auto", false)) and (e.get("tile") as Array) == [ORE_A.x, ORE_A.y], 300)
	var summary: Dictionary = _controller.call("auto_work_summary")
	_check("mine_autonomous_target_found", found, str(summary))
	_check("mine_claim_registered", int(_controller.call("mining_claim_owner", ORE_A)) == 0, "owner=%d" % int(_controller.call("mining_claim_owner", ORE_A)))
	_check("mine_walked_to_approach", (await _wait_until(func():
		var c0: Dictionary = (_controller.call("colonist_work_state", 0) as Dictionary)
		return bool(c0.get("working", false)), 300)), "arrived and working")
	await _shot("01_auto_mining_started")
	var mined: bool = await _wait_until(func(): return live_remaining(ORE_A) < 2, 400)
	_check("mine_ore_removed", mined, "A remaining=%d" % live_remaining(ORE_A))
	var remembered: Dictionary = _controller.call("debug_remembered_ore", ORE_A)
	_check("mine_memory_refreshed", int(remembered.get("ore_remaining", 99)) < 2, str(remembered))

	# A holds one unit, B holds two: exhausting A must hand the worker to B.
	_set_ore(ORE_A, SurfaceOreScript.ORE_IRON, 1)
	_set_ore(ORE_B, SurfaceOreScript.ORE_COPPER, 2)
	_controller.call("debug_replace_exploration", [cell(ORE_A, 1, 1), cell(ORE_B, 2, 2)])
	var depleted: bool = await _wait_until(func(): return live_remaining(ORE_A) == 0, 400)
	_check("mine_depleted_to_zero", depleted, "A remaining=%d" % live_remaining(ORE_A))
	var switched: bool = await _wait_until(func():
		var s: Dictionary = _controller.call("auto_work_summary")
		var e: Dictionary = s["0"]
		return bool(e.get("auto", false)) and (e.get("tile") as Array) == [ORE_B.x, ORE_B.y], 400)
	_check("mine_reselect_after_depletion", switched, str(_controller.call("auto_work_summary")))
	_check("mine_old_claim_released", int(_controller.call("mining_claim_owner", ORE_A)) == -1, "owner=%d" % int(_controller.call("mining_claim_owner", ORE_A)))
	_check("mine_new_claim_registered", int(_controller.call("mining_claim_owner", ORE_B)) == 0, "owner=%d" % int(_controller.call("mining_claim_owner", ORE_B)))
	await _shot("02_reselected_vein")

	# No usable target: both veins are exhausted, so the worker must stand still.
	_set_ore(ORE_A, SurfaceOreScript.ORE_NONE, 0)
	_set_ore(ORE_B, SurfaceOreScript.ORE_NONE, 0)
	_controller.call("set_auto_mine", 0, false)
	await _wait_frames(3)
	_controller.call("set_auto_mine", 0, true)
	var idle_start: Vector2 = (_controller.call("colonist_positions") as Array)[0]
	await _wait_frames(60)
	var idle_end: Vector2 = (_controller.call("colonist_positions") as Array)[0]
	var idle_state: Dictionary = _controller.call("colonist_work_state", 0)
	_check("mine_no_target_idle", not bool(idle_state.get("has_target", false)) and idle_start.distance_to(idle_end) < 0.001, "delta=%f" % idle_start.distance_to(idle_end))
	_controller.call("set_auto_mine", 0, false)


func _run_exclusivity_checks() -> void:
	await _reset_world()
	_controller.call("set_auto_mine", 0, true)
	_controller.call("set_auto_mine", 1, true)
	var both: bool = await _wait_until(func(): return int(_controller.call("mining_claim_count")) >= 2, 300)
	_check("claim_two_workers", both, "claims=%d" % int(_controller.call("mining_claim_count")))
	var a_owner: int = int(_controller.call("mining_claim_owner", ORE_A))
	var b_owner: int = int(_controller.call("mining_claim_owner", ORE_B))
	_check("claim_distinct_tiles", a_owner != -1 and b_owner != -1 and a_owner != b_owner, "A=%d B=%d" % [a_owner, b_owner])
	_check("claim_no_duplicate", int(_controller.call("mining_claim_count")) == 2, "claims=%d" % int(_controller.call("mining_claim_count")))

	# Only one vein left: the second colonist must stay idle, not follow.
	_controller.call("set_auto_mine", 0, false)
	_controller.call("set_auto_mine", 1, false)
	await _wait_frames(3)
	_set_ore(ORE_A, SurfaceOreScript.ORE_NONE, 0)
	# Large remaining count: the assertion is about exclusivity, so the vein
	# must not run out while the two workers are being observed.
	_set_ore(ORE_B, SurfaceOreScript.ORE_COPPER, 100)
	_controller.call("debug_replace_exploration", [cell(ORE_A, 0, 0), cell(ORE_B, 2, 100)])
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(C0_HOME))
	_controller.call("teleport_colonist", 1, ExplorationScript.tile_center_world(C1_HOME))
	await _wait_frames(3)
	_controller.call("set_auto_mine", 0, true)
	_controller.call("set_auto_mine", 1, true)
	await _wait_frames(80)
	var c0: Dictionary = (_controller.call("colonist_work_state", 0) as Dictionary)
	var c1: Dictionary = (_controller.call("colonist_work_state", 1) as Dictionary)
	var owners: Array = [int(_controller.call("mining_claim_owner", ORE_A)), int(_controller.call("mining_claim_owner", ORE_B))]
	_check("claim_single_target_only_one_worker", int(bool(c0.get("has_target", false))) + int(bool(c1.get("has_target", false))) <= 1, "c0=%s c1=%s" % [str(c0), str(c1)])
	var diag: Dictionary = {
		"owners": owners,
		"live_b": live_remaining(ORE_B),
		"memory_b": _controller.call("debug_remembered_ore", ORE_B),
		"tile_b": int(_controller.call("tile_state", ORE_B)),
		"raw0": _colonist_raw(0), "raw1": _colonist_raw(1),
		"summary": _controller.call("auto_work_summary"),
	}
	_check("claim_single_target_owner_valid", owners[1] == 0 or owners[1] == 1, str(diag))
	_check("claim_single_target_count", int(_controller.call("mining_claim_count")) <= 1, "claims=%d" % int(_controller.call("mining_claim_count")))
	_controller.call("set_auto_mine", 0, false)
	_controller.call("set_auto_mine", 1, false)


func _run_manual_checks() -> void:
	await _reset_world()
	_controller.call("set_auto_mine", 0, true)
	var claimed: bool = await _wait_until(func(): return int(_controller.call("mining_claim_owner", ORE_A)) == 0, 300)
	_check("manual_setup_auto_claim", claimed, "owner=%d" % int(_controller.call("mining_claim_owner", ORE_A)))
	_controller.call("select_colonist", 0)
	var order: bool = bool(_controller.call("command_selected_mine", ORE_B))
	var kind: String = str(_controller.call("colonist_work_kind", 0))
	var auto_flag: bool = bool((_colonist_raw(0)).get("auto_mining", true))
	_check("manual_mine_overrides_auto", order and kind == "mine" and not auto_flag, "order=%s kind=%s auto=%s" % [str(order), kind, str(auto_flag)])
	await _wait_frames(2)
	_check("manual_mine_drops_claim", int(_controller.call("mining_claim_owner", ORE_A)) == -1, "owner=%d" % int(_controller.call("mining_claim_owner", ORE_A)))
	_controller.call("set_auto_mine", 0, false)
	var move_ok: bool = bool(_controller.call("command_selected_move", ExplorationScript.tile_center_world(Vector2i(12, 6))))
	var moving: Dictionary = _controller.call("colonist_work_state", 0)
	_check("manual_move_preserved", move_ok and not bool(moving.get("has_target", false)), str(moving))


func _colonist_raw(index: int) -> Dictionary:
	var root: Node = get_parent().get_node_or_null("Colonists")
	if root == null:
		return {}
	var c: Node = root.get_child(index)
	if c == null or not (c as Object).has_method("is_working"):
		return {}
	return {
		"auto_mining": bool(c.get("auto_mining")),
		"has_work_target": bool(c.get("has_work_target")),
		"has_move_target": bool(c.get("has_move_target")),
	}


func _run_persistence_checks() -> void:
	# Bind the test slot first: saving to a *different* slot deliberately adopts
	# that target slot's own settings instead of carrying the live ones over.
	_check("persistence_slot_bound", bool(_controller.call("start_new_world", SLOT)), "new world")
	_controller.call("set_work_priority", C0_ID, JOB_MINING, 2)
	_controller.call("set_work_priority", C1_ID, JOB_MINING, 0)
	var saved: bool = bool(_controller.call("save_slot", SLOT))
	_check("save_written", saved and bool(_controller.call("last_save_ok")), str(_controller.call("last_save_error")))
	var raw: Dictionary = _read_raw_slot(SLOT)
	var work: Dictionary = raw.get("work_settings", {}) as Dictionary
	var rows: Dictionary = work.get("priorities", {}) as Dictionary
	_check("save_contains_work_settings", int(work.get("version", -1)) == 2
		and int((rows.get(C0_ID, {}) as Dictionary).get(JOB_MINING, -1)) == 2
		and not rows.has(C1_ID), str(work))
	var loaded: Dictionary = _controller.call("load_slot", SLOT)
	_check("load_accepts_own_save", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	_check("load_restores_priority", int(_controller.call("work_priority", C0_ID, JOB_MINING)) == 2
		and int(_controller.call("work_priority", C1_ID, JOB_MINING)) == 0, "c-01=2 c-02=0")

	# Reversing the scene order must not move the priority to another colonist.
	_controller.call("debug_reverse_colonist_order")
	_check("reorder_swaps_indices", str(_controller.call("colonist_stable_id", 0)) == C1_ID
		and str(_controller.call("colonist_stable_id", 1)) == C0_ID, "reversed ids")
	var reloaded: Dictionary = _controller.call("load_slot", SLOT)
	_check("reorder_load_ok", bool(reloaded.get("ok", false)), str(reloaded.get("error", "")))
	_check("priority_follows_stable_id", int(_controller.call("work_priority", C0_ID, JOB_MINING)) == 2
		and int(_controller.call("work_priority", str(_controller.call("colonist_stable_id", 1)), JOB_MINING)) == 2
		and int(_controller.call("work_priority", C1_ID, JOB_MINING)) == 0, "c-01 still at index 1")
	_controller.call("debug_reverse_colonist_order")

	# A pre-MVP-03 v3 save has no field at all: every job defaults off.
	var legacy: Dictionary = raw.duplicate(true)
	legacy.erase("work_settings")
	_check("legacy_raw_written", _write_raw_slot(SLOT, legacy), "field removed")
	var legacy_result: Dictionary = _controller.call("load_slot", SLOT)
	_check("legacy_load_ok", bool(legacy_result.get("ok", false)), str(legacy_result.get("error", "")))
	_check("legacy_priorities_off", int(_controller.call("work_priority", C0_ID, JOB_MINING)) == 0
		and int(_controller.call("work_priority", C1_ID, JOB_MINING)) == 0, "default off")

	# A v1 index payload from the earlier build migrates once, by stable id.
	var indexed: Dictionary = raw.duplicate(true)
	indexed["work_settings"] = {"version": 1, "auto_mine": [1]}
	_check("indexed_raw_written", _write_raw_slot(SLOT, indexed), "v1 payload")
	var indexed_result: Dictionary = _controller.call("load_slot", SLOT)
	_check("indexed_load_ok", bool(indexed_result.get("ok", false)), str(indexed_result.get("error", "")))
	var indexed_diag: Dictionary = {
		"c0": int(_controller.call("work_priority", C0_ID, JOB_MINING)),
		"c1": int(_controller.call("work_priority", C1_ID, JOB_MINING)),
		"ids": _controller.call("work_colonist_ids"),
		"summary": _controller.call("auto_work_summary"),
		"raw": (_read_raw_slot(SLOT)).get("work_settings", {}),
	}
	_check("indexed_migrates_to_id", int(indexed_diag["c1"]) == 1 and int(indexed_diag["c0"]) == 0, str(indexed_diag))


func _run_rejection_checks() -> void:
	var raw: Dictionary = _read_raw_slot(SLOT)
	var bad: Dictionary = raw.duplicate(true)
	bad["work_settings"] = {"version": 2, "jobs": [JOB_MINING], "priorities": {C0_ID: {JOB_MINING: 99}}}
	_check("bad_raw_written", _write_raw_slot(SLOT, bad), "priority out of range")
	var session: Object = WorldSaveScript.new(SLOT)
	var result: Dictionary = session.call("load_world")
	_check("bad_save_rejected", not bool(result.get("ok", false)), str(result.get("error", "")))
	_check("bad_save_error_specific", str(result.get("error", "")).contains("priority"), str(result.get("error", "")))
	# The refused file itself is untouched.
	_check("bad_save_not_rewritten", _read_raw_slot(SLOT).get("work_settings", null) is Dictionary, "file intact")


# ---------------------------------------------------------- process restart

func _run_prepare() -> void:
	_clear_slot(RESTART_SLOT)
	var ready: bool = await _wait_until(func():
		var s: Dictionary = _controller.call("get_streamer_stats")
		return int(s.get("active_chunks", 0)) >= 9 and int(s.get("pending_chunks", -1)) == 0, 1200)
	_check("prepare_chunks", ready, "active")
	_check("prepare_slot_bound", bool(_controller.call("start_new_world", RESTART_SLOT)), "new world")
	_controller.call("set_colonist_speed", 0, MOVE_SPEED)
	_controller.call("set_colonist_work_period", 0, WORK_PERIOD)
	await _reset_world()
	_controller.call("set_work_priority", C0_ID, JOB_MINING, 2)
	_controller.call("set_work_priority", C1_ID, JOB_MINING, 0)
	var mined: bool = await _wait_until(func(): return live_remaining(ORE_A) < 2, 500)
	_check("prepare_ore_mined", mined, "A=%d" % live_remaining(ORE_A))
	var saved: bool = bool(_controller.call("save_slot", RESTART_SLOT))
	_check("prepare_saved", saved, str(_controller.call("last_save_error")))
	_expected = {
		"remaining": live_remaining(ORE_A),
		"priority": int(_controller.call("work_priority", C0_ID, JOB_MINING)),
		"enabled": (_controller.call("auto_work_summary") as Dictionary)["0"].get("enabled", false),
	}
	_report["expected"] = _expected
	_report["ok"] = _all_checks_ok()
	_write_report(PREPARE_REPORT_PATH)
	_write_expected(_expected)
	_print_summary("MVP03_PREPARE")
	get_tree().quit()


func _run_verify() -> void:
	var chunk_ready: bool = await _wait_until(func(): return bool(_controller.call("chunk_active", Vector2i.ZERO)), 600)
	_check("verify_chunk_loaded", chunk_ready, "chunk (0,0)")
	_check("verify_world_started", not bool(_controller.call("load_failed")), str(_controller.call("load_failed_error")))
	_check("verify_slot_bound", str(_controller.call("session_slot")) == RESTART_SLOT, str(_controller.call("session_slot")))
	_check("verify_priority_restored", int(_controller.call("work_priority", C0_ID, JOB_MINING)) == 2
		and int(_controller.call("work_priority", C1_ID, JOB_MINING)) == 0, "c-01=2, c-02=0")
	var expected_remaining: int = int((_read_json(EXPECTED_PATH)).get("remaining", -1))
	_check("verify_ore_restored", live_remaining(ORE_A) == expected_remaining and expected_remaining < 2, "A=%d expected=%d" % [live_remaining(ORE_A), expected_remaining])
	_check("verify_no_work_after_load", not bool((_controller.call("colonist_work_state", 0) as Dictionary).get("has_target", false)), "idle")
	var work: Dictionary = (_read_raw_slot(RESTART_SLOT)).get("work_settings", {}) as Dictionary
	var rows: Dictionary = work.get("priorities", {}) as Dictionary
	_check("verify_work_payload", int(work.get("version", -1)) == 2
		and int((rows.get(C0_ID, {}) as Dictionary).get(JOB_MINING, -1)) == 2
		and int((_read_json(EXPECTED_PATH)).get("priority", -1)) == 2, str(work))
	await _shot("03_after_restart")
	_report["ok"] = _all_checks_ok()
	_write_report(RESTART_REPORT_PATH)
	_print_summary("MVP03_VERIFY")
	get_tree().quit()


func _write_expected(data: Dictionary) -> void:
	var f: FileAccess = FileAccess.open(EXPECTED_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "  "))
		f.close()


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed as Dictionary if parsed is Dictionary else {}


# ------------------------------------------------------------- broken startup

func _prepare_broken_slot() -> void:
	_clear_slot(BROKEN_SLOT)
	# Build a legal save first through a throwaway session, then poison only
	# the new field so the rejection is attributable to MVP-03 validation.
	var progress: Dictionary = {}
	for tech_id in ["deep_drilling", "ground_penetrating_scanner"]:
		progress[str(tech_id)] = 0.0
	var base: Dictionary = {
		"format": "uf_world", "version": 3, "generator_version": 1,
		"surface_resource_generator_version": 1, "seed": 1337,
		"chunk_size": 32, "tile_size": 16, "ecs_backend": "vecs",
		"camera_chunk": [0, 0], "world_time": 0.0, "ecs_snapshot": {},
		"modified_chunks": [],
		"exploration": {"version": 2, "cells": []},
		"colony_state": {
			"schema_version": 1, "next_building_id": 1, "buildings": [],
			"underground_deposits": [],
			"research": {"unlocked": [], "progress": progress},
		},
		"work_settings": {"version": 2, "jobs": [JOB_MINING], "priorities": {C0_ID: {JOB_MINING: 64}}},
	}
	_write_raw_slot(BROKEN_SLOT, base)
	_broken_hash = _slot_hash(BROKEN_SLOT)
	var check_probe: Object = WorldSaveScript.new(BROKEN_SLOT)
	var result: Dictionary = check_probe.call("load_world")
	_report["broken_probe_ok"] = bool(result.get("ok", false))
	_report["broken_probe_error"] = str(result.get("error", ""))


func _run_broken_start() -> void:
	await _wait_frames(10)
	_check("broken_load_refused", bool(_controller.call("load_failed")), str(_controller.call("load_failed_error")))
	_check("broken_error_specific", str(_controller.call("load_failed_error")).contains("work_settings"), str(_controller.call("load_failed_error")))
	_check("broken_no_session_saving", not bool(_controller.call("save_slot", BROKEN_SLOT)), "save blocked")
	_check("broken_file_not_overwritten", _slot_hash(BROKEN_SLOT) == _broken_hash, "hash stable")
	_check("broken_no_world_started", int((_controller.call("get_streamer_stats") as Dictionary).get("active_chunks", 0)) == 0, "no chunks")
	_report["ok"] = _all_checks_ok()
	_write_report(BROKEN_REPORT_PATH)
	_print_summary("MVP03_BROKEN")
	get_tree().quit()
