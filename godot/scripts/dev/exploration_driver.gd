extends Node

const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")

## MVP-01 automated evidence driver.
## Runs a deterministic script inside the real Godot scene, exercising:
## selection, movement, three fog states, union of two colonists, negative
## coords, cross-chunk, unload/reload persistence, save/load, legacy save.
## Writes user://mvp01_evidence_report.json and optional screenshots.

const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")

const REPORT_PATH: String = "user://mvp01_evidence_report.json"
const SAVE_SLOT: String = "mvp01_test"
const LEGACY_SLOT: String = "mvp01_legacy"

var _report: Dictionary = {"checks": {}, "ok": false, "engine": "", "timings": {}}
var _controller: Object = null
var _auto: bool = false
var _default_speed_only: bool = false
var _shot_prefix: String = ""


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg == "--uf-mvp-auto":
			_auto = true
		elif arg == "--uf-mvp-default-speed":
			_default_speed_only = true
		elif arg.begins_with("--uf-mvp-shot-prefix="):
			_shot_prefix = str(arg.substr(21))
	_controller = get_parent()
	_report["engine"] = Engine.get_version_info().get("string", "unknown")
	_report["os"] = OS.get_name()
	if _auto:
		call_deferred("_run_all")
	elif _default_speed_only:
		call_deferred("_run_default_speed_test")


func _check(name: String, ok: bool, detail: String = "") -> void:
	_report["checks"][name] = {"ok": ok, "detail": detail}


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


## Real movement through the colonist's command_move path (no teleport), so
## chunks stream in gradually instead of being restored in one frame.
func _command_move_colonist(index: int, target: Vector2, max_frames: int = 300, speed: float = -1.0) -> Vector2:
	var previous_speed: float = float(_controller.call("get_colonist_speed", index))
	if speed > 0.0:
		_controller.call("set_colonist_speed", index, speed)
	_controller.call("select_colonist", index)
	_controller.call("command_selected_move", target)
	for i in max_frames:
		await get_tree().process_frame
		var p: Vector2 = (_controller.call("colonist_positions")[index] as Vector2)
		if p.distance_to(target) <= 2.0:
			break
	if speed > 0.0:
		_controller.call("set_colonist_speed", index, previous_speed)
	return _controller.call("colonist_positions")[index] as Vector2


func _shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	var err: int = img.save_png(path)
	_report["checks"]["shot_%s" % tag] = {"ok": err == OK, "detail": path}


