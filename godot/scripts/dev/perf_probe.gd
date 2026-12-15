extends SceneTree

## Real-time performance probe for the player-facing colony scene.
## Usage (windowed, isolated APPDATA):
##   godot --path godot --script res://scripts/dev/perf_probe.gd -- --uf-perf-extra=20 --uf-perf-tag=baseline
## Prints one JSON document prefixed with UF_PERF to stdout, then quits.
## No gameplay state is written to disk; the caller must point APPDATA at a
## throwaway directory so the autoload slot never touches a player save.

const SCENE_PATH: String = "res://scenes/game/colony_world.tscn"
const TAG_DEFAULT: String = "run"

class Sampler extends Node:
	var recording: bool = false
	var frame_ms: Array[float] = []
	var process_ms: Array[float] = []
	var physics_ms: Array[float] = []
	var draw_calls: Array[float] = []
	var primitives: Array[float] = []
	var _last_usec: int = 0

	func _ready() -> void:
		process_priority = -1000

	func _process(_delta: float) -> void:
		var now: int = Time.get_ticks_usec()
		if recording:
			if _last_usec > 0:
				frame_ms.append(float(now - _last_usec) / 1000.0)
			process_ms.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
			physics_ms.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
			draw_calls.append(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
			primitives.append(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
		_last_usec = now

	func reset() -> void:
		frame_ms.clear()
		process_ms.clear()
		physics_ms.clear()
		draw_calls.clear()
		primitives.clear()
		_last_usec = Time.get_ticks_usec()
		recording = true


var _sampler: Sampler
var _scene: Node
var _tag: String = TAG_DEFAULT
var _extra: int = 20
var _phases: Array = []
var _errors: Array[String] = []


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-perf-tag="):
			_tag = str(arg.trim_prefix("--uf-perf-tag="))
		elif arg.begins_with("--uf-perf-extra="):
			_extra = maxi(0, int(arg.trim_prefix("--uf-perf-extra=")))
	call_deferred("_run")


func _run() -> void:
	Engine.max_fps = 0
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	_sampler = Sampler.new()
	root.add_child(_sampler)
	_scene = (load(SCENE_PATH) as PackedScene).instantiate()
	root.add_child(_scene)
	await process_frame
	await process_frame
	# Warm up: let the initial chunks stream in like a player watching the
	# colony appear before the first measurement starts.
	await _wait_seconds(6.0)
	await _measure("start_idle", 8.0, Callable())
	await _measure("camera_fast_pan", 8.0, Callable(self, "_drive_camera_pan"))
	await _measure("chunk_streaming", 9.0, Callable(self, "_drive_chunk_jumps"))
	await _spawn_extra_colonists(_extra)
	await _wait_seconds(3.0)
	await _measure("many_colonists", 10.0, Callable())
	# Return the camera to the colony and let everything settle, then watch a
	# sustained run. Simulation speed 1x is what a player sees by default.
	_scene.call("debug_move_camera", Vector2(8, 8))
	await _wait_seconds(2.0)
	await _measure("sustained_30s", 30.0, Callable())
	var summary: Dictionary = {
		"tag": _tag,
		"godot": Engine.get_version_info().get("string", ""),
		"display": DisplayServer.get_name(),
		"renderer": RenderingServer.get_video_adapter_name(),
		"renderer_api": RenderingServer.get_video_adapter_api_version(),
		"window": [DisplayServer.window_get_size().x, DisplayServer.window_get_size().y],
		"extra_colonists": _extra,
		"phases": _phases,
		"errors": _errors,
	}
	print("UF_PERF " + JSON.stringify(summary))
	quit(0)


func _wait_seconds(seconds: float) -> void:
	var deadline: int = Time.get_ticks_usec() + int(seconds * 1000000.0)
	while Time.get_ticks_usec() < deadline:
		await process_frame


func _drive_camera_pan(delta: float) -> void:
	# Sweep back and forth across roughly 12 chunks at a brisk pace.
	var t: float = float(Time.get_ticks_msec()) / 1000.0
	var x: float = sin(t * 1.35) * 2800.0
	var y: float = 200.0 + sin(t * 0.9) * 900.0
	_scene.call("debug_move_camera", Vector2(x, y))
	if delta < 0.0:
		pass


func _drive_chunk_jumps(_delta: float) -> void:
	var now_ms: int = Time.get_ticks_msec()
	# Jump to a new chunk every 750 ms so the streamer has to generate and
	# evict repeatedly instead of settling on one neighbourhood.
	var step: int = now_ms / 750
	var offsets: Array[Vector2i] = [
		Vector2i(0, 0), Vector2i(4, 0), Vector2i(0, 4), Vector2i(-4, 0),
		Vector2i(0, -4), Vector2i(4, 4), Vector2i(-4, 4), Vector2i(4, -4),
		Vector2i(-4, -4), Vector2i(8, 0), Vector2i(0, 8), Vector2i(-8, 0),
		Vector2i(0, -8), Vector2i(8, 8), Vector2i(-8, 8), Vector2i(8, -8),
	]
	var chunk: Vector2i = offsets[step % offsets.size()]
	_scene.call("debug_move_camera", Vector2(chunk.x * 512 + 256, chunk.y * 512 + 256))


func _spawn_extra_colonists(count: int) -> void:
	if count <= 0:
		return
	var controller: Object = _scene
	var root_node: Node = _scene.get_node("Colonists")
	var existing: Array = controller.get("_colonists")
	if existing.is_empty():
		return
	var template: Node2D = existing[0] as Node2D
	var colonist_script: Script = load("res://scripts/dev/colonist.gd")
	var template_id: String = str(template.get("stable_id"))
	var work_settings: Object = controller.get("work_settings")
	var profile_id: String = ""
	if work_settings != null and work_settings.has_method("profile_of"):
		profile_id = str(work_settings.call("profile_of", template_id))
	var scene_rect: Rect2 = Rect2(16, 16, 240, 180)
	for i in count:
		var c: Node2D = colonist_script.new() as Node2D
		c.name = "PerfColonist%d" % i
		var lane: int = i % 6
		var row: int = i / 6
		c.position = Vector2(scene_rect.position.x + lane * 28, scene_rect.position.y + row * 28)
		c.set("worker_atlas", template.get("worker_atlas"))
		c.set("stable_id", "perf-colonist-%02d" % i)
		root_node.add_child(c)
		existing.append(c)
		if c.has_signal("work_cycle_finished"):
			c.connect("work_cycle_finished", Callable(controller, "_on_work_cycle_finished"))
		c.set("navigation_client", controller)
		if work_settings != null and profile_id != "" and work_settings.has_method("assign"):
			work_settings.call("assign", "perf-colonist-%02d" % i, profile_id)
	controller.set("_colonists", existing)
	if controller.has_method("_sync_navigation_bindings"):
		controller.call("_sync_navigation_bindings")
	if controller.has_method("_prepare_colony_needs"):
		controller.call("_prepare_colony_needs", controller.get("colony"))


func _measure(phase_name: String, seconds: float, driver: Callable) -> void:
	_sampler.reset()
	var start: int = Time.get_ticks_usec()
	var deadline: int = start + int(seconds * 1000000.0)
	var streamer_stats_begin: Dictionary = _safe_stats()
	var calls_begin: int = _path_calls()
	var last_tick: int = start
	while Time.get_ticks_usec() < deadline:
		await process_frame
		var now: int = Time.get_ticks_usec()
		var delta: float = float(now - last_tick) / 1000000.0
		last_tick = now
		if driver.is_valid():
			driver.call(delta)
	_sampler.recording = false
	var streamer_stats_end: Dictionary = _safe_stats()
	var result: Dictionary = _summarize(_sampler)
	result["phase"] = phase_name
	result["seconds"] = seconds
	result["path_calls_delta"] = _path_calls() - calls_begin
	result["stream"] = {
		"active_chunks": int(streamer_stats_end.get("active_chunks", 0)),
		"cached_chunks": int(streamer_stats_end.get("cached_chunks", 0)),
		"pending_chunks": int(streamer_stats_end.get("pending_chunks", 0)),
		"generated_delta": int(streamer_stats_end.get("generated", 0)) - int(streamer_stats_begin.get("generated", 0)),
		"loaded_delta": int(streamer_stats_end.get("loaded", 0)) - int(streamer_stats_begin.get("loaded", 0)),
		"unloaded_delta": int(streamer_stats_end.get("unloaded", 0)) - int(streamer_stats_begin.get("unloaded", 0)),
		"max_gen_ms": float(streamer_stats_end.get("last_gen_ms", 0.0)),
		"tile_ops_max_frame": int(streamer_stats_end.get("tile_ops_max_frame", 0)),
		"ecology_ticks_delta": int(streamer_stats_end.get("ecology_ticks", 0)) - int(streamer_stats_begin.get("ecology_ticks", 0)),
	}
	result["fog"] = _scene.call("get_fog_stats") if _scene.has_method("get_fog_stats") else {}
	result["dispatch"] = _scene.call("work_dispatch_stats") if _scene.has_method("work_dispatch_stats") else {}
	_phases.append(result)
	print("UF_PERF_PHASE " + JSON.stringify(result))


func _safe_stats() -> Dictionary:
	if _scene == null or not _scene.has_method("get_streamer_stats"):
		return {}
	var stats: Variant = _scene.call("get_streamer_stats")
	if stats is Dictionary:
		return stats as Dictionary
	return {}


func _path_calls() -> int:
	if _scene == null or not _scene.has_method("work_dispatch_stats"):
		return 0
	var stats: Dictionary = _scene.call("work_dispatch_stats") as Dictionary
	return int(stats.get("path_calls", 0))


func _summarize(s: Sampler) -> Dictionary:
	var frames: Array[float] = s.frame_ms.duplicate()
	frames.sort()
	var wall_ms: float = 0.0
	for v in s.frame_ms:
		wall_ms += v
	var count: int = s.frame_ms.size()
	var avg_ms: float = wall_ms / float(maxi(1, count))
	var spikes_33: int = 0
	var spikes_50: int = 0
	for v in frames:
		if v > 33.34:
			spikes_33 += 1
		if v > 50.0:
			spikes_50 += 1
	return {
		"frames": count,
		"fps": snappedf(1000.0 / maxf(avg_ms, 0.001), 0.1),
		"frame_ms_avg": snappedf(avg_ms, 0.01),
		"frame_ms_p50": snappedf(_pct(frames, 0.5), 0.01),
		"frame_ms_p95": snappedf(_pct(frames, 0.95), 0.01),
		"frame_ms_p99": snappedf(_pct(frames, 0.99), 0.01),
		"frame_ms_max": snappedf(frames[frames.size() - 1] if not frames.is_empty() else 0.0, 0.01),
		"spikes_over_33ms": spikes_33,
		"spikes_over_50ms": spikes_50,
		"process_ms_avg": snappedf(_avg(s.process_ms), 0.01),
		"process_ms_p95": snappedf(_pct(_sorted(s.process_ms), 0.95), 0.01),
		"physics_ms_avg": snappedf(_avg(s.physics_ms), 0.01),
		"draw_calls_avg": snappedf(_avg(s.draw_calls), 0.1),
		"primitives_avg": snappedf(_avg(s.primitives), 0.1),
	}


func _avg(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var sum: float = 0.0
	for v in values:
		sum += v
	return sum / float(values.size())


func _sorted(values: Array[float]) -> Array[float]:
	var copy: Array[float] = values.duplicate()
	copy.sort()
	return copy


func _pct(sorted_values: Array[float], fraction: float) -> float:
	if sorted_values.is_empty():
		return 0.0
	var idx: int = clampi(int(round(fraction * float(sorted_values.size() - 1))), 0, sorted_values.size() - 1)
	return sorted_values[idx]
