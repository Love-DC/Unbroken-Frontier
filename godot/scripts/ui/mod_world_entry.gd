extends "res://addons/maaacks_game_template/base/nodes/menus/main_menu/main_menu.gd"

const RuleSnapshot := preload("res://scripts/rules/official_mod_save.gd")
const BoundsSnapshot := preload("res://scripts/world/world_bounds_save.gd")

## Enable on the scene only alongside the matching ColonyWorld consumer.
## Inert for older builds and for the existing isolated --uf-save-slot harness.
@export var world_launch_version := 0

const Launch := preload("res://scripts/rules/world_launch.gd")
const Catalog := preload("res://scripts/rules/module_catalog.gd")
const PanelScript := preload("res://scripts/ui/mod_manager_panel.gd")
var _enabled := {}
var _active := false
var _continuing := false
var _choose_existing := false
var _launching := false
var _mods: Button
var _colonies: Button
var _panel: PanelScript
var _picker: ColorRect
var _return_to: Button
var _fog_request: Dictionary = {}
var _fog_reading := false
var _fog_serial := 0



func _ready() -> void:
	super._ready()
	Launch.clear(get_tree().root)
	if world_launch_version != Launch.VERSION or get_game_scene_path().is_empty():
		return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-save-slot="):
			return
	_active = true
	# Match the existing locale helper's Start/Continue label. Continue is
	# always strict, even when the save is linked, unreadable or corrupt.
	_continuing = Launch.Save.new(Launch.DEFAULT).has_save_file()
	if not _continuing:
		var listing := Launch.list_existing()
		_choose_existing = not listing.ok or not listing.slots.is_empty()
	var box: BoxContainer = menu_buttons_box_container
	box.add_theme_constant_override("separation", 8)
	box.offset_top = -184
	box.offset_bottom = 184
	_colonies = _button(box, "ColoniesButton", "", _open_colonies)
	_mods = _button(box, "ModsButton", "", _open_mods)
	box.move_child(_colonies, 1)
	box.move_child(_mods, 2)
	_labels()
	_panel = PanelScript.new()
	_panel.name = "ModManager"
	add_child(_panel)
	_panel.applied.connect(func(enabled: Dictionary) -> void: _enabled = enabled.duplicate())
	_panel.closed.connect(_restore_menu)
	resized.connect(_fit_menu_to_height)
	_fit_menu_to_height()


func _fit_menu_to_height() -> void:
	# Only the shipped menu changes at short landscape heights. Keep the
	# template's original controls, focus order and confirmation callbacks.
	var compact := size.y < 520.0
	var title_margin: MarginContainer = $MenuContainer/TitleMargin
	var title: Label = $MenuContainer/TitleMargin/TitleContainer/TitleLabel
	var subtitle_margin: MarginContainer = $MenuContainer/SubTitleMargin
	var buttons_margin: MarginContainer = $MenuContainer/MenuButtonsMargin
	title_margin.add_theme_constant_override("margin_top", 6 if compact else 44)
	title.add_theme_font_size_override("font_size", 34 if compact else 56)
	title.offset_bottom = 47.0 if compact else 74.0
	subtitle_margin.add_theme_constant_override("margin_top", 37 if compact else 152)
	buttons_margin.add_theme_constant_override("margin_top", 64 if compact else 136)
	var box: BoxContainer = menu_buttons_box_container
	var rows := 0
	var minimum_height := 0.0
	for child in box.get_children():
		var item := child as Button
		item.custom_minimum_size.y = 48.0 if compact else 0.0
		if compact:
			item.add_theme_font_size_override("font_size", 16)
		else:
			item.remove_theme_font_size_override("font_size")
		if item.visible:
			minimum_height += item.get_combined_minimum_size().y
			rows += 1
	# Leave a gap between touch targets where the viewport allows it.
	var separation := 8
	var half_height := 184.0
	if compact:
		separation = clampi(floori((size.y - 72.0 - minimum_height) / maxi(1, rows - 1)), 0, 4)
		half_height = ceilf((minimum_height + maxi(0, rows - 1) * separation) * 0.5)
	box.add_theme_constant_override("separation", separation)
	box.offset_top = -half_height
	box.offset_bottom = half_height


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_instance_valid(_mods):
		_labels()


func _labels() -> void:
	_colonies.text = _t("New / Load Colony", "新建 / 载入殖民地")
	_mods.text = _t("Manage Mods", "MOD 管理")
	if _choose_existing:
		# The legacy locale helper also sets the primary label on language changes.
		_update_primary_label.call_deferred()


