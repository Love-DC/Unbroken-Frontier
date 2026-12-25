extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const IDS := ["NewGameButton", "ColoniesButton", "ModsButton", "OptionsButton", "CreditsButton", "ExitButton"]
const LOCALES := ["en", "zh_CN", "zh_TW", "fr"]
var total := 0
var passed := 0
var exited := 0

func _initialize() -> void:
	run.call_deferred()

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func check(good: bool, label: String) -> void:
	total += 1
	passed += int(good)
	print("UF_MENU_FIT ", "PASS " if good else "FAIL ", label)

func button(parent: Node, id: String) -> Button:
	return parent.find_child(id, true, false) as Button if is_instance_valid(parent) else null

func tap(pos: Vector2) -> void:
	for down in [true, false]:
		var e := InputEventScreenTouch.new()
		e.position = pos
		e.pressed = down
		e.window_id = root.get_window_id()
		Input.parse_input_event(e)
		Input.flush_buffered_events()
		await frames(2)

func press(parent: Node, id: String) -> bool:
	var b := button(parent, id)
	if b == null or b.disabled or not b.is_visible_in_tree() or not root.get_visible_rect().encloses(b.get_global_rect()):
		return false
	await tap(b.get_global_rect().get_center())
	await frames(6)
	return true

func key(code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = down
		root.push_input(e, true)
		await process_frame

func wait_in_game() -> bool:
	for _i in 400:
		if current_scene != null and current_scene.has_method("session_slot"):
			await frames(10)
			return not current_scene.call("load_failed")
		await process_frame
	return false

func geometry(menu: Control) -> bool:
	var all := true
	var before := Rect2()
	var profile := []
	for id in IDS:
		var item := button(menu, id)
		if item == null or not item.is_visible_in_tree():
			return false
		var rect := item.get_global_rect()
		profile.append("%s=%s" % [id, rect])
		all = all and root.get_visible_rect().encloses(rect) and rect.size.y >= 44.0 and not rect.intersects(before)
		before = rect
	print("UF_MENU_GEOMETRY ", TranslationServer.get_locale(), " ", root.size, " ", profile)
	return all

func finish() -> void:
	print("UF_MENU_FIT RESULT ", passed, "/", total, " viewport=", root.size)
	quit(0 if total > 0 and passed == total else 1)

func run() -> void:
	if Guard.exact_home("uf-main-menu-fit.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var opts := OS.get_cmdline_user_args()
	var sizes := {"360": Vector2i(640, 360), "500": Vector2i(844, 500), "740": Vector2i(740, 416), "844": Vector2i(844, 390), "900": Vector2i(900, 600)}
	if opts.is_empty() or not sizes.has(opts[0]):
		quit(2)
		return
	var original: Vector2i = sizes[opts[0]]
	root.size = original
	change_scene_to_file(MENU)
	await frames(28)
	var menu := current_scene as Control
	if menu == null or not is_instance_valid(button(menu, "ExitButton")):
		quit(2)
		return
	for loc in LOCALES:
		TranslationServer.set_locale(loc)
		await frames(8)
		check(geometry(menu), "%s all six buttons fit and have separate 44px minimum targets" % loc)
	if "--geometry" in opts:
		finish()
		return
	TranslationServer.set_locale("zh_CN")
	if "--settings" in opts:
		await press(menu, "OptionsButton")
		await frames(35)
		var settings := menu.get("sub_menu") as Control
		if settings != null:
			var b: Button = settings.get("close_button")
			print("UF_MENU_SETTINGS_BASE rect=", b.get_global_rect(), " viewport=", root.get_visible_rect(), " panel=", settings.get_global_rect())
		quit(0)
		return
	root.size = Vector2i(900, 600) if original.x < 900 else Vector2i(844, 390)
	await frames(10)
	check(geometry(menu), "resize crosses compact/desktop layouts")
	root.size = original
	await frames(10)
	check(geometry(menu), "resize back restores in-bounds touch targets")
	menu.set("signal_game_exit", true)
	menu.connect("game_exited", func(): exited += 1)
	var exit_popup := menu.find_child("ExitConfirmation", true, false) as Control
	check(await press(menu, "ExitButton") and exit_popup.is_visible_in_tree() and exited == 0,
		"actual touch Exit opens confirmation without quitting")
	check(await press(exit_popup, "CloseButton") and not exit_popup.is_visible_in_tree() and exited == 0,
		"actual touch Cancel closes confirmation and does not quit")
	await key(KEY_ESCAPE)
	check(exit_popup.is_visible_in_tree() and exited == 0 and await press(exit_popup, "CloseButton"),
		"desktop Esc still opens the original confirmation")
	var primary := button(menu, "NewGameButton")
	primary.grab_focus()
	await key(KEY_TAB)
	check(root.gui_get_focus_owner() == button(menu, "ColoniesButton"), "Tab follows original control order")
	check(await press(menu, "OptionsButton") and is_instance_valid(menu.get("sub_menu")), "actual touch opens Settings")
	var settings := menu.get("sub_menu") as Control
	var settings_close: Button = settings.get("close_button") if settings != null else null
	var closed := false
	if settings_close != null:
		print("UF_MENU_SETTINGS Back=", settings_close.get_global_rect(), " viewport=", root.get_visible_rect(), " path=", settings_close.get_path())
		if root.get_visible_rect().encloses(settings_close.get_global_rect()):
			await tap(settings_close.get_global_rect().get_center())
			await frames(12)
			closed = not is_instance_valid(menu.get("sub_menu"))
	if not closed and is_instance_valid(menu.get("sub_menu")):
		await key(KEY_ESCAPE)
		await frames(12)
	check(not is_instance_valid(menu.get("sub_menu")), "Settings can return to the original menu")
	print("UF_MENU_SETTINGS touch_back=", closed)
	var has_picker := await press(menu, "ColoniesButton") and is_instance_valid(button(menu, "CreateColony"))
	check(has_picker, "New / Load Colony opens formal picker")
	if not has_picker:
		finish()
		return
	var picker := menu.get("_picker") as Control
	var back := button(picker, "Back")
	if back != null:
		print("UF_MENU_PICKER_BACK rect=", back.get_global_rect(), " focus=", root.gui_get_focus_owner())
	var back_pressed := await press(picker, "Back")
	var picker_closed := not is_instance_valid(menu.get("_picker"))
	print("UF_MENU_PICKER_BACK pressed=", back_pressed, " closed=", picker_closed, " focus=", root.gui_get_focus_owner())
	check(back_pressed and picker_closed and root.gui_get_focus_owner() == button(menu, "ColoniesButton"),
		"Back from picker restores focus to the existing button")
	if not picker_closed:
		await key(KEY_ESCAPE)
		await frames(8)
	var prompted := await press(menu, "ExitButton") and exit_popup.is_visible_in_tree() and exited == 0
	var confirm := button(exit_popup, "ConfirmButton")
	if confirm != null:
		print("UF_MENU_CONFIRM rect=", confirm.get_global_rect(), " popup=", exit_popup.is_visible_in_tree(), " prompted=", prompted, " signals=", exited)
	var confirmed := prompted and await press(exit_popup, "ConfirmButton")
	print("UF_MENU_CONFIRM pressed=", confirmed, " signals=", exited)
	check(confirmed and exited == 1, "one explicit Confirm dispatches exactly one actual exit signal")
	# Exit is intercepted by the template's own signal option above so the
	# same run can verify new-game and existing-save entry routes.
	change_scene_to_file(MENU)
	await frames(28)
	menu = current_scene as Control
	var entered := await press(menu, "ColoniesButton") and await press(menu, "CreateColony") and await wait_in_game()
	check(entered, "actual touch can create and enter a fresh colony")
	if not entered:
		finish()
		return
	var slot: String = current_scene.call("session_slot")
	var save: Dictionary = current_scene.call("player_save")
	check(bool(save.get("ok", false)) and not slot.is_empty(), "prepare a real isolated save for Continue")
	change_scene_to_file(MENU)
	await frames(28)
	menu = current_scene as Control
	TranslationServer.set_locale("zh_CN")
	await frames(10)
	check(button(menu, "NewGameButton").text == TranslationServer.translate("Continue Colony") and geometry(menu),
		"returning player sees fully visible Continue")
	check(await press(menu, "NewGameButton") and await press(menu, "Load_" + slot) and await wait_in_game()
		and current_scene.call("session_slot") == slot, "actual touch Continue loads the same save")
	finish()
