extends CanvasLayer

## Shared dev HUD: fog/vision stats, colony buildings/research and the selected
## colonist. Enabled with --uf-mvp-hud, or via bind() from the scene controller.
## Every stage since MVP-01 reuses this panel, so the title names the newest
## implemented stage instead of the stage that introduced the HUD.

var _label: Label = null
var _controller: Object = null
var _enabled: bool = false


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg == "--uf-mvp-hud":
			_enabled = true
	_label = Label.new()
	_label.position = Vector2(12, 12)
	_label.add_theme_color_override("font_color", Color(1, 1, 1))
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_label.add_theme_constant_override("outline_size", 3)
	add_child(_label)
	visible = _enabled


func bind(controller: Object) -> void:
	_controller = controller


func set_panel_visible(value: bool) -> void:
	_enabled = value
	visible = value


func _process(_delta: float) -> void:
	if not _enabled or _label == null or _controller == null:
		return
	var fog_stats: Dictionary = _controller.call("get_fog_stats")
	var stream_stats: Dictionary = _controller.call("get_streamer_stats")
	var positions: Array = _controller.call("colonist_positions")
	var pos_text: String = ""
	for i in positions.size():
		var p: Vector2 = positions[i]
		pos_text += "C%d: (%d,%d)\n" % [i, int(p.x), int(p.y)]
	_label.text = (
		"Unbroken Frontier - MVP-02C-A Buildings & Research\n"
		+ "Vision radius: %d tiles\n" % int(fog_stats.get("vision_radius", 8))
		+ "Explored: %d   Visible: %d   Newly revealed: %d\n" % [
			int(fog_stats.get("explored_tiles", 0)),
			int(fog_stats.get("visible_tiles", 0)),
			int(fog_stats.get("total_newly_revealed", 0)),
		]
		+ "Colonists: %d\n" % int(fog_stats.get("colonists", 0))
		+ pos_text
		+ "Camera chunk: %s   Active: %s\n" % [
			str(stream_stats.get("camera_chunk", "?")), str(stream_stats.get("active_chunks", 0))
		]
		+ _ore_line()
		+ _colony_line()
		+ "FPS: %d\n" % Engine.get_frames_per_second()
	)


## MVP-02B. Only the controller's visibility-gated query is used, so hovering a
## hidden tile shows nothing at all (not "0 ore", which would itself be data).
func _ore_line() -> String:
	var info: Dictionary = _controller.call("hover_ore_info")
	if info.is_empty():
		return "Ore under cursor: -\n"
	var ore_name: String = "iron" if int(info.get("ore_id", 0)) == 1 else "copper"
	var text: String = "Ore under cursor: %s x%d" % [ore_name, int(info.get("remaining", 0))]
	if int(info.get("ground_count", 0)) > 0:
		var pile_name: String = "iron" if int(info.get("ground_id", 0)) == 1 else "copper"
		text += "   pile: %s x%d" % [pile_name, int(info.get("ground_count", 0))]
	return text + "\n"


## MVP-02C-A. Buildings and research are prototype-only: placement is instant and
## free, and the unlocked devices cannot be built until 02C-B/C/D land.
func _colony_line() -> String:
	if not _controller.has_method("building_count"):
		return ""
	var summary: Dictionary = _controller.call("research_summary")
	var unlocked: Array = summary.get("unlocked", [])
	var available: Array = summary.get("available", [])
	var progress: Dictionary = summary.get("progress", {})
	var power: Dictionary = _controller.call("power_summary") if _controller.has_method("power_summary") else {}
	var text: String = "Buildings: %d   Research unlocked: %d/%d\n" % [
		int(_controller.call("building_count")), unlocked.size(), progress.size()
	]
	if bool(power.get("ok", false)):
		text += "Power grids: %d   Supply: %d   Load: %d   Devices: %d on / %d off\n" % [
			int(power.get("component_count", 0)),
			int(power.get("total_supply", 0)),
			int(power.get("total_demand", 0)),
			int(power.get("powered_devices", 0)),
			int(power.get("unpowered_devices", 0)),
		]
	var active: String = ""
	if not available.is_empty():
		active = str(available[0])
	elif not unlocked.is_empty():
		active = str(unlocked[unlocked.size() - 1])
	if active != "":
		var entry: Dictionary = progress.get(active, {})
		text += "Research: %s %d%%%s%s\n" % [
			active,
			int(round(float(entry.get("fraction", 0.0)) * 100.0)),
			" (done)" if bool(entry.get("unlocked", false)) else "",
			"   [prototype: free build]" if unlocked.is_empty() else "",
		]
	return text