func _update_primary_label() -> void:
	new_game_button.text = _t("Continue Colony", "继续殖民地")


func _t(key: String, zh: String) -> String:
	var value := tr(key)
	return zh if value == key and TranslationServer.get_locale().begins_with("zh") else value


func _button(parent: Control, id: String, label: String, action: Callable) -> Button:
	var item := Button.new()
	item.name = id
	item.text = label
	item.pressed.connect(action)
	parent.add_child(item)
	return item


func _busy() -> bool:
	return _launching or sub_menu != null or exit_confirmation.visible \
		or _picker != null or (_panel != null and _panel.visible)


func new_game() -> void:
	if not _active:
		super.new_game()
	elif not _busy():
		if _choose_existing:
			_open_colonies(new_game_button)
		else:
			_return_to = new_game_button
			_launch(Launch.DEFAULT if _continuing else "", true)


func _input(event: InputEvent) -> void:
	if _picker != null:
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			_close_picker()
		return
	if not _launching and (_panel == null or not _panel.visible):
		super._input(event)


func _open_mods() -> void:
	if _busy():
		return
	_return_to = _mods
	menu_buttons_box_container.hide()
	_panel.open_for_new_world(_enabled)


func _restore_menu() -> void:
	menu_buttons_box_container.show()
	_return_to.grab_focus()


func _close_picker() -> void:
	_picker.hide()
	_picker.queue_free()
	_picker = null
	_restore_menu()


func _open_colonies(source: Button = null) -> void:
	if _busy():
		return
	_return_to = source if source != null else _colonies
	var listing := Launch.list_existing()
	if not listing.ok:
		_error(listing.error)
		return
	var content := _card(_t("Colonies", "殖民地"))
	var create := _button(content, "CreateColony", _t("New Colony", "新建殖民地"), _launch.bind("", false))
	var hint := Label.new()
	hint.text = _t("New colonies use your MOD selection. Saves keep their own.", "新建使用本次 MOD 选择，旧档保留各自的组合。")
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(hint)
	var summary := Label.new()
	summary.name = "SaveRuleSummary"
	summary.text = _t("Point to or focus a save to see its rules.", "指向或选中存档可查看其规则。")
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(summary)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	content.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(rows)
	var initial_focus := create
	for slot in listing.slots:
		var label := Launch.display_slot_name(slot)
		var load_button := _button(rows, "Load_" + slot, _t("Load: %s", "载入：%s") % label, _launch.bind(slot, false))
		var show_summary := func() -> void:
			_request_fog_summary(summary, slot, label)
		load_button.focus_entered.connect(show_summary)
		load_button.mouse_entered.connect(show_summary)
		if source == new_game_button and initial_focus == create:
			initial_focus = load_button
	var folder_status := Label.new()
	folder_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	folder_status.hide()
	content.add_child(folder_status)
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 8)
	content.add_child(footer)
	if not listing.slots.is_empty() and not Launch.local_save_folder().is_empty():
		var open_folder := _button(footer, "OpenSaveFolder", _t("Open Save Folder", "打开存档文件夹"),
			_show_save_folder.bind(folder_status))
		var backup_hint := _t("For a manual backup, copy the entire colony subfolder.",
			"手动备份请复制整个殖民地子文件夹。")
		open_folder.tooltip_text = backup_hint
		hint.text += "\n" + backup_hint
	_button(footer, "Back", _t("Back", "返回"), _close_picker)
	initial_focus.grab_focus()


func _show_save_folder(status: Label) -> void:
	var folder := Launch.local_save_folder()
	if not folder.is_empty() and OS.shell_open(folder) == OK:
		status.hide()
		return
	status.text = _t("Could not open the local save folder. No save was changed.", "无法打开本机的存档文件夹，未修改任何存档。")
	status.show()


## Informational only. Inspect one bounded save on demand, not every save
## while opening the list. Continue still performs full validation itself.
func _request_fog_summary(summary: Label, slot: String, label: String) -> void:
	_fog_serial += 1
	_fog_request = {"summary": weakref(summary), "slot": slot, "label": label, "serial": _fog_serial}
	summary.text = label + " — " + _t("Reading save rules…", "正在读取存档规则…")
	if not _fog_reading:
		_run_fog_requests.call_deferred()


func _run_fog_requests() -> void:
	# Focus can queue this call in the same frame that Continue removes the menu.
	if not is_inside_tree():
		_fog_request.clear()
		return
	if _fog_reading or _fog_request.is_empty():
		return
	_fog_reading = true
	var request := _fog_request
	_fog_request = {}
	var reply := {}
	var task := WorkerThreadPool.add_task(_read_fog_summary.bind(request.slot, reply))
	_poll_fog_task(get_tree(), task, _finish_fog_request.bind(request, reply))


