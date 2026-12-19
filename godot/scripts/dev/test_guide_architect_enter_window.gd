extends "res://scripts/dev/test_exact_roof_repair_menu.gd"

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("GUIDE_ARCHITECT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok


func finish() -> void:
	print("UF_GUIDE_ARCHITECT passed=%d total=%d" % [passed, total])
	quit(0 if total == 3 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-guide-architect")


func key(code: Key) -> void:
	for state in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = state
		root.push_input(event, true)
		await frames(3)


func run() -> void:
	if not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(20)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		finish()
		return
	for _i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	TranslationServer.set_locale("en")
	await frames(45)
	var original_step: int = hud.call("guide_step_index")
	var guide := hud.find_child("FirstEntryGuide", true, false) as Control
	if not bool(hud.call("guide_visible")) or guide == null:
		finish()
		return
	var body := guide.get_node("Body") as Label
	var start := guide.find_child("GuideStartButton", true, false) as Button
	if start == null or not start.has_focus():
		finish()
		return
	await key(KEY_B)
	await frames(12)
	var architect: Dictionary = game.call("architect_status")
	if architect.get("state") != "menu" or body.text.contains("Enter: close"):
		finish()
		return
	await key(KEY_ENTER)
	architect = game.call("architect_status")
	if not check(architect.get("state") == "placing" and bool(hud.call("guide_visible"))
			and int(hud.call("guide_step_index")) == original_step,
			"real Enter confirms the Architect row without marking the open guide done"):
		finish()
		return
	await key(KEY_ESCAPE)
	if str(game.call("architect_status").get("state", "")) != "menu":
		finish()
		return
	await key(KEY_KP_ENTER)
	if not check(str(game.call("architect_status").get("state", "")) == "placing"
			and bool(hud.call("guide_visible")) and int(hud.call("guide_step_index")) == original_step,
			"keypad Enter also enters normal placement and does not dismiss the guide"):
		finish()
		return
	await key(KEY_ESCAPE)
	await key(KEY_ESCAPE)
	await frames(12)
	var outside: bool = not bool(game.call("architect_status").get("active", false)) \
		and bool(hud.call("guide_visible")) and body.text.contains("Enter: close")
	await key(KEY_ENTER)
	check(outside and not bool(hud.call("guide_visible")) and not bool(game.call("architect_status").get("active", false)),
		"closing Architect restores the footer and Enter again closes only the guide")
	finish()
