extends ColorRect

## Add as the last child of the menu, above its buttons. Opening edits a private
## draft; only applied supplies a new selection. Never writes to an existing save.
signal applied(enabled: Dictionary)
signal closed

const Mods := preload("res://scripts/rules/official_mods.gd")
const FOG := "uf.fog_of_war"
const CORRUPTION := "uf.corruption"

var _draft := {}
var _read_only := false
var _return_focus: Control
var _rows := VBoxContainer.new()
var _title := Label.new()
var _scope := Label.new()
var _apply := Button.new()
var _back := Button.new()
var _error := Label.new()


func _ready() -> void:
	hide()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	color = Color(0.02, 0.04, 0.06, 0.80)
	mouse_filter = Control.MOUSE_FILTER_STOP
	z_index = 10

	var center := CenterContainer.new()
	add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var card := PanelContainer.new()
	center.add_child(card)
	var resize := func() -> void:
		card.custom_minimum_size = Vector2(minf(720, size.x - 32), minf(680, size.y - 32))
	resized.connect(resize)
	resize.call()
	var content := VBoxContainer.new()
	card.add_child(content)
	content.add_theme_constant_override("separation", 10)
	_title.name = "Title"
	_title.add_theme_font_size_override("font_size", 30)
	content.add_child(_title)
	_scope.name = "Scope"
	_scope.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(_scope)
	content.add_child(HSeparator.new())
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	content.add_child(scroll)
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override("separation", 2)
	scroll.add_child(_rows)
	_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error.add_theme_color_override("font_color", Color("f6bd83"))
	content.add_child(_error)
	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", 12)
	content.add_child(actions)
	_back.name = "Back"
	_back.pressed.connect(_close)
	_apply.name = "Apply"
	_apply.pressed.connect(_commit)
	actions.add_child(_back)
	actions.add_child(_apply)


func open_for_new_world(selection: Dictionary = {}) -> void:
	var result := Mods.resolve()
	var choices: Dictionary = result.get("enabled", {})
	for id in Mods.Catalog.available():
		choices[id] = false
	for id in selection:
		if not id is String or not selection[id] is bool \
				or (not choices.has(id) and not Mods.Catalog.valid_id(id)):
			_open({}, false, false)
			return
		# A previously enabled file can be removed while the menu is open.
		# Keep the missing row editable so the player can remove it from
		# the new-colony draft. Apply still validates every enabled module.
		if choices.has(id) or selection[id]:
			choices[id] = selection[id]
	_open(choices, false, result.ok)


## The loader has already checked versions and resolved legacy behavior.
## Do not fill missing entries from today's installation or global settings.
func open_for_save(selection: Dictionary) -> void:
	for id in selection:
		if not id is String or not selection[id] is bool or (not Mods.INSTALLED.has(id) and not Mods.Catalog.valid_id(id)):
			_open({}, true, false)
			return
	_open(selection, true, not selection.is_empty())


func _open(selection: Dictionary, read_only: bool, valid: bool) -> void:
	if not visible:
		_return_focus = get_viewport().gui_get_focus_owner()
	_read_only = read_only
	_draft = selection.duplicate()
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	_title.text = _t("Mod manager", "MOD 管理")
	if read_only:
		_scope.text = _t("Saved mods · Read-only. This colony keeps its own mods.", "存档 MOD · 只读。此殖民地沿用存档中的 MOD 组合。")
	else:
		_scope.text = _t("New colonies only. Existing saves keep their own mods.", "仅用于新建殖民地，不会改变已有存档的 MOD 组合。")
	_back.text = _t("Close", "关闭") if read_only else _t("Cancel", "取消")
	_apply.text = _t("Apply to new colonies", "应用到新档")
	_apply.visible = not read_only
	_apply.disabled = read_only or not valid
	_error.text = _t("Could not verify this mod list.", "无法验证此 MOD 列表。")
	_error.visible = not valid
	var order: Array[Control] = []
	for id: String in _draft:
		var toggle := CheckBox.new()
		toggle.name = "Mod_" + id.replace(".", "_" if id == FOG else "--")
		toggle.clip_text = true
		toggle.tooltip_text = id
		toggle.text = _t("Fog of war", "战争迷雾") if id == FOG else id
		if id == Mods.FINITE_WORLD:
			toggle.text = tr("Finite world (288 × 288)")
		if id == Mods.WOOD_BATCH:
			toggle.text = tr("Batch timber hauling")
		if id == CORRUPTION:
			toggle.text = _t("Corruption", "腐化")
		toggle.custom_minimum_size.y = 48
		toggle.button_pressed = _draft[id]
		toggle.disabled = read_only
		_rows.add_child(toggle)
		var detail := Label.new()
		detail.name = str(toggle.name) + "_Detail"
		detail.add_theme_font_size_override("font_size", 16)
		detail.add_theme_color_override("font_color", Color("b8cfc8"))
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_rows.add_child(detail)
		detail.text = _description(id, _draft[id])
		if not read_only:
			order.append(toggle)
			toggle.toggled.connect(_toggle.bind(id, detail))
	if not read_only:
		_append_downloads(order)
	order.append(_back)
	if not _apply.disabled:
		order.append(_apply)
	show()
	for i in order.size():
		var item := order[i]
		item.focus_previous = item.get_path_to(order[i - 1])
		item.focus_next = item.get_path_to(order[(i + 1) % order.size()])
		item.focus_neighbor_top = item.focus_previous
		item.focus_neighbor_left = item.focus_previous
		item.focus_neighbor_bottom = item.focus_next
		item.focus_neighbor_right = item.focus_next
	order[0].grab_focus()


