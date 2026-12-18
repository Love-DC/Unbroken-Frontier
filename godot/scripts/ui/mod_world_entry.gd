extends "res://addons/maaacks_game_template/base/nodes/menus/main_menu/main_menu.gd"

## Enable on the scene only alongside the matching ColonyWorld consumer.
## Inert for older builds and for the existing isolated --uf-save-slot harness.
@export var world_launch_version := 0

const Launch := preload("res://scripts/rules/world_launch.gd")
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
	if OS.has_environment("UF_DATA_PACK") or "--uf-menu-probe" in OS.get_cmdline_user_args():
		_check_distribution.call_deferred()


func _check_distribution() -> void:
	var rules := preload("res://scripts/rules/official_mods.gd")
	var probe := "--uf-menu-probe" in OS.get_cmdline_user_args()
	var selection: Variant = {}
	if OS.has_environment("UF_DATA_PACK"):
		var folder := rules.Catalog._folder()
		selection = null
		if folder != null and not folder.is_link("profile.json"):
			var path := folder.get_current_dir().path_join("profile.json")
			selection = JSON.parse_string(FileAccess.get_file_as_string(path))
	var plan := rules.resolve(selection) if selection is Dictionary else {"ok": false, "error": "Invalid MOD profile"}
	if plan.ok:
		_enabled = plan.enabled
		if OS.has_environment("UF_DATA_PACK"):
			_mods.text += " (%d)" % plan.order.size()
			_mods.tooltip_text = "\n".join(plan.order)
	if not probe:
		if not plan.ok:
			push_error(plan.error)
		return
	# The launcher starts this process with disposable APPDATA. Never accept
	# an output path or code from a manifest.
	var nonce := OS.get_environment("UF_PROBE_NONCE")
	if nonce.length() != 32 or not nonce.is_valid_hex_number(false) \
			or not _mods.is_visible_in_tree() or not _colonies.is_visible_in_tree():
		get_tree().quit(2)
		return
	var report := FileAccess.open("user://uf-menu-check.json", FileAccess.WRITE)
	if report == null:
		get_tree().quit(2)
		return
	report.store_string(JSON.stringify({"nonce": nonce, "ok": plan.ok,
			"order": plan.get("order", []), "error": plan.get("error", "")}))
	report.close()
	get_tree().quit(0 if plan.ok else 1)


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
		var label := _t("Default colony", "默认殖民地") if slot == Launch.DEFAULT \
			else _t("Colony %s", "殖民地 %s") % slot.trim_prefix(Launch.PREFIX)
		var load_button := _button(rows, "Load_" + slot, _t("Load: %s", "载入：%s") % label, _launch.bind(slot, false))
		var show_summary := func() -> void:
			_request_fog_summary(summary, slot, label)
		load_button.focus_entered.connect(show_summary)
		load_button.mouse_entered.connect(show_summary)
		if source == new_game_button and initial_focus == create:
			initial_focus = load_button
	_button(content, "Back", _t("Back", "返回"), _close_picker)
	initial_focus.grab_focus()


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
		var fog: int = reply.get("fog", -1)
		var value := _t("Fog of war: unknown", "战争迷雾：无法读取")
		if fog == 1:
			value = _t("Fog of war: on", "战争迷雾：开启")
		elif fog == 0:
			value = _t("Fog of war: off", "战争迷雾：关闭")
		label.text = "%s — %s" % [request.label, value]
	_run_fog_requests()


static func _read_fog_summary(slot: String, reply: Dictionary) -> void:
	reply["fog"] = _saved_fog_choice(slot)


static func _saved_fog_choice(slot: String) -> int:
	const UNKNOWN := -1
	const MAX_SUMMARY_BYTES := 8 * 1024 * 1024
	const FOG := "uf.fog_of_war"
	if not Launch._has_world(Launch._root(false), slot):
		return UNKNOWN
	var file := FileAccess.open(Launch.Save.new(slot).save_path(), FileAccess.READ)
	if file == null:
		return UNKNOWN
	var length := file.get_length()
	if length <= 0 or length > MAX_SUMMARY_BYTES:
		return UNKNOWN
	var raw := file.get_buffer(length)
	if raw.size() != length:
		return UNKNOWN
	var json := JSON.new()
	if json.parse(raw.get_string_from_utf8()) != OK:
		return UNKNOWN
	var data: Variant = json.data
	if not data is Dictionary or data.get("format") != Launch.Save.FORMAT:
		return UNKNOWN
	var raw_version: Variant = data.get("version")
	if not (raw_version is int or raw_version is float):
		return UNKNOWN
	var version := float(raw_version)
	var fog: Variant
	if version in [1.0, 2.0, 3.0, 4.0] and not data.has("official_mods"):
		fog = true
	elif version == 5:
		var snapshot: Variant = data.get("official_mods")
		if not snapshot is Dictionary:
			return UNKNOWN
		var snapshot_version: Variant = snapshot.get("version")
		if not (snapshot_version is int or snapshot_version is float) or not float(snapshot_version) in [1.0, 2.0, 3.0, 4.0]:
			return UNKNOWN
		var enabled: Variant = snapshot.get("enabled")
		if not enabled is Dictionary:
			return UNKNOWN
		if float(snapshot_version) in [3.0, 4.0] and not enabled.get("uf.corruption") is bool:
			return UNKNOWN
		fog = enabled.get(FOG)
	if not fog is bool:
		return UNKNOWN
	return int(fog)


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
		_button(content, "RetrySave", _t("Retry This Save", "重试此存档"), _launch.bind(slot, false))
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
