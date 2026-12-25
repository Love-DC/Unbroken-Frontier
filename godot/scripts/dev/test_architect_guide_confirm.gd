extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Text := preload("res://scripts/ui/player_text.gd")
const GUIDE_FILE := "user://player_guide_seen.json"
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
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or args[0] not in ["enter", "keypad", "touch"]:
		quit(2)
		return
	var mode: String = args[0]
	root.size = Vector2i(844,390) if mode == "touch" else Vector2i(900,600)
	TranslationServer.set_locale("zh_CN" if mode == "keypad" else "en")
	change_scene_to_file("res://scenes/menus/main_menu/main_menu.tscn")
	await frames(30)
	if not await touch_button(current_scene, "ColoniesButton"):
		finish(-1)
		return
	await frames(10)
	if not await touch_button(current_scene, "CreateColony"):
		finish(-1)
		return
	for _i in 500:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	check(current_scene != null and current_scene.has_method("session_slot"), "genuine fresh colony from formal menu")
	var game := current_scene
	var hud: Node = game.get_node("HUD")
	var guide := hud.get_node("FirstEntryGuide") as Control
	await frames(22)
	# Match the existing guide fixture for prerequisites only. The new
	# colony, Build, confirm, Help and dismissal use actual input.
	game.emit_signal("player_action", "select")
	game.emit_signal("player_action", "move")
	await frames(5)
	if mode == "touch":
		await touch_button(guide, "GuideSkipMineButton")
	else:
		await key(KEY_N)
	game.emit_signal("player_action", "priority")
	await frames(12)
	var step: int = hud.call("guide_step_index")
	check(Text.guide_action(step) == "blueprint" and hud.call("guide_visible")
		and not FileAccess.file_exists(GUIDE_FILE), "step five active; guide never marked seen")
	if mode == "touch":
		await touch_button(guide, "GuideBuildButton")
	else:
		await key(KEY_B)
	await frames(12)
	check(game.call("architect_status").get("state") == "menu" and hud.call("guide_visible"),
		"actual build input opens menu with guide active")
	var count: int = game.call("building_count")
	if mode == "touch":
		var choices: Node = hud.get("_architect_choices")
		var picked: Button = null
		for choice in choices.get_children():
			if choice is Button and choice.has_meta("building_id") and choice.is_visible_in_tree() and not choice.disabled:
				picked = choice
				break
		print("GUIDE_TOUCH_OPTIONS ", choices.get_children().map(func(c): return [str(c.name), c.is_visible_in_tree()]))
		if picked != null:
			var scroll := hud.get("_architect_scroll") as ScrollContainer
			scroll.ensure_control_visible(picked)
			await frames(10)
			var bounds := picked.get_global_rect().intersection(scroll.get_global_rect()).intersection(root.get_visible_rect())
			print("GUIDE_TOUCH_PICK ", picked.name, " row=", picked.get_global_rect(), " scroll=", scroll.get_global_rect(), " hit=", bounds)
			await tap(bounds.get_center())
	else:
		await key(KEY_KP_ENTER if mode == "keypad" else KEY_ENTER)
	await frames(8)
	var info: Dictionary = game.call("architect_status")
	print("GUIDE_CONFIRM mode=", mode, " architect=", info.get("state"),
		" guide=", hud.call("guide_visible"), " seen=", FileAccess.file_exists(GUIDE_FILE),
		" guide_panel=", guide.visible, " selected_type=", info.get("type_id", ""))
	check(info.get("state") == "placing" and hud.call("guide_visible")
		and not FileAccess.file_exists(GUIDE_FILE) and hud.call("guide_step_index") == step
		and game.call("building_count") == count,
		"confirmation chooses placement; guide stays active; no tile is placed")
	if mode != "touch" and info.get("state") == "menu":
		# Demonstrate the old second-key escape hatch without changing the
		# first-key assertion above.
		await key(KEY_KP_ENTER if mode == "keypad" else KEY_ENTER)
		await frames(5)
		print("GUIDE_CONFIRM second=", game.call("architect_status").get("state"),
			" guide=", hud.call("guide_visible"), " seen=", FileAccess.file_exists(GUIDE_FILE))
	await key(KEY_ESCAPE)
	await key(KEY_ESCAPE)
	await frames(8)
	check(game.call("architect_status").get("state") == "closed", "Esc backs out of placing and Architect")
	# A failed baseline prematurely closed its guide. Enter from Controls
	# Help reopens the step so the unaffected keyboard contract can still run.
	if not hud.call("guide_visible"):
		await key(KEY_F1)
		await key(KEY_ENTER)
	var seen_before_help := FileAccess.file_exists(GUIDE_FILE)
	await key(KEY_F1)
	var opened: bool = hud.call("help_visible")
	await key(KEY_ENTER)
	check(opened and not hud.call("help_visible") and hud.call("guide_visible")
		and hud.call("guide_step_index") == step
		and FileAccess.file_exists(GUIDE_FILE) == seen_before_help,
		"Controls Help retains priority and Enter returns to the same lesson")
	await key(KEY_ENTER)
	check(not hud.call("guide_visible") and FileAccess.file_exists(GUIDE_FILE),
		"without any Architect menu, Enter still dismisses the guide")
	finish(7)
