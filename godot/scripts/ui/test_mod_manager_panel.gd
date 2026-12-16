extends SceneTree

## Use --resolution 900x600 or 1280x720; append -- --compact for 900x600.
## Scripted input only; not a new game / reload test via the main menu.
const Manager := preload("res://scripts/ui/mod_manager_panel.gd")
const FOG := "uf.fog_of_war"
const THEME := preload("res://resources/themes/unbroken_frontier.tres")

var panel := Manager.new()
var selections: Array[Dictionary] = []
var closes := 0
var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var compact := "--compact" in OS.get_cmdline_user_args()
	var expected := Vector2i(900, 600) if compact else Vector2i(1280, 720)
	if DisplayServer.get_name() == "headless":
		root.size = expected
	var entry := Button.new()
	entry.text = "Mods"
	root.add_child(entry)
	entry.grab_focus()
	panel.theme = THEME
	root.add_child(panel)
	panel.applied.connect(func(enabled: Dictionary) -> void: selections.append(enabled))
	panel.closed.connect(func() -> void: closes += 1)
	await process_frame
	_check(root.size == expected, "requested window size")
	_check(not panel.visible, "starts hidden")
	for locale in ["zh_CN", "en"]:
		TranslationServer.set_locale(locale)
		var before := selections.size()
		var closed_before := closes
		var initial := {FOG: true}
		panel.open_for_new_world(initial)
		await _settle()
		var toggle := _find("Mod_uf_fog_of_war") as CheckBox
		var apply := _find("Apply") as Button
		var back := _find("Back") as Button
		_check(toggle.text == ("战争迷雾" if locale == "zh_CN" else "Fog of war"), "localized row")
		_check(toggle.has_focus() and toggle.button_pressed, "first focus and default on")
		var detail := _find("Mod_uf_fog_of_war_Detail") as Label
		var on_text := detail.text
		var new_scope := (_find("Scope") as Label).text
		_check(root.get_visible_rect().encloses(detail.get_global_rect()), "mod description in view")
		_check(_fits(toggle) and _fits(apply) and _fits(back), "controls fit viewport")
		_check(not apply.get_global_rect().intersects(back.get_global_rect()), "actions separated")
		_key(KEY_SPACE)
		_check(not toggle.button_pressed and initial[FOG], "space changes draft only")
		_check(detail.text != on_text, "effect copy follows draft")
		_key(KEY_TAB)
		_check((_find("Mod_uf--corruption") as CheckBox).has_focus(), "tab moves to next official MOD")
		_key(KEY_TAB)
		var finite := _find("Mod_uf--finite_world") as CheckBox
		_check(finite.has_focus() and not finite.button_pressed, "finite is third official row and defaults off")
		_key(KEY_TAB)
		_check(back.has_focus(), "tab moves to cancel")
		_key(KEY_TAB)
		_check(apply.has_focus(), "tab moves to apply")
		_key(KEY_TAB)
		_check(toggle.has_focus(), "focus wraps inside panel")
		_key(KEY_ESCAPE)
		_check(not panel.visible and entry.has_focus() and selections.size() == before, "escape discards")
		panel.open_for_new_world()
		await _settle()
		toggle = _find("Mod_uf_fog_of_war") as CheckBox
		_check(toggle.button_pressed, "cancel didn't persist")
		_click(toggle)
		_check(not toggle.button_pressed, "pointer toggles fog")
		_click(apply)
		_check(not panel.visible and selections.size() == before + 1 and selections.back() == {FOG: false, "uf.corruption": true, "uf.finite_world": false}, "explicit false applied")
		_check(closes == closed_before + 2 and entry.has_focus(), "closed once per visit")
		panel.open_for_save({FOG: false})
		await _settle()
		toggle = _find("Mod_uf_fog_of_war") as CheckBox
		_check(toggle.disabled and not toggle.button_pressed and not apply.visible, "stored off is read-only")
		_check((_find("Scope") as Label).text != new_scope, "read-only scope is explicit")
		_click(toggle)
		_check(not toggle.button_pressed, "cannot toggle save")
		_key(KEY_TAB)
		_check(back.has_focus(), "read-only focus cannot escape")
		_key(KEY_ENTER)
		_check(not panel.visible and selections.size() == before + 1, "read-only close never applies")
		panel.open_for_save({FOG: true})
		await _settle()
		_check((_find("Mod_uf_fog_of_war") as CheckBox).button_pressed, "other slot retains fog")
		_key(KEY_ESCAPE)
		panel.open_for_save({})
		await _settle()
		_check(_find("Mod_uf_fog_of_war") == null and not apply.visible, "missing save data never gets defaults")
		_key(KEY_ESCAPE)
		panel.open_for_save({FOG: "false"})
		await _settle()
		_check(_find("Mod_uf_fog_of_war") == null and not apply.visible, "invalid save refused")
		_key(KEY_ESCAPE)
		panel.open_for_new_world({FOG: "false"})
		await _settle()
		_check(apply.disabled and _find("Mod_uf_fog_of_war") == null, "invalid draft blocked")
		_key(KEY_ESCAPE)
		panel.open_for_new_world({FOG: false})
		await _settle()
		_check(not (_find("Mod_uf_fog_of_war") as CheckBox).button_pressed, "reopen explicit off")
		_key(KEY_SPACE)
		_key(KEY_TAB)
		_key(KEY_TAB)
		_key(KEY_TAB)
		_key(KEY_TAB)
		_key(KEY_ENTER)
		_check(not panel.visible and selections.size() == before + 2 and selections.back() == {FOG: true, "uf.corruption": true, "uf.finite_world": false}, "keyboard restores fog")
		var missing_id := "test.uninstalled_mod"
		_check(not missing_id in Manager.Mods.Catalog.available(), "removed package fixture is absent")
		var prior := {FOG: false, missing_id: true}
		before = selections.size()
		panel.open_for_new_world(prior)
		await _settle()
		var missing_toggle := _find("Mod_test--uninstalled_mod") as CheckBox
		var missing_detail := _find("Mod_test--uninstalled_mod_Detail") as Label
		_check(missing_toggle != null and missing_toggle.button_pressed and not missing_toggle.disabled,
			"previously enabled missing module remains editable")
		_check(missing_detail != null and missing_detail.text.contains(missing_id),
			"missing file diagnosis identifies module")
		_click(apply)
		_check(panel.visible and selections.size() == before, "still-enabled missing module blocks Apply")
		_key(KEY_ESCAPE)
		_check(prior[missing_id] and selections.size() == before, "Cancel preserves prior selection")
		panel.open_for_new_world(prior)
		await _settle()
		missing_toggle = _find("Mod_test--uninstalled_mod") as CheckBox
		if missing_toggle != null:
			missing_toggle.grab_focus()
			_key(KEY_SPACE)
		_check(missing_toggle != null and not missing_toggle.button_pressed and prior[missing_id],
			"can deselect without editing prior selection")
		_click(apply)
		_check(not panel.visible and selections.size() == before + 1
			and selections.back() == {FOG: false, "uf.corruption": true, "uf.finite_world": false}, "can apply after disabling missing module, retains fog choice")
		panel.open_for_save(prior)
		await _settle()
		missing_toggle = _find("Mod_test--uninstalled_mod") as CheckBox
		_check(missing_toggle != null and missing_toggle.disabled and missing_toggle.button_pressed
			and not apply.visible, "saved choice is not made editable")
		_key(KEY_ESCAPE)
	print("MOD_PANEL ", DisplayServer.get_name(), " ", root.size, " ", checks - failures, "/", checks)
	quit(1 if failures else 0)


func _settle() -> void:
	await process_frame
	await process_frame
	await process_frame


func _find(node_name: String) -> Control:
	return panel.find_child(node_name, true, false) as Control


func _fits(item: Control) -> bool:
	return item.is_visible_in_tree() and item.size.y >= 44 and root.get_visible_rect().encloses(item.get_global_rect())


func _key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.pressed = down
		root.push_input(event, true)


func _click(item: Control) -> void:
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = item.get_global_rect().get_center()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		root.push_input(event, true)


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error("MOD_PANEL: " + label)
