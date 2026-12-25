extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Text := preload("res://scripts/ui/player_text.gd")
const GUIDE_FILE := "user://player_guide_seen.json"
const LOCALES := ["en", "zh_CN", "zh_TW", "fr"]
var passed := 0
var total := 0

func _initialize() -> void:
	run.call_deferred()

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func check(ok: bool, label: String) -> void:
	total += 1
	passed += int(ok)
	print("UF_FIRST_MEAL_GUIDE ", "PASS " if ok else "FAIL ", label)

func tap(at: Vector2) -> void:
	for down in [true, false]:
		var event := InputEventScreenTouch.new()
		event.position = at
		event.pressed = down
		event.window_id = root.get_window_id()
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		await frames(2)

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func button(parent: Node, name_: String) -> Button:
	return parent.find_child(name_, true, false) as Button

func touch_button(parent: Node, name_: String) -> bool:
	var b := button(parent, name_)
	if b == null or not b.is_visible_in_tree() or b.disabled:
		return false
	await tap(b.get_global_rect().get_center())
	return true

func finish(expected: int) -> void:
	print("UF_FIRST_MEAL_GUIDE ", passed, "/", total, " viewport=", root.size)
	quit(0 if passed == total and total == expected else 1)

func run() -> void:
	if Guard.exact_home("uf-first-meal-guide.") == "" or FileAccess.file_exists(GUIDE_FILE) or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var opt := OS.get_cmdline_user_args()
	if opt.size() != 1 or opt[0] not in ["740", "844", "900"]:
		quit(2)
		return
	root.size = {"740": Vector2i(740, 416), "844": Vector2i(844, 390), "900": Vector2i(900, 600)}[opt[0]]
	TranslationServer.set_locale("en")
	if change_scene_to_file("res://scenes/menus/main_menu/main_menu.tscn") != OK:
		finish(-1)
		return
	await frames(25)
	if not await touch_button(current_scene, "ColoniesButton"):
		finish(-1)
		return
	await frames(8)
	if not await touch_button(current_scene, "CreateColony"):
		finish(-1)
		return
	for _i in 400:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	if current_scene == null or not current_scene.has_method("session_slot"):
		check(false, "formal fresh colony")
		finish(-1)
		return
	var game := current_scene
	var hud := game.get_node("HUD")
	var guide := hud.get_node("FirstEntryGuide") as Control
	var body := guide.get_node("Body") as Label
	var start := guide.get_node("GuideStartButton") as Button
	await frames(30)
	check(guide.is_visible_in_tree() and hud.call("guide_step_index") == 0 and Text.guide_action(0) == "select",
		"first screen keeps original resident lesson")
	for locale in LOCALES:
		TranslationServer.set_locale(locale)
		await frames(12)
		var box := root.get_visible_rect()
		var content := guide.get_global_rect()
		var caption := body.get_global_rect()
		var start_rect := start.get_global_rect()
		print("GUIDE_GEOMETRY ", locale, " guide=", content, " caption=", caption, " required=", body.get_minimum_size(), " start=", start_rect)
		check(start.is_visible_in_tree() and box.encloses(content) and content.encloses(caption) \
			and content.encloses(start_rect) and not caption.intersects(start_rect) \
			and caption.size.x >= body.get_minimum_size().x and caption.size.y >= body.get_minimum_size().y,
			"%s entire text and Start visible with no overlap" % locale)
		var labels := ["Start playing", "Colonists / Work", "Harvest and Field Orders", "Mark berry harvest", "Build", "Food Bin",
			"Cooking Stove", "Target actions", "Cook 4 meals", "Game menu", "Save and return to main menu"]
		var all := true
		for label in labels:
			all = all and body.text.contains(str(TranslationServer.translate(label)))
		check(all and body.text.contains("1.") and body.text.contains("2.") and body.text.contains("3.")
			and body.text.contains(TranslationServer.translate("Enter: close   F1: controls   N: skip ore step")), "%s exact visible labels and desktop shortcuts" % locale)
	check(not FileAccess.file_exists(GUIDE_FILE) and hud.call("guide_step_index") == 0, "reading and changing language do not write or advance guide")
	TranslationServer.set_locale("zh_CN")
	await frames(8)
	var selected: Array = game.call("selected_colonist_ids")
	await tap(start.get_global_rect().get_center())
	check(not hud.call("guide_visible") and hud.call("guide_step_index") == 0 and game.call("selected_colonist_ids") == selected,
		"touch Start dismisses normally without selecting residents or advancing the lesson")
	var work := button(hud, "ColonistsWorkButton")
	if work == null:
		check(false, "Work is visible immediately after closing guide")
		finish(-1)
		return
	check(work.is_visible_in_tree() and work.text == "殖民者 / 工作" and await touch_button(hud, "ColonistsWorkButton")
		and hud.call("roster_visible"), "first instructed Work button actually opens the existing panel")
	hud.call("close_roster")
	hud.call("reopen_guide")
	await frames(4)
	check(guide.is_visible_in_tree() and hud.call("guide_step_index") == 0 and start.is_visible_in_tree(),
		"existing guide reopens the original initial lesson")
	# Fixture for testing the existing optional action separately, not a claim
	# that these two lessons were completed by moving a resident on the map.
	game.emit_signal("player_action", "select")
	game.emit_signal("player_action", "move")
	await frames(6)
	var skip := button(guide, "GuideSkipMineButton")
	check(skip != null and skip.is_visible_in_tree() and hud.call("guide_step_index") == 2
		and await touch_button(guide, "GuideSkipMineButton") and hud.call("guide_step_index") == 3,
		"touch Skip optional mining advances just the existing ore step")
	if opt[0] == "900":
		await key(KEY_F1)
		var help := bool(hud.call("help_visible"))
		await key(KEY_ENTER)
		var returned := bool(hud.call("guide_visible"))
		await key(KEY_ENTER)
		check(help and returned and not hud.call("guide_visible"), "desktop F1 and Enter shortcuts still work")
		hud.call("reopen_guide")
		game.emit_signal("player_action", "priority")
		await frames(6)
		check(await touch_button(guide, "GuideBuildButton") and (game.call("architect_status") as Dictionary).get("state") == "menu",
			"existing guide Build button opens Architect")
		await key(KEY_ESCAPE)
		await frames(16)
		await key(KEY_B)
		check((game.call("architect_status") as Dictionary).get("state") == "menu", "existing B shortcut still opens Architect")
	finish(17 if opt[0] == "900" else 14)
