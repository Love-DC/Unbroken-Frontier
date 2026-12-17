extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	if pressed:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if dragging else 0
	root.push_input(event, true)
	await process_frame

func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, shift := false) -> void:
	await motion(at, at)
	await button(at, which, true, shift)
	await button(at, which, false, shift)

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("GROUP_INPUT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_GUIDE_START_BUTTON passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 9 else 1)

func inside(outer: Rect2, inner: Rect2) -> bool:
	return outer.encloses(inner)

func layout_ok(guide: Control, start: Button) -> bool:
	var button_rect := start.get_global_rect()
	var body := guide.get_node("Body") as Label
	return inside(root.get_visible_rect(), button_rect) and inside(guide.get_global_rect(), button_rect) \
		and not body.get_global_rect().intersects(button_rect)

func run() -> void:
	if DisplayServer.get_name() != "X11" or Guard.exact_home("uf-guide-start.") == "" \
			or FileAccess.file_exists("user://player_guide_seen.json"):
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
	if not check(await menu_button("CreateColony"), "fresh player enters via official menus"):
		finish()
		return
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	# Hold the real world still to make a click leaking behind the modal visible
	# in the selection/path ledgers instead of confusing it with auto work.
	game.call("set_simulation_paused", true)
	TranslationServer.set_locale("en")
	await frames(16)
	var guide := hud.get_node("FirstEntryGuide") as Control
	var start := guide.get_node_or_null("GuideStartButton") as Button
	if not check(guide.is_visible_in_tree() and start != null and start.is_visible_in_tree()
			and start.text == "Start playing" and layout_ok(guide, start), "English first screen has actionable Start, not over text"):
		finish()
		return
	TranslationServer.set_locale("zh_CN")
	await frames(6)
	check(start.text == "开始游戏" and layout_ok(guide, start), "Simplified Chinese button and text fit in the same narrow panel")
	var picked: Array = game.call("selected_colonist_ids")
	var inspect: Dictionary = game.call("inspect_target")
	var actors: Node = game.get_node("Colonists")
	var actor: Node = actors.get_child(0)
	var path: Vector2i = actor.get("path_goal_tile")
	await click(start.get_global_rect().get_center())
	check(not hud.call("guide_visible") and FileAccess.file_exists("user://player_guide_seen.json"),
		"native click dismisses and writes the original seen state")
	check(game.call("selected_colonist_ids") == picked and game.call("inspect_target") == inspect
		and actor.get("path_goal_tile") == path and not hud.call("context_menu_open"),
		"button click does not reach world selection, context or commands")
	var build := hud.find_child("BuildButton", true, false) as Button
	if not check(build != null and build.is_visible_in_tree(), "Build immediately appears after mouse dismissal"):
		finish()
		return
	await click(build.get_global_rect().get_center())
	check((game.call("architect_status") as Dictionary).get("state") == "menu", "same mouse player can immediately open Build")
	await click(Vector2(760, 350), MOUSE_BUTTON_RIGHT)
	var pause_button := hud.find_child("PauseButton", true, false) as Button
	if pause_button != null and pause_button.is_visible_in_tree():
		await click(pause_button.get_global_rect().get_center())
	check(not game.call("is_simulation_paused"), "original mouse time toggle works after guide")
	game.call("set_simulation_paused", true)
	hud.call("reopen_guide")
	await frames(4)
	var keyboard_focus := start.has_focus()
	await key(KEY_SPACE)
	var space_ok: bool = not hud.call("guide_visible")
	hud.call("reopen_guide")
	await frames(4)
	await key(KEY_ENTER)
	check(keyboard_focus and space_ok and not hud.call("guide_visible"),
		"focused button accepts Space; existing Enter still dismisses (focus=%s space=%s)" % [keyboard_focus, space_ok])
	finish()
