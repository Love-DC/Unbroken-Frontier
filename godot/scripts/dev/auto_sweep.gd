extends Node

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const REPORT_PATH: String = "user://sweep_report.json"

var _sweeping: bool = false
var _frame_times: Array[float] = []
var _sweep_steps: int = 20
var _shot_path: String = ""
var _hud_shot_path: String = ""
var _use_vec_overlay: bool = false
var _visible_holes: int = 0
var _streamer: Object = null
var _view: Object = null
var _camera: Camera2D = null
var _hud: Object = null

func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-sweep="):
			_sweep_steps = int(arg.substr(11))
		elif arg.begins_with("--uf-shot="):
			_shot_path = str(arg.substr(10))
		elif arg.begins_with("--uf-hud-shot="):
			_hud_shot_path = str(arg.substr(14))
		elif arg == "--uf-vecs-overlay":
			_use_vec_overlay = true
	_streamer = get_node_or_null("ChunkStreamer")
	_view = get_node_or_null("TileMapLayer")
	_camera = get_node_or_null("Camera2D") as Camera2D
	_hud = get_node_or_null("HUD")
	call_deferred("_run_sweep")

func _enable_vec_overlay() -> void:
	var overlay_scene: PackedScene = load("res://addons/vortarisecs/ecs_overlay.tscn")
	if overlay_scene == null:
		return
	var overlay: Object = overlay_scene.instantiate()
	add_child(overlay)
	if overlay.has_method("set_overlay_enabled"):
		overlay.call("set_overlay_enabled", true)

func _process(delta: float) -> void:
	if _sweeping:
		_frame_times.append(delta * 1000.0)

func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame

func _run_sweep() -> void:
	await _wait_frames(120)
	_sweeping = true
	if _camera == null:
		_sweeping = false
		return
	var step_px: float = float(CoordsScript.CHUNK_SIZE * CoordsScript.TILE_SIZE)
	for i in _sweep_steps:
		var dir: Vector2 = Vector2.RIGHT if i % 2 == 0 else Vector2.DOWN
		_camera.global_position += dir * step_px
		await _wait_frames(45)
		_visible_holes += _count_visible_holes()
	_sweeping = false
	var report: Dictionary = _build_report()
	var f: FileAccess = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, "  "))
		f.close()
	print("[SWEEP_RESULT] holes=%d avg=%.2f p95=%.2f p99=%.2f max=%.2f" % [
		report["visible_holes"], report["avg_frame_ms"], report["p95_frame_ms"], report["p99_frame_ms"], report["max_frame_delta_ms"]
	])
	print("[SWEEP_REPORT] " + REPORT_PATH)
	if _shot_path != "":
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var err := img.save_png(_shot_path)
		print("[SWEEP_SHOT] %s err=%d" % [_shot_path, err])
	if _hud_shot_path != "":
		if _use_vec_overlay:
			_enable_vec_overlay()
		if _hud != null and _hud.has_method("set_panel_visible"):
			_hud.call("set_panel_visible", true)
		await RenderingServer.frame_post_draw
		var img2 := get_viewport().get_texture().get_image()
		var err2 := img2.save_png(_hud_shot_path)
		print("[SWEEP_HUD_SHOT] %s err=%d" % [_hud_shot_path, err2])
	get_tree().quit()

func _count_visible_holes() -> int:
	if _view == null or _camera == null or not _view.has_method("get_cell_source_id"):
		return 0
	var center_tile := Vector2i(
		int(floor(_camera.global_position.x / float(CoordsScript.TILE_SIZE))),
		int(floor(_camera.global_position.y / float(CoordsScript.TILE_SIZE)))
	)
	var holes: int = 0
	for dx in range(-20, 21):
		for dy in range(-12, 13):
			var t: Vector2i = center_tile + Vector2i(dx, dy)
			if int(_view.call("get_cell_source_id", t)) == -1:
				holes += 1
	return holes

func _build_report() -> Dictionary:
	var sorted: Array[float] = _frame_times.duplicate()
	sorted.sort()
	var total: float = 0.0
	for t in sorted:
		total += t
	var avg: float = total / float(maxi(sorted.size(), 1))
	var p95: float = sorted[clampi(int(float(sorted.size()) * 0.95), 0, maxi(sorted.size() - 1, 0))] if sorted.size() > 0 else 0.0
	var p99: float = sorted[clampi(int(float(sorted.size()) * 0.99), 0, maxi(sorted.size() - 1, 0))] if sorted.size() > 0 else 0.0
	var max_delta: float = sorted[sorted.size() - 1] if sorted.size() > 0 else 0.0
	var streamer_stats: Dictionary = _streamer.get_debug_stats() if _streamer != null and _streamer.has_method("get_debug_stats") else {}
	return {
		"engine": Engine.get_version_info().get("string", "unknown"),
		"os": OS.get_name(),
		"render_method": ProjectSettings.get_setting("rendering/renderer/rendering_method", "unknown"),
		"visible_holes": _visible_holes,
		"avg_frame_ms": avg,
		"p95_frame_ms": p95,
		"p99_frame_ms": p99,
		"max_frame_delta_ms": max_delta,
		"frame_samples": sorted.size(),
		"streamer": streamer_stats,
	}
