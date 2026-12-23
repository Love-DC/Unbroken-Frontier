extends VBoxContainer

## A view of the authoritative identity report; clicks never change assignments.
signal identity_selected(settings: Object, id: String)
signal priority_requested(settings: Object, id: String, job: String, level: int)
const Text := preload("res://scripts/ui/player_text.gd")
const Work := preload("res://scripts/world/work_settings.gd")

var _table := GridContainer.new()
var _ids: Array = []
var _settings: Object
var _headers: Array[Label] = []
var _targets: Dictionary = {}
var _members: Dictionary = {}
var _cells: Dictionary = {}
var _compact_styles: Dictionary = {}
var touch_drag_limit := 0.0


func _ready() -> void:
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.y = 128
	add_child(scroll)
	_table.columns = 1 + Text.JOB_ORDER.size()
	_table.add_theme_constant_override("h_separation", 3)
	scroll.add_child(_table)
	# Keep the dense matrix independent of the large menu-button padding.
	for style in ["normal", "hover", "pressed", "disabled", "focus"]:
		var compact: StyleBox = _table.get_theme_stylebox(style, "Button").duplicate()
		compact.set_content_margin(SIDE_TOP, 3.0)
		compact.set_content_margin(SIDE_BOTTOM, 3.0)
		compact.set_content_margin(SIDE_LEFT, 5.0)
		compact.set_content_margin(SIDE_RIGHT, 5.0)
		_compact_styles[style] = compact


func present(profiles: Array, names: Dictionary, settings: Object, selected: String, locked: bool) -> void:
	var ids: Array = []
	for row in profiles:
		ids.append(row.id)
	if ids != _ids or settings != _settings:
		_rebuild(ids, settings)
	for j in _headers.size():
		_headers[j].text = Text.job_name(str(Text.JOB_ORDER[j]))
		_headers[j].tooltip_text = _headers[j].text
	for row in profiles:
		var id := str(row.id)
		var target := target_for(id)
		var all_names := PackedStringArray()
		for member in row.member_ids:
			all_names.append(str(names.get(member, member)))
		var visible_count := mini(2, all_names.size())
		var member_label: Label = _members[id]
		member_label.text = ", ".join(all_names.slice(0, visible_count)) if visible_count > 0 else tr("no members")
		if all_names.size() > visible_count:
			member_label.text += "…"
		target.text = "%s (%d)" % [row.name, row.members]
		target.tooltip_text = target.text + "\n" + ", ".join(all_names) + "\n" + tr("Select as assignment target")
		member_label.tooltip_text = ", ".join(all_names)
		target.disabled = locked or settings == null
		target.set_pressed_no_signal(id == selected)
		for job in Text.JOB_ORDER:
			var level := int(row.policy.get(job, 0))
			var cell := cell_for(id, str(job))
			cell.text = str(level)
			cell.disabled = locked or settings == null
			cell.tooltip_text = "%s · %s: %d (%s)" % [target.text, Text.job_name(str(job)), level, Text.priority_level(level)]


func cell_for(id: String, job: String) -> Button:
	return _cells.get(id, {}).get(job)


func target_for(id: String) -> Button:
	return _targets.get(id)


func _label(width: float) -> Label:
	var label := Label.new()
	label.custom_minimum_size.x = width
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.add_theme_font_size_override("font_size", 13)
	return label


func _button(width: float, height: float) -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(width, height)
	button.focus_mode = Control.FOCUS_NONE
	button.clip_text = true
	button.add_theme_font_size_override("font_size", 15)
	for style in _compact_styles:
		button.add_theme_stylebox_override(style, _compact_styles[style])
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return button


func _rebuild(ids: Array, settings: Object) -> void:
	for child in _table.get_children():
		_table.remove_child(child)
		child.queue_free()
	_headers.clear()
	_targets.clear()
	_members.clear()
	_cells.clear()
	_ids = ids
	_settings = settings
	var heading := _label(152)
	heading.text = tr("WORK IDENTITIES")
	_table.add_child(heading)
	for job in Text.JOB_ORDER:
		var header := _label(54)
		header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_table.add_child(header)
		_headers.append(header)
	for id in ids:
		var identity := VBoxContainer.new()
		identity.add_theme_constant_override("separation", 0)
		_table.add_child(identity)
		var target := _button(152, 24)
		target.toggle_mode = true
		target.pressed.connect(func() -> void: identity_selected.emit(settings, id))
		identity.add_child(target)
		_targets[id] = target
		var members := _label(152)
		identity.add_child(members)
		_members[id] = members
		_cells[id] = {}
		for job in Text.JOB_ORDER:
			var cell := _button(54, 27)
			cell.pressed.connect(func() -> void:
				if not bool(cell.get_meta("dragged", false)):
					_step(settings, id, job, 1))
			cell.gui_input.connect(_cell_input.bind(cell, settings, id, job))
			_table.add_child(cell)
			_cells[id][job] = cell


func _cell_input(event: InputEvent, button: Button, settings: Object, id: String, job: String) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			button.set_meta("dragged", false)
			button.set_meta("press_at", event.global_position)
		elif event.button_index == MOUSE_BUTTON_RIGHT and not button.disabled:
			button.accept_event()
			_step(settings, id, job, -1)
	elif touch_drag_limit > 0.0 and event is InputEventMouseMotion \
			and event.button_mask & MOUSE_BUTTON_MASK_LEFT and button.has_meta("press_at"):
		if Vector2(button.get_meta("press_at")).distance_to(event.global_position) > touch_drag_limit:
			button.set_meta("dragged", true)


func _step(settings: Object, id: String, job: String, direction: int) -> void:
	if settings != null and settings == _settings:
		var current := int(settings.call("profile_priority", id, job))
		priority_requested.emit(settings, id, job, posmod(current + direction, Work.MAX_PRIORITY + 1))
