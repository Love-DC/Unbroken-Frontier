extends CanvasLayer

## Phase 1 debug HUD. F2 is reserved for VortarisECS overlay; this panel is
## enabled by --uf-hud from the command line.

var _label: Label = null
var _streamer: Object = null
var _enabled: bool = false

func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg == "--uf-hud":
			_enabled = true
	_label = Label.new()
	_label.position = Vector2(760, 12)
	_label.add_theme_color_override("font_color", Color(1, 1, 1))
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_label.add_theme_constant_override("outline_size", 3)
	add_child(_label)
	visible = _enabled
	_streamer = get_parent().get_node_or_null("ChunkStreamer")

func _process(_delta: float) -> void:
	if not _enabled or _label == null:
		return
	var stats: Dictionary = _streamer.get_debug_stats() if _streamer != null and _streamer.has_method("get_debug_stats") else {}
	var fps: float = Engine.get_frames_per_second()
	_label.text = (
		"Unbroken Frontier - Phase 1\n"
		+ "Seed: %s   Camera chunk: %s\n" % [str(stats.get("seed", "?")), str(stats.get("camera_chunk", "?"))]
		+ "Active: %s   Cached: %s   Pending: %s\n" % [str(stats.get("active_chunks", 0)), str(stats.get("cached_chunks", 0)), str(stats.get("pending_chunks", 0))]
		+ "Backend: %s\n" % str(ProjectSettings.get_setting("uf/ecs/backend", "vecs"))
		+ "FPS: %d   Est. frame: %.2f ms\n" % [fps, 1000.0 / maxf(fps, 1.0)]
		+ "Gen: %d   Load: %d   Unload: %d\n" % [int(stats.get("generated", 0)), int(stats.get("loaded", 0)), int(stats.get("unloaded", 0))]
		+ "Last gen: %.2f ms   Budgeted terrain ops: %d\n" % [float(stats.get("last_gen_ms", 0.0)), int(stats.get("tile_ops_last_frame", 0))]
	)

func set_panel_visible(value: bool) -> void:
	_enabled = value
	visible = value
