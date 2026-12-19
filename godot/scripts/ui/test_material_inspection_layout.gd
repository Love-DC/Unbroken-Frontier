extends SceneTree

## Narrow projection probe. Uses the real HUD controls in a window without a
## colony, save, or simulated world time.
const HudScript := preload("res://scripts/ui/player_hud.gd")
const Text := preload("res://scripts/ui/player_text.gd")
const Content := preload("res://scripts/rules/active_content.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
var passed := 0
var failed := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-material-inspection-layout"]) \
			or not Guard.exact_native_window("uf-material-inspection-layout"):
		push_error("Material inspection layout requires an isolated 900×600 native window")
		quit(1)
		return
	root.size = Vector2i(900, 600)
	var hud := HudScript.new()
	root.add_child(hud)
	TranslationServer.set_locale("en")
	var prior := Content.swap({"recipes": [
		{"id": "demo.alpha", "name": "WWWWWWWWWWWW", "input": {"ore.copper": 1},
			"output": {"metal.iron": 1}, "seconds": 4.0},
		{"id": "demo.beta", "name": "MMMMMMMMMMMM", "input": {"ore.copper": 1},
			"output": {"metal.iron": 1}, "seconds": 4.0},
	]})
	var body: Label = hud.get("_inspect_body")
	var panel: PanelContainer = hud.get("_inspect_panel")
	var cook: Button = hud.get("_inspect_cook_button")
	var pile := {"kind": "item", "visible": true,
			"items": [{"item_type_id": "ore.copper", "count": 2}]}
	var expected := Text.inspection_lines(pile)
	check(expected.contains("WWWWWWWWWWWW") and expected.contains("MMMMMMMMMMMM")
			and expected.contains("Iron Smelter"), "probe exercises long real material-use output")
	hud.call("_update_inspection", pile)
	await _settle()
	check(root.size == Vector2i(900, 600) and _body_fits(body, panel, expected), "900×600 wraps and fits")
	check(panel.mouse_filter == Control.MOUSE_FILTER_IGNORE and body.mouse_filter == Control.MOUSE_FILTER_IGNORE
			and cook.mouse_filter == Control.MOUSE_FILTER_STOP and not cook.visible,
			"readout passes input and does not show an unrelated action")
	body.add_theme_font_size_override("font_size", 22)
	await _settle()
	check(_body_fits(body, panel, expected), "larger text still fits and every name remains present")
	root.size = Vector2i(1280, 720)
	await _settle()
	check(root.size == Vector2i(1280, 720) and _body_fits(body, panel, expected), "1280×720 reflows")
	hud.call("_update_inspection", {"kind": "building", "visible": true, "can_cook_one": true,
			"id": "fixture.stove", "type": "wood_cookstove"})
	await _settle()
	check(body.autowrap_mode == TextServer.AUTOWRAP_OFF and cook.visible
			and cook.mouse_filter == Control.MOUSE_FILTER_STOP, "building action still owns its own button")
	Content.swap(prior)
	print("Material inspection layout: %d/%d passed" % [passed, passed + failed])
	quit(1 if failed else 0)


func _body_fits(body: Label, panel: PanelContainer, expected: String) -> bool:
	var body_rect := body.get_global_rect()
	var panel_rect := panel.get_global_rect()
	return panel.visible and panel_rect.size.x <= 385.0 and panel_rect.end.x <= root.size.x \
			and panel_rect.encloses(body_rect) and body.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART \
			and body.text == expected and body.get_line_count() > expected.count("\n") + 1 \
			and body.get_visible_line_count() == body.get_line_count()


func _settle() -> void:
	for _frame in 5:
		await process_frame


func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		push_error(label)