## This poll belongs to SceneTree, not the menu node. Always reap the task,
## even if Leave/Continue has destroyed the menu and invalidated its callback.
static func _poll_fog_task(tree: SceneTree, task: int, done: Callable) -> void:
	if not WorkerThreadPool.is_task_completed(task):
		tree.create_timer(0.01).timeout.connect(_poll_fog_task.bind(tree, task, done))
		return
	WorkerThreadPool.wait_for_task_completion(task)
	if done.is_valid():
		done.call()


func _finish_fog_request(request: Dictionary, reply: Dictionary) -> void:
	_fog_reading = false
	if not is_inside_tree():
		_fog_request.clear()
		return
	var label: Label = request.summary.get_ref()
	if request.serial == _fog_serial and is_instance_valid(label) and is_instance_valid(_picker) and _picker.is_ancestor_of(label):
		var rules: Dictionary = reply.get("rules", {})
		var value := _t("Fog of war: unknown", "战争迷雾：无法读取")
		var corruption := _t("Corruption: unknown", "腐化：无法读取")
		var extent := _t("World size: unknown", "世界范围：无法读取")
		if not rules.is_empty():
			value = _t("Fog of war: on", "战争迷雾：开启") if rules.fog else _t("Fog of war: off", "战争迷雾：关闭")
			corruption = _t("Corruption: on", "腐化：开启") if rules.corruption else _t("Corruption: off", "腐化：关闭")
			extent = _t("World size: finite (288 × 288)", "世界范围：有限（288 × 288）") if rules.finite else _t("World size: infinite", "世界范围：无限")
		label.text = "%s — %s · %s · %s" % [request.label, value, corruption, extent]
	_run_fog_requests()


static func _read_fog_summary(slot: String, reply: Dictionary) -> void:
	reply["rules"] = _saved_world_rules(slot)


static func _saved_world_rules(slot: String) -> Dictionary:
	const MAX_SUMMARY_BYTES := 8 * 1024 * 1024
	if not Launch._has_world(Launch._root(false), slot):
		return {}
	var file := FileAccess.open(Launch.Save.new(slot).save_path(), FileAccess.READ)
	if file == null:
		return {}
	var length := file.get_length()
	if length <= 0 or length > MAX_SUMMARY_BYTES:
		return {}
	var raw := file.get_buffer(length)
	if raw.size() != length:
		return {}
	var json := JSON.new()
	if json.parse(raw.get_string_from_utf8()) != OK:
		return {}
	var data: Variant = json.data
	if not data is Dictionary or data.get("format") != Launch.Save.FORMAT:
		return {}
	var extent := BoundsSnapshot.from_world(data)
	if not extent.ok:
		return {}
	var finite: bool = extent.bounds != null
	if finite and extent.payload != BoundsSnapshot.encode_finite(Launch.Save.FINITE_FIRST, Launch.Save.FINITE_STOP).payload:
		return {}
	var rules := RuleSnapshot.from_world(data)
	if not rules.ok:
		return {}
	return {"fog": rules.enabled["uf.fog_of_war"], "corruption": rules.enabled[RuleSnapshot.CORRUPTION], "finite": finite}


static func _saved_fog_choice(slot: String) -> int:
	var rules := _saved_world_rules(slot)
	return -1 if rules.is_empty() else int(rules.fog)


func _card(title: String) -> VBoxContainer:
	menu_buttons_box_container.hide()
	_picker = ColorRect.new()
	_picker.name = "ColonyDialog"
	_picker.color = Color(0.02, 0.04, 0.06, 0.80)
	_picker.z_index = 10
	add_child(_picker)
	_picker.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	_picker.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var card := PanelContainer.new()
	center.add_child(card)
	var resize := func() -> void:
		card.custom_minimum_size = Vector2(minf(610, size.x - 32), minf(440, size.y - 32))
	_picker.resized.connect(resize)
	resize.call()
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 12)
	card.add_child(content)
	var heading := Label.new()
	heading.text = title
	heading.add_theme_font_size_override("font_size", 28)
	content.add_child(heading)
	return content


