extends CanvasLayer

## Shared dev HUD: fog/vision stats, colony buildings/research, plus the
## player-facing work priority panel introduced in MVP-03. The debug label is
## opt-in with --uf-mvp-hud; the work panel is always visible so priority
## management is a real in-game control, not a test-only interface.

var _label: Label = null
var _controller: Object = null
var _enabled: bool = false

var _work_panel: PanelContainer = null
var _work_list: VBoxContainer = null
var _work_buttons: Array = []
var _work_button_ids: Array = []
var _work_panel_visible: bool = true


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg == "--uf-mvp-hud":
			_enabled = true
	_label = Label.new()
	_label.position = Vector2(12, 12)
	_label.add_theme_color_override("font_color", Color(1, 1, 1))
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_label.add_theme_constant_override("outline_size", 3)
	_label.visible = _enabled
	add_child(_label)
	_build_work_panel()
	visible = true


func bind(controller: Object) -> void:
	_controller = controller


## Toggles only the debug overlay. Work management stays independent of it.
func set_panel_visible(value: bool) -> void:
	_enabled = value
	if _label != null:
		_label.visible = value


func toggle_work_panel() -> void:
	_work_panel_visible = not _work_panel_visible
	if _work_panel != null:
		_work_panel.visible = _work_panel_visible


func work_panel_snapshot() -> Dictionary:
	var texts: Array = []
	for entry in _work_buttons:
		var button: Button = entry.get("button") as Button
		if button != null:
			texts.append(button.text)
	return {
		"visible": _work_panel_visible,
		"ids": _work_button_ids.duplicate(),
		"buttons": texts,
	}


func _build_work_panel() -> void:
	_work_panel = PanelContainer.new()
	_work_panel.name = "WorkPanel"
	_work_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_work_panel.offset_left = -300.0
	_work_panel.offset_top = 12.0
	_work_panel.offset_right = -12.0
	_work_panel.offset_bottom = 220.0
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.88)
	style.border_color = Color(0.55, 0.62, 0.72, 0.9)
	style.set_border_width_all(2)
	style.set_corner_radius_all(4)
	_work_panel.add_theme_stylebox_override("panel", style)

	var outer: VBoxContainer = VBoxContainer.new()
	outer.set_anchors_preset(Control.PRESET_FULL_RECT)
	var title: Label = Label.new()
	title.text = "WORK  [Tab]"
	title.add_theme_color_override("font_color", Color(0.95, 0.85, 0.45))
	outer.add_child(title)
	_work_list = VBoxContainer.new()
	outer.add_child(_work_list)
	var hint: Label = Label.new()
	# Two short lines, wrapped: the panel is anchored to the right edge, so a
	# long single line would grow past the screen instead of wrapping.
	hint.text = "Click a colonist to toggle mining.\nON = highest (1), OFF = 0."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", Color(0.68, 0.72, 0.78))
	outer.add_child(hint)
	_work_panel.add_child(outer)
	add_child(_work_panel)


func _rebuild_work_buttons(ids: Array) -> void:
	for entry in _work_buttons:
		var old: Button = entry.get("button") as Button
		if is_instance_valid(old):
			old.queue_free()
	_work_buttons = []
	_work_button_ids = ids.duplicate()
	for id_v in ids:
		var id: String = str(id_v)
		var button: Button = Button.new()
		button.name = "Work_" + id
		button.tooltip_text = "Toggle %s's mining job (0 = off, 1 = highest priority)" % id
		button.pressed.connect(_on_work_pressed.bind(id))
		_work_list.add_child(button)
		_work_buttons.append({"id": id, "button": button})


## Single write path shared by the button signal and automated tests. Only
## mining exists, so the control is a plain on/off switch: showing P1/P2/P3
## would imply a difference in behaviour that the loop does not have.
func toggle_work_enabled(id: String) -> void:
	if _controller == null:
		return
	if _controller.has_method("toggle_work_job"):
		_controller.call("toggle_work_job", id, "mining")
		return
	if _controller.has_method("set_work_priority"):
		var current: int = int(_controller.call("work_priority", id, "mining"))
		_controller.call("set_work_priority", id, "mining", 0 if current > 0 else 1)


func _on_work_pressed(id: String) -> void:
	toggle_work_enabled(id)


func _sync_work_panel() -> void:
	if _controller == null or _work_list == null or not _controller.has_method("work_colonist_ids"):
		return
	var ids: Array = _controller.call("work_colonist_ids")
	if ids != _work_button_ids:
		_rebuild_work_buttons(ids)
	var selected_id: String = ""
	if _controller.has_method("selected_colonist_id"):
		selected_id = str(_controller.call("selected_colonist_id"))
	for entry in _work_buttons:
		var id: String = str(entry.get("id", ""))
		var button: Button = entry.get("button") as Button
		if button == null:
			continue
		var priority: int = int(_controller.call("work_priority", id, "mining"))
		var state: String = "OFF" if priority <= 0 else "ON"
		var marker: String = " >" if id == selected_id else ""
		button.text = "%s  mining: %s%s" % [id, state, marker]


func _process(_delta: float) -> void:
	if _controller == null:
		return
	_sync_work_panel()
	if not _enabled or _label == null:
		return
	var fog_stats: Dictionary = _controller.call("get_fog_stats")
	var stream_stats: Dictionary = _controller.call("get_streamer_stats")
	var positions: Array = _controller.call("colonist_positions")
	var pos_text: String = ""
	var summaries: Dictionary = {}
	if _controller.has_method("auto_work_summary"):
		summaries = _controller.call("auto_work_summary")
	for i in positions.size():
		var p: Vector2 = positions[i]
		var job: String = "OFF"
		if summaries.has(str(i)):
			var entry: Dictionary = summaries[str(i)]
			var priority: int = int(entry.get("priority", 0))
			if priority > 0:
				job = "AUTO-MINE" if bool(entry.get("auto", false)) else "SEEKING"
		pos_text += "C%d %s (%d,%d)  mine:%s\n" % [
			i, str(_controller.call("colonist_stable_id", i)), int(p.x), int(p.y), job
		]
	_label.text = (
		"Unbroken Frontier - MVP-03 Colony Management\n"
		+ "Vision radius: %d tiles\n" % int(fog_stats.get("vision_radius", 8))
		+ "Explored: %d   Visible: %d   Newly revealed: %d\n" % [
			int(fog_stats.get("explored_tiles", 0)),
			int(fog_stats.get("visible_tiles", 0)),
			int(fog_stats.get("total_newly_revealed", 0)),
		]
		+ "Colonists: %d\n" % int(fog_stats.get("colonists", 0))
		+ pos_text
		+ "Camera chunk: %s   Active: %s   Follow: %s\n" % [
			str(stream_stats.get("camera_chunk", "?")), str(stream_stats.get("active_chunks", 0)),
			str(_controller.call("camera_follow_enabled")),
		]
		+ _ore_line()
		+ _colony_line()
		+ "Controls: WASD/arrows pan / wheel zoom / middle drag / F focus\n"
		+ "LMB select / RMB move or mine / Tab work panel\n"
		+ "FPS: %d\n" % Engine.get_frames_per_second()
	)


## MVP-02B. Only the controller's visibility-gated query is used, so hovering a
## hidden tile shows nothing at all (not "0 ore", which itself would be data).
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
	var text: String = "Buildings: %d   Research unlocked: %d/%d\n" % [
		int(_controller.call("building_count")), unlocked.size(), progress.size()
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