## Only the waiting desktop launcher can supply a catalog. No URLs, paths
## or executable commands cross this interface. Saved-world lists stay inert.
func _append_downloads(order: Array[Control]) -> void:
	if not OS.has_environment("UF_PACK_OFFERS"):
		return
	var offers: Variant = JSON.parse_string(OS.get_environment("UF_PACK_OFFERS"))
	if not offers is Dictionary:
		return
	for key in offers:
		var button := Button.new()
		button.name = "GetPack_" + str(key)
		button.text = _t("Install / update and restart", "安装或更新并重启") + "   " + str(offers[key])
		button.custom_minimum_size.y = 48
		button.pressed.connect(_request_pack.bind(key))
		_rows.add_child(button)
		order.append(button)


func _request_pack(key: String) -> void:
	if _read_only or not visible:
		return
	var file := FileAccess.open("user://uf-request.json", FileAccess.WRITE)
	if file == null:
		_error.text = _t("Could not request download", "无法提交下载请求")
		_error.show()
		return
	file.store_string(JSON.stringify({"nonce": OS.get_environment("UF_PACK_SESSION"), "name": key}))
	file.close()
	get_tree().quit()


func _toggle(enabled: bool, id: String, detail: Label) -> void:
	_draft[id] = enabled
	detail.text = _description(id, enabled)
	_error.hide()


func _commit() -> void:
	if _read_only or not visible or _apply.disabled:
		return
	var result := Mods.resolve(_draft)
	if not result.ok:
		_error.text = str(result.error).left(180)
		_error.show()
		return
	applied.emit(result.enabled)
	_close()


func _close() -> void:
	if not visible:
		return
	hide()
	if is_instance_valid(_return_focus) and _return_focus.is_visible_in_tree():
		_return_focus.grab_focus()
	closed.emit()


func _input(event: InputEvent) -> void:
	if is_visible_in_tree() and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_close()


func _description(id: String, enabled: bool) -> String:
	var state := _t("Official · Enabled", "官方 MOD · 已启用") if enabled else _t("Official · Disabled", "官方 MOD · 已停用")
	if id == Mods.FINITE_WORLD:
		return state + "\n" + tr("Fixed boundary. Off: the world remains infinite. This choice cannot change after creation.")
	if id == Mods.WOOD_BATCH:
		return state + "\n" + tr("An automatic wood-store trip can pick up one more nearby log pile.")
	if id == CORRUPTION:
		return state + "\n" + _t(
			"Natural and death-spread corruption. Frontier creatures still appear when disabled.",
			"控制自然腐化和怪物死亡扩散的腐化。关闭后，边境怪物仍会出现。")
	if id != FOG:
		var info := Mods.Catalog.read(id, false)
		var data: Variant = info.get("data")
		if not data is Dictionary:
			return str(info.get("error", "Invalid JSON")).left(120)
		var version: Variant = data.get("version")
		var label := _t("Community", "社区 MOD") + (" v%d" % version if Mods._version(version) else "")
		for field in ["plants", "recipes"]:
			var entries: Variant = data.get(field, [])
			if entries is Array and not entries.is_empty() and entries[0] is Dictionary:
				label += " · " + str(entries[0].get("name", "")).strip_escapes().left(20)
				if entries.size() > 1:
					label += " +%d" % (entries.size() - 1)
		if data.has("work_time_factor"):
			label += _t(" · production time ×", " · 生产耗时 ×") + str(data.work_time_factor).left(8)
		if data.get("provider") == "visibility":
			label += _t(" · replaces fog of war", " · 替换战争迷雾")
			if data.get("visibility") is Dictionary and Mods._version(data.visibility.get("radius")):
				label += _t(" · radius %d", " · 视野半径 %d 格") % data.visibility.radius
		if data.get("requires") is Dictionary and not data.requires.is_empty():
			label += _t(" · requires ", " · 需要 ") + ", ".join(data.requires.keys())
		return label.left(120)
	if enabled:
		return state + "\n" + _t("Explore with colonists to reveal terrain and resources.", "跟随殖民者探索，逐步发现地形与资源。")
	return state + _t(" · Without a replacement all loaded areas are visible.", " · 未启用替代视野时，可查看全部已加载区域。")


## Use project translations where provided. Bilingual fallback keeps this
## independently testable until the shared localization table is unlocked.
func _t(key: String, zh: String) -> String:
	var value := tr(key)
	if value == key and TranslationServer.get_locale().begins_with("zh"):
		return zh
	return value