func _run_all() -> void:
	await _wait_frames(120) # let initial chunks stream in
	# Issue #25 made the colony camera independent. This suite was written when
	# the camera followed the selection and drives chunk cycling by walking a
	# colonist far away and back, so it explicitly keeps follow on. No assertion,
	# parameter or expected value changes: only the camera precondition the
	# evidence was recorded against.
	if _controller.has_method("set_camera_follow"):
		_controller.call("set_camera_follow", true)

	# --- Selection ---
	var c0: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	var selected_idx: int = _controller.call("select_colonist_nearest", c0)
	_check("left_click_select", selected_idx == 0, "selected=%d" % selected_idx)

	# --- Initial three states ---
	var center_tile: Vector2i = ExplorationScript.world_pos_to_tile(c0)
	var state_center: int = _controller.call("tile_state", center_tile)
	var far_tile: Vector2i = center_tile + Vector2i(40, 40)
	var state_far: int = _controller.call("tile_state", far_tile)
	_check("state_visible", state_center == ExplorationScript.VISIBLE, "center=%d" % state_center)
	_check("state_unexplored", state_far == ExplorationScript.UNEXPLORED, "far=%d" % state_far)
	await _wait_frames(3)
	await _shot("01_initial_three_states")

	# --- Movement to a new area (cross chunk + reveal) ---
	# SDD-09 conflict resolved: the old 1.5-chunk offset landed on ocean tile
	# (49,1). Ocean is now an explicit impassable target, so use the adjacent
	# walkable chunk-boundary tile (32,0) and keep the same cross-chunk coverage.
	var target: Vector2 = ExplorationScript.tile_center_world(Vector2i(32, 0))
	var cmd_ok: bool = bool(_controller.call("command_selected_move", target))
	_check("right_click_command_accepted", cmd_ok)
	# wait for arrival (speed raised via --uf-mvp-speed=... in automated runs)
	for i in 240:
		await get_tree().process_frame
		var pos: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
		if pos.distance_to(target) <= 2.0:
			break
	var pos_after: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	_check("right_click_move", pos_after.distance_to(c0) > 64.0, "from=%s to=%s" % [str(c0), str(pos_after)])
	var target_tile: Vector2i = ExplorationScript.world_pos_to_tile(pos_after)
	var state_target: int = _controller.call("tile_state", target_tile)
	_check("reveal_on_move", state_target == ExplorationScript.VISIBLE, "target=%d" % state_target)
	await _wait_frames(3)
	await _shot("02_after_move_revealed")

	# --- Explored-but-hidden: controlled short move keeps both colonists in the same chunk ---
	var c1_pos: Vector2 = (_controller.call("colonist_positions")[1] as Vector2)
	await _command_move_colonist(1, c1_pos + Vector2(0.0, float(ChunkCoordsScript.TILE_SIZE) * 12), 180)
	await _wait_frames(8)
	var state_old: int = _controller.call("tile_state", center_tile)
	_check("state_explored_dim", state_old == ExplorationScript.EXPLORED, "old=%d" % state_old)
	var kind_old: String = str(_controller.call("rendered_kind", center_tile))
	_check("explored_tile_rendered_dim", kind_old == "dim", "kind=%s" % kind_old)
	await _shot("03_explored_but_dim")

	# --- Union of two colonists: C1 returns; C0's original area becomes visible again ---
	await _command_move_colonist(1, c1_pos, 180)
	await _wait_frames(8)
	var state_union: int = _controller.call("tile_state", center_tile)
	_check("union_keeps_visible", state_union == ExplorationScript.VISIBLE, "union_tile=%d" % state_union)
	_check("union_multiple_colonists", int((_controller.call("get_fog_stats") as Dictionary).get("colonists", 0)) == 2, "colonists=2")

	# --- Negative coordinates + cross-chunk exploration (controlled movement) ---
	# Old (-600,-400) maps to ocean tile (-38,-25). Use the centre of the
	# walkable tile (-40,-25) already used by the recorded-tile assertions.
	var neg_pos: Vector2 = ExplorationScript.tile_center_world(Vector2i(-40, -25))
	await _command_move_colonist(1, neg_pos, 600, 480.0)
	await _wait_frames(30)
	var neg_tile: Vector2i = Vector2i(-40, -25)
	var neg_chunk: Vector2i = ChunkCoordsScript.world_to_chunk(neg_tile)
	var state_neg: int = _controller.call("tile_state", ExplorationScript.world_pos_to_tile(neg_pos))
	_check("negative_coords", neg_chunk.x < 0 and neg_chunk.y < 0, "chunk=%s" % str(neg_chunk))
	_check("negative_explored", state_neg == ExplorationScript.VISIBLE, "state=%d" % state_neg)
	await _wait_frames(3)
	await _shot("04_negative_coords")

	# --- Unload/reload persistence: one explicit tile, verified across chunk cycling ---
	var recorded_tile: Vector2i = neg_tile
	var recorded_chunk: Vector2i = neg_chunk
	var recorded_state: int = _controller.call("tile_state", recorded_tile)
	_check("unload_record_tile_valid", recorded_state == ExplorationScript.VISIBLE or recorded_state == ExplorationScript.EXPLORED, "tile=%s state=%d" % [str(recorded_tile), recorded_state])
	_check("unload_record_chunk_active_before", bool(_controller.call("chunk_active", recorded_chunk)), "chunk=%s" % str(recorded_chunk))
	var unloaded_before: int = int((_controller.call("get_streamer_stats") as Dictionary).get("unloaded", 0))
	# This section tests streaming independently of route acceptance. Keep the
	# earlier real-movement checks; deliberately move the camera and both
	# resident pins off-site rather than assume a far manual route succeeded.
	var previous_positions: Array = _controller.call("colonist_positions")
	var was_paused: bool = bool(_controller.call("is_simulation_paused"))
	_controller.call("set_simulation_paused", true)
	_controller.call("debug_reset_work_state")
	var offsite := neg_pos + Vector2(8 * ChunkCoordsScript.CHUNK_SIZE * ChunkCoordsScript.TILE_SIZE, 0.0)
	for actor_index in previous_positions.size():
		_controller.call("debug_move_colonist_keep_work", actor_index,
			offsite + Vector2(actor_index * ChunkCoordsScript.TILE_SIZE, 0.0))
	_controller.call("debug_move_camera", offsite)
	var unloaded_after := unloaded_before
	for _frame in 600:
		await _wait_frames(1)
		unloaded_after = int((_controller.call("get_streamer_stats") as Dictionary).get("unloaded", 0))
		if not bool(_controller.call("chunk_active", recorded_chunk)) and unloaded_after > unloaded_before:
			break
	_check("unload_chunk_left_active", not bool(_controller.call("chunk_active", recorded_chunk)), "chunk=%s" % str(recorded_chunk))
	_check("unload_count_increased", unloaded_after > unloaded_before, "before=%d after=%d" % [unloaded_before, unloaded_after])
	for actor_index in previous_positions.size():
		_controller.call("debug_move_colonist_keep_work", actor_index, previous_positions[actor_index])
	_controller.call("debug_move_camera", neg_pos)
	for _frame in 600:
		await _wait_frames(1)
		if bool(_controller.call("chunk_active", recorded_chunk)) \
				and str(_controller.call("rendered_kind", recorded_tile)) in ["normal", "dim"]:
			break
	_controller.call("set_camera_follow", true)
	_controller.call("set_simulation_paused", was_paused)
	_check("reload_chunk_active_again", bool(_controller.call("chunk_active", recorded_chunk)), "chunk=%s" % str(recorded_chunk))
	var reloaded_state: int = _controller.call("tile_state", recorded_tile)
	_check("unload_reload_keeps_exact_tile", reloaded_state == ExplorationScript.VISIBLE or reloaded_state == ExplorationScript.EXPLORED, "tile=%s state=%d" % [str(recorded_tile), reloaded_state])
	var reloaded_kind: String = str(_controller.call("rendered_kind", recorded_tile))
	_check("unload_reload_rendered_not_black", reloaded_kind == "normal" or reloaded_kind == "dim", "kind=%s" % reloaded_kind)

	# --- Save / load roundtrip ---
	# Stay on the slot this scene is already bound to: saving into a different slot
	# now switches worlds (slot isolation), so a roundtrip must target the current
	# slot instead of a fixed name.
	var run_slot: String = str(_controller.call("session_slot"))
	var saved: bool = bool(_controller.call("save_slot", run_slot))
	_check("save_world", saved)
	var loaded: Dictionary = _controller.call("load_slot", run_slot)
	_check("load_world", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	var loaded_expl: Dictionary = loaded.get("exploration", {})
	var loaded_tiles: int = (loaded_expl.get("cells", []) as Array).size()
	_check("save_contains_exploration", loaded_tiles > 0, "cells=%d" % loaded_tiles)
	# clear then restore
	var fresh: Object = ExplorationScript.new()
	fresh.call("deserialize", loaded_expl)
	var restored_nonzero: bool = int(fresh.call("cell_count")) == loaded_tiles
	_check("exploration_roundtrip", restored_nonzero, "restored=%d expected=%d" % [int(fresh.call("cell_count")), loaded_tiles])
	var applied: bool = bool(_controller.call("apply_exploration", loaded_expl))
	_check("apply_exploration", applied)

	# --- Restored fog must repaint the real TileMap, not only logic state ---
	# Slot adoption accepts the save before all actor positions and TileMap
	# paints are ready. Observe readiness rather than sampling a stale tile.
	for _frame in 600:
		if not bool(_controller.call("save_blocked")):
			break
		await _wait_frames(1)
	var restore_pos: Vector2 = (_controller.call("colonist_positions")[1] as Vector2)
	var restore_tile: Vector2i = ExplorationScript.world_pos_to_tile(restore_pos)
	for _frame in 600:
		if bool(_controller.call("chunk_active", ChunkCoordsScript.world_to_chunk(restore_tile))) \
				and str(_controller.call("rendered_kind", restore_tile)) == "normal":
			break
		await _wait_frames(1)
	var restore_state: int = _controller.call("tile_state", restore_tile)
	_check("restore_colonist_tile_visible", restore_state == ExplorationScript.VISIBLE, "state=%d" % restore_state)
	var restore_kind: String = str(_controller.call("rendered_kind", restore_tile))
	_check("restore_tile_rendered_normal", not bool(_controller.call("save_blocked")) \
		and bool(_controller.call("chunk_active", ChunkCoordsScript.world_to_chunk(restore_tile))) \
		and restore_kind == "normal", "kind=%s" % restore_kind)
	await _shot("06_restore_visible_normal")
	# This check is about the restored tile's fog repaint, not path acceptance.
	# Earlier assertions exercise real movement. Move every observer outside
	# the configured sight radius and keep the camera on the tested tile.
	var dim_was_paused: bool = bool(_controller.call("is_simulation_paused"))
	_controller.call("set_simulation_paused", true)
	_controller.call("debug_reset_work_state")
	_controller.call("debug_move_camera", restore_pos)
	var radius: int = int(_controller.get("fog").get("vision_radius"))
	var hidden_observers := (_controller.call("colonist_positions") as Array).size()
	for actor_index in hidden_observers:
		var away_tile := restore_tile + Vector2i(radius + 2 + actor_index, 0)
		_controller.call("debug_move_colonist_keep_work", actor_index, ExplorationScript.tile_center_world(away_tile))
	for _frame in 600:
		if int(_controller.call("tile_state", restore_tile)) == ExplorationScript.EXPLORED \
				and str(_controller.call("rendered_kind", restore_tile)) == "dim":
			break
		await _wait_frames(1)
	_controller.call("set_simulation_paused", dim_was_paused)
	var dim_state: int = _controller.call("tile_state", restore_tile)
	_check("restore_tile_explored_after_leave", dim_state == ExplorationScript.EXPLORED, "state=%d" % dim_state)
	var dim_kind: String = str(_controller.call("rendered_kind", restore_tile))
	_check("restore_tile_rendered_dim_after_leave", dim_kind == "dim", "kind=%s" % dim_kind)
	await _shot("07_restore_dim_after_leave")

	# --- Legacy save compatibility (no exploration field) ---
	var legacy_ok: bool = _write_legacy_save()
	_check("legacy_save_written", legacy_ok)
	var legacy_loaded: Dictionary = _controller.call("load_slot", LEGACY_SLOT)
	_check("legacy_save_loads", bool(legacy_loaded.get("ok", false)), str(legacy_loaded.get("error", "")))
	_check("legacy_exploration_default", bool(legacy_loaded.get("legacy_exploration", false)), "legacy flag")
	await _shot("05_after_save_restore")

	_report["ok"] = _all_checks_ok()
	var f: FileAccess = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()
	var summary: String = ""
	for k in _report["checks"].keys():
		var c: Dictionary = _report["checks"][k]
		summary += ("[PASS] " if bool(c.get("ok", false)) else "[FAIL] ") + str(k) + " " + str(c.get("detail", "")) + "\n"
	print("[MVP01_EVIDENCE]\n" + summary)
	var total: int = (_report["checks"] as Dictionary).size()
	var passed: int = 0
	for check_v in (_report["checks"] as Dictionary).values():
		if bool((check_v as Dictionary).get("ok", false)):
			passed += 1
	var failed: int = total - passed
	print("[MVP01_RESULT] ok=%s checks=%d" % [str(_report["ok"]), total])
	print("[MVP01_REPORT] " + REPORT_PATH)
	var exit_code: int = RegressionResultScript.finish(total, passed, failed, bool(_report["ok"]))
	get_tree().quit(exit_code)


func _write_legacy_save() -> bool:
	# A phase-1 format save: has no "exploration" key.
	var dir_ok: bool = DirAccess.make_dir_recursive_absolute("user://saves/%s" % LEGACY_SLOT) == OK
	if not dir_ok:
		return false
	var data: Dictionary = {
		"format": "uf_world",
		"version": 1,
		"generator_version": 1,
		"seed": 20261130,
		"chunk_size": 32,
		"tile_size": 16,
		"ecs_backend": "native",
		"camera_chunk": [0, 0],
		"world_time": 0.0,
		"ecs_snapshot": {},
		"modified_chunks": [],
	}
	var f: FileAccess = FileAccess.open("user://saves/%s/world.json" % LEGACY_SLOT, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return true


## Independent real-run proof of the spec default speed (96 px/s).
## Deliberately runs without --uf-mvp-speed and without calling any speed helper.
func _run_default_speed_test() -> void:
	const SPEED_REPORT_PATH: String = "user://mvp01_default_speed_report.json"
	var report: Dictionary = {
		"checks": {}, "ok": false, "engine": _report["engine"], "os": OS.get_name(),
		"expected_speed": 96.0, "samples": []
	}
	var speed: float = float(_controller.call("get_colonist_speed", 0))
	var has_override: bool = false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-mvp-speed="):
			has_override = true
	report["speed"] = speed
	report["speed_override_present"] = has_override
	report["checks"]["default_speed_is_96"] = {
		"ok": absf(speed - 96.0) < 0.001 and not has_override,
		"detail": "speed=%f override=%s" % [speed, str(has_override)],
	}

	await _wait_frames(120)
	var start: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	var target: Vector2 = start + Vector2(96.0, 0.0)
	var target_tile: Vector2i = ExplorationScript.world_pos_to_tile(target)
	report["start"] = [start.x, start.y]
	report["target"] = [target.x, target.y]
	report["target_tile"] = [target_tile.x, target_tile.y]

	_controller.call("select_colonist", 0)
	var accepted: bool = bool(_controller.call("command_selected_move", target))
	report["checks"]["command_accepted"] = {"ok": accepted, "detail": str(accepted)}

	var start_ms: int = Time.get_ticks_msec()
	var arrived: bool = false
	var moving_frames: int = 0
	var max_camera_gap: float = 0.0
	var last_pos: Vector2 = start
	while Time.get_ticks_msec() - start_ms < 6000:
		await get_tree().process_frame
		var pos: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
		var cam: Vector2 = _controller.call("camera_position")
		max_camera_gap = maxf(max_camera_gap, cam.distance_to(pos))
		if pos.distance_to(last_pos) > 0.01:
			moving_frames += 1
		if moving_frames <= 5 or moving_frames % 10 == 0:
			(report["samples"] as Array).append({
				"elapsed_ms": Time.get_ticks_msec() - start_ms,
				"pos": [pos.x, pos.y], "cam": [cam.x, cam.y],
			})
		last_pos = pos
		if pos.distance_to(target) <= 2.0:
			arrived = true
			break

	var elapsed_ms: int = Time.get_ticks_msec() - start_ms
	var end: Vector2 = (_controller.call("colonist_positions")[0] as Vector2)
	var avg_speed: float = 0.0
	if elapsed_ms > 0:
		avg_speed = start.distance_to(end) / (float(elapsed_ms) / 1000.0)
	var end_state: int = int(_controller.call("tile_state", target_tile))
	report["end"] = [end.x, end.y]
	report["elapsed_ms"] = elapsed_ms
	report["moving_frames"] = moving_frames
	report["avg_speed"] = avg_speed
	report["max_camera_gap"] = max_camera_gap

	report["checks"]["started_moving"] = {"ok": moving_frames >= 3, "detail": "moving_frames=%d" % moving_frames}
	report["checks"]["arrived_at_target"] = {"ok": arrived, "detail": "end=%s target=%s" % [str(end), str(target)]}
	report["checks"]["camera_follows"] = {"ok": max_camera_gap <= 2.0, "detail": "max_gap=%f" % max_camera_gap}
	report["checks"]["fog_refreshed"] = {"ok": end_state == ExplorationScript.VISIBLE, "detail": "tile=%s state=%d" % [str(target_tile), end_state]}
	report["checks"]["speed_in_default_range"] = {"ok": avg_speed >= 40.0 and avg_speed <= 220.0, "detail": "avg=%f" % avg_speed}

	var all_ok: bool = true
	for k in (report["checks"] as Dictionary).keys():
		if not bool((report["checks"] as Dictionary)[k].get("ok", false)):
			all_ok = false
	report["ok"] = all_ok

	var f: FileAccess = FileAccess.open(SPEED_REPORT_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, "  "))
		f.close()

	var summary: String = ""
	for k in (report["checks"] as Dictionary).keys():
		var c: Dictionary = (report["checks"] as Dictionary)[k]
		summary += ("[PASS] " if bool(c.get("ok", false)) else "[FAIL] ") + str(k) + " " + str(c.get("detail", "")) + "\n"
	print("[DEFAULT_SPEED_CHECK]\n" + summary)
	print("[DEFAULT_SPEED_RESULT] ok=%s speed=%f start=%s end=%s elapsed_ms=%d moving_frames=%d avg=%f" % [
		str(all_ok), speed, str(start), str(end), elapsed_ms, moving_frames, avg_speed,
	])
	print("[DEFAULT_SPEED_REPORT] " + SPEED_REPORT_PATH)
	var passed: int = 0
	for check_v in (report["checks"] as Dictionary).values():
		if bool((check_v as Dictionary).get("ok", false)):
			passed += 1
	var total: int = (report["checks"] as Dictionary).size()
	var exit_code: int = RegressionResultScript.finish(total, passed, total - passed, all_ok)
	get_tree().quit(exit_code)


func _all_checks_ok() -> bool:
	for k in _report["checks"].keys():
		if not bool((_report["checks"][k] as Dictionary).get("ok", false)):
			return false
	return true
