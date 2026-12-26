extends Node

## Real-run regression for the ChunkStreamer per-frame TileMap budget.
## Drives the actual ChunkStreamer + ChunkView with camera moves that trigger
## ordinary, fast, diagonal, multi-chunk and simultaneous load/erase events.
## Counts chunk apply + chunk erase operations together on every frame.
##
## SCOPE: only TileMap writes issued by ChunkStreamer for chunk apply
## (generated / cached / disk) and chunk erase (unload) are covered. Both kinds
## share one FIFO queue and one 1024 ops/frame budget.
## NOT COVERED: ChunkView.refresh_tiles() writes issued by FogController for fog
## repaint. This scene does not instantiate FogController, so this report must
## not be read as a global cap on every TileMap write in the game.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")

const REPORT_PATH: String = "user://tile_budget_report.json"
const BUDGET: int = 1024

var _report: Dictionary = {"checks": {}, "ok": false, "engine": "", "scenarios": []}
var _streamer: Object = null
var _camera: Camera2D = null
var _view: Object = null


func _ready() -> void:
	_report["engine"] = Engine.get_version_info().get("string", "unknown")
	_report["budget_scope"] = "ChunkStreamer chunk apply + chunk erase only (1024 ops/frame). ChunkView.refresh_tiles() fog repaint from FogController is NOT covered: this scene has no FogController."
	_report["overlay_scope"] = "Optional tree/fauna views: deltas between scenario snapshots (not frame counts); null when unavailable or no usable previous snapshot. This terrain-only scene does not attach either view."
	_streamer = get_parent().get_node_or_null("ChunkStreamer")
	_camera = get_parent().get_node_or_null("Camera2D") as Camera2D
	_view = get_parent().get_node_or_null("TileMapLayer")
	call_deferred("_run_all")


func _check(name: String, ok: bool, detail: String = "") -> void:
	_report["checks"][name] = {"ok": ok, "detail": detail}


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


## Wait until `chunk` has an erase entry sitting in the unified queue.
## Returns the 1-based frame index on which it was observed, or 0 if the queue
## drained the chunk before it could be observed.
func _wait_until_erasing(chunk: Vector2i, max_frames: int) -> int:
	for i in max_frames:
		await get_tree().process_frame
		if bool(_streamer.call("is_chunk_erasing", chunk)):
			return i + 1
	return 0


func _move_camera(chunk: Vector2i) -> void:
	# chunk_center_world() mixes tile and pixel units; compute the pixel centre
	# explicitly so _camera_chunk() resolves to the exact chunk under test.
	var half: int = int(CoordsScript.CHUNK_SIZE * 0.5)
	var tile := Vector2i(
		chunk.x * CoordsScript.CHUNK_SIZE + half,
		chunk.y * CoordsScript.CHUNK_SIZE + half
	)
	_camera.global_position = Vector2(
		float(tile.x * CoordsScript.TILE_SIZE),
		float(tile.y * CoordsScript.TILE_SIZE)
	)


func _stats() -> Dictionary:
	return _streamer.call("get_tile_ops_stats")


func _snapshot(tag: String) -> Dictionary:
	var s: Dictionary = _stats()
	var d: Dictionary = {
		"tag": tag,
		"max_frame_ops": int(s.get("max_frame_ops", 0)),
		"budget_exceeded": int(s.get("budget_exceeded", 0)),
		"queue_remaining": int(s.get("queue_remaining", 0)),
		"queued_apply": int(s.get("queued_apply", 0)),
		"queued_erase": int(s.get("queued_erase", 0)),
		"queued_apply_this_frame": int(s.get("queued_apply_this_frame", 0)),
		"queued_erase_this_frame": int(s.get("queued_erase_this_frame", 0)),
		"requested_load_this_frame": int(s.get("requested_load_this_frame", 0)),
		"view_applied": int(s.get("view_applied", 0)),
		"view_erased": int(s.get("view_erased", 0)),
	}
	var scenarios: Array = _report["scenarios"]
	var previous: Dictionary = scenarios.back() if not scenarios.is_empty() else {}
	for overlay: String in ["tree", "fauna"]:
		var prefix: String = overlay + "_view_"
		var available_key: String = prefix + "ops_available"
		var available: bool = bool(s.get(available_key, false))
		d[available_key] = available
		for operation: String in ["set", "erased"]:
			var lifetime_key: String = prefix + "lifetime_" + operation
			var delta_key: String = prefix + operation + "_since_previous_snapshot"
			var lifetime: int = int(s.get(lifetime_key, 0))
			d[lifetime_key] = lifetime if available else null
			d[delta_key] = null
			if available and bool(previous.get(available_key, false)):
				var previous_count: int = int(previous[lifetime_key])
				if lifetime >= previous_count:
					d[delta_key] = lifetime - previous_count
	scenarios.append(d)
	return d