func _error(reason: String, module_detail: String = "", slot: String = "") -> void:
	if _picker != null:
		_close_picker()
	var content := _card(_t("Cannot open colony", "无法进入殖民地"))
	var detail := Label.new()
	detail.name = "ColonyErrorDetail"
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var retry_save := reason == "modules" and not slot.is_empty()
	match reason:
		Launch.Save.INCOMPLETE_BUNDLE:
			detail.text = _t("Part of this save is missing. Restore the entire colony folder from a complete backup, or load another colony.",
				"此存档缺少部分文件。请从完整备份恢复整个殖民地存档文件夹，或载入其他殖民地。")
		"missing", "invalid":
			detail.text = _t("The save is missing or invalid. Nothing was overwritten.", "存档缺失或损坏，未覆盖任何存档。")
		"full":
			detail.text = _t("No free colony slot. Existing saves were preserved.", "没有可用的殖民地槽位，已有存档均已保留。")
		"modules":
			if retry_save:
				detail.text = _t("This save uses its own MODs. Restore the original MOD files and retry. No need to enable them in Manage Mods.",
					"此存档使用自己的 MOD。请恢复原来的 MOD 文件后重试，无需在 MOD 管理中重新勾选。")
			else:
				detail.text = _t("Check installed MODs before starting.", "请检查已安装的 MOD 后重试。")
			if not module_detail.is_empty():
				detail.text += "\n" + module_detail.left(160)
		"scene":
			detail.text = _t("Could not open the game scene.", "无法加载游戏场景。")
		_:
			detail.text = _t("Check access to the save folder and try again.", "请检查存档目录的读写权限后重试。")
	content.add_child(detail)
	if retry_save:
		var location := Label.new()
		location.text = _t("Local MOD folder (select and copy the path):", "本地 MOD 目录（可选中并复制路径）：")
		content.add_child(location)
		var path := LineEdit.new()
		path.name = "ModRecoveryFolder"
		path.text = ProjectSettings.globalize_path(Catalog.ROOT)
		path.editable = false
		path.select_all_on_focus = true
		path.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		content.add_child(path)
		_button(content, "CopyModRecoveryFolder", _t("Copy MOD folder path", "复制 MOD 目录路径"),
			func() -> void: DisplayServer.clipboard_set(path.text))
		_button(content, "RetrySave", _t("Retry This Save", "重试此存档"), _launch.bind(slot, false))
	if reason in ["missing", "invalid"] and not slot.is_empty() and not _other_existing_slots(slot).is_empty():
		_button(content, "ChooseOtherSave", _t("Choose Another Colony Save", "选择其他殖民地存档"),
			_choose_other_save.bind(slot))
	_button(content, "Back", _t("Back", "返回"), _close_picker).grab_focus()


## Recovery is only a new route to the ordinary explicit load action. The
## listing is read-only and never claims that every listed save is healthy.
func _other_existing_slots(failed_slot: String) -> Array[String]:
	var result: Array[String] = []
	var listing := Launch.list_existing()
	if listing.ok:
		for candidate: String in listing.slots:
			if candidate != failed_slot:
				result.append(candidate)
	return result


func _choose_other_save(failed_slot: String) -> void:
	if _picker == null or _launching:
		return
	var slots := _other_existing_slots(failed_slot)
	if slots.is_empty():
		# Another process may remove a save while this menu is open. Leave
		# the original error and Back action usable; never start a new save.
		var button := _picker.find_child("ChooseOtherSave", true, false) as Button
		if button != null:
			button.disabled = true
		return
	_close_picker()
	var content := _card(_t("Other Colony Saves", "其他殖民地存档"))
	var scroller := ScrollContainer.new()
	scroller.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroller.follow_focus = true
	content.add_child(scroller)
	var rows := VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroller.add_child(rows)
	for slot in slots:
		var label := Launch.display_slot_name(slot)
		_button(rows, "Load_" + slot, _t("Load: %s", "载入：%s") % label, _launch.bind(slot, false))
	_button(content, "Back", _t("Back", "返回"), _close_picker).grab_focus()


func _launch(slot: String, prefer_default: bool) -> void:
	if _launching:
		return
	var tree := get_tree()
	var result := Launch.stage_new(tree.root, _enabled, prefer_default) if slot.is_empty() \
		else Launch.stage_continue(tree.root, slot)
	if not result.ok:
		_error(result.error, result.get("detail", ""), slot)
		return
	_launching = true
	# The template's async loader has no failure callback. Use a checked
	# transition here so a failed request cannot leak into the next launch.
	if _change_world() != OK:
		_launching = false
		Launch.clear(tree.root)
		_error("scene")


func _change_world() -> Error:
	return get_tree().change_scene_to_file(get_game_scene_path())