func _check_budget(tag: String) -> void:
	var s: Dictionary = _stats()
	var max_ops: int = int(s.get("max_frame_ops", 0))
	var exceeded: int = int(s.get("budget_exceeded", 0))
	_check("budget_max_%s" % tag, max_ops <= BUDGET, "max=%d budget=%d" % [max_ops, BUDGET])
	_check("no_exceed_%s" % tag, exceeded == 0, "exceeded=%d" % exceeded)


func _run_all() -> void:
	_streamer.call("reset_tile_ops_stats")

	# Initial 7x7 load through the real generation path.
	await _wait_frames(360)
	var initial: Dictionary = _streamer.call("get_debug_stats")
	_check("initial_active_49", int(initial.get("active_chunks", 0)) == 49, "active=%d" % int(initial.get("active_chunks", 0)))
	_snapshot("initial")
	_check_budget("initial")

	# Ordinary one-chunk camera move.
	_move_camera(Vector2i(1, 0))
	await _wait_frames(200)
	_snapshot("ordinary")
	_check_budget("ordinary")

	# Fast camera jump: many chunks leave and enter at once.
	_move_camera(Vector2i(12, 0))
	await _wait_frames(360)
	_snapshot("fast")
	_check_budget("fast")

	# Diagonal jump: both axes cross unload/load boundaries.
	_move_camera(Vector2i(-14, -9))
	await _wait_frames(420)
	_snapshot("diagonal")
	_check_budget("diagonal")

	# One move pushes several chunks in and several chunks out.
	_move_camera(Vector2i(20, 20))
	await _wait_frames(420)
	_snapshot("multi_chunk")
	_check_budget("multi_chunk")

	# UNLOAD_RADIUS(5) > LOAD_RADIUS(3), so a 3-chunk step is needed to push
	# old chunks out of the unload band while new ones enter the load band.
	# This only proves the SCHEDULER sees both request kinds on one frame:
	# _drain_one_op() services exactly one FIFO entry per frame, so the actual
	# apply and erase writes are executed on different frames, not concurrently.
	_move_camera(Vector2i(23, 20))
	await _wait_frames(1)
	var simultaneous: Dictionary = _stats()
	var apply_n: int = int(simultaneous.get("requested_load_this_frame", 0))
	var erase_n: int = int(simultaneous.get("queued_erase_this_frame", 0))
	_check(
		"same_frame_load_request_and_erase_enqueue",
		apply_n > 0 and erase_n > 0,
		"load_requests=%d erase_enqueued=%d (same frame, serial execution)" % [apply_n, erase_n]
	)
	await _wait_frames(360)
	_snapshot("simultaneous")
	_check_budget("simultaneous")

	# Erase-queue re-entry: move far away so the target chunk's erase REQUEST is
	# still sitting in the unified queue, then come back and cancel it.
	# Granularity note: _drain_one_op() handles exactly one FIFO entry per frame
	# and one whole chunk erase is exactly 1024 ops (the full budget), so in
	# practice a queued erase finishes in a single frame. This scenario verifies
	# "re-enter while the erase request is still queued and cancel it", NOT
	# "interrupt a partially erased chunk".
	var target_chunk: Vector2i = Vector2i(23, 20)
	_move_camera(Vector2i(60, 60))
	var queued_after_frames: int = await _wait_until_erasing(target_chunk, 12)
	var pending_erase: int = int(_stats().get("queued_erase", 0))
	_check(
		"target_erase_queued_before_reenter",
		queued_after_frames > 0,
		"chunk=%s observed_frame=%d pending_erases=%d" % [str(target_chunk), queued_after_frames, pending_erase]
	)
	_move_camera(target_chunk)
	await _wait_frames(420)
	_check("reentered_chunk_active", bool(_streamer.call("is_chunk_active", target_chunk)), "chunk=%s" % str(target_chunk))
	_check("reentered_chunk_not_erasing", not bool(_streamer.call("is_chunk_erasing", target_chunk)), "chunk=%s" % str(target_chunk))
	var probe: Vector2i = CoordsScript.chunk_to_world_origin(target_chunk) + Vector2i(2, 2)
	var probe_atlas: int = int(_view.call("rendered_atlas", probe))
	_check("reentered_tile_repainted", probe_atlas >= 0, "atlas=%d" % probe_atlas)

	# Whole-chunk render audit: with no FogController in this scene the expected
	# atlas equals the raw terrain id, so a hole or a stale/duplicated atlas is
	# detectable per cell instead of only at one probe.
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(target_chunk)
	var size: int = CoordsScript.CHUNK_SIZE
	var holes: int = 0
	var mismatched: int = 0
	for ly in size:
		for lx in size:
			var t := Vector2i(origin.x + lx, origin.y + ly)
			var terrain: int = int(_streamer.call("get_terrain_at", t))
			var atlas: int = int(_view.call("rendered_atlas", t))
			if terrain >= 0 and atlas < 0:
				holes += 1
			elif atlas != terrain:
				mismatched += 1
	_check("reentered_chunk_no_holes", holes == 0, "holes=%d/%d" % [holes, size * size])
	_check("reentered_chunk_atlas_matches_terrain", mismatched == 0, "mismatched=%d/%d" % [mismatched, size * size])
	_snapshot("erase_reenter")
	_check_budget("erase_reenter")

	# A chunk that completed unloading must leave no TileMap residue.
	var unloaded_chunk: Vector2i = Vector2i(1, 0)
	var unloaded_probe: Vector2i = CoordsScript.chunk_to_world_origin(unloaded_chunk) + Vector2i(2, 2)
	var residual_atlas: int = int(_view.call("rendered_atlas", unloaded_probe))
	_check("no_residual_after_unload", residual_atlas < 0, "atlas=%d" % residual_atlas)
	_check("unloaded_chunk_not_active", not bool(_streamer.call("is_chunk_active", unloaded_chunk)), "chunk=%s" % str(unloaded_chunk))
	var unloaded_origin: Vector2i = CoordsScript.chunk_to_world_origin(unloaded_chunk)
	var residual_cells: int = 0
	for ly in size:
		for lx in size:
			if int(_view.call("rendered_atlas", Vector2i(unloaded_origin.x + lx, unloaded_origin.y + ly))) >= 0:
				residual_cells += 1
	_check("no_residual_after_unload_full_chunk", residual_cells == 0, "residual_cells=%d/%d" % [residual_cells, size * size])

	# Sustained run: the unified queue must drain completely.
	await _wait_frames(600)
	var final_stats: Dictionary = _stats()
	_check("queue_drained", int(final_stats.get("queue_remaining", 0)) == 0, "remaining=%d" % int(final_stats.get("queue_remaining", 0)))
	_check("budget_max_final", int(final_stats.get("max_frame_ops", 0)) <= BUDGET, "max=%d" % int(final_stats.get("max_frame_ops", 0)))
	_check("budget_exceeded_final", int(final_stats.get("budget_exceeded", 0)) == 0, "exceeded=%d" % int(final_stats.get("budget_exceeded", 0)))

	_report["per_frame"] = final_stats.get("per_frame", [])
	_report["final_stats"] = final_stats
	_report["ok"] = _all_checks_ok()

	var f: FileAccess = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()

	var summary: String = ""
	for k in _report["checks"].keys():
		var c: Dictionary = _report["checks"][k]
		summary += ("[PASS] " if bool(c.get("ok", false)) else "[FAIL] ") + str(k) + " " + str(c.get("detail", "")) + "\n"
	print("[TILE_BUDGET_CHECK]\n" + summary)
	print("[TILE_BUDGET_RESULT] ok=%s checks=%d max_frame_ops=%d budget_exceeded=%d queue_remaining=%d" % [
		str(_report["ok"]), _report["checks"].size(), int(final_stats.get("max_frame_ops", 0)),
		int(final_stats.get("budget_exceeded", 0)), int(final_stats.get("queue_remaining", 0)),
	])
	print("[TILE_BUDGET_REPORT] " + REPORT_PATH)
	get_tree().quit()


func _all_checks_ok() -> bool:
	for k in _report["checks"].keys():
		if not bool((_report["checks"][k] as Dictionary).get("ok", false)):
			return false
	return true
