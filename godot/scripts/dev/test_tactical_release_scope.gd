extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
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
	print("UF_TACTICAL_RELEASE %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_TACTICAL_RELEASE passed=%d total=%d" % [passed, total])
	quit(0 if total == 6 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-tactical-release.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-tactical-release-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func select_card(id: String) -> bool:
	var strip := hud.find_child("ColonistStripPanel", true, false)
	if strip == null:
		return false
	var rows := strip.find_child("Rows", true, false)
	if rows == null:
		return false
	for node: Node in rows.get_children():
		if node is Button and node.get_meta("colonist_id", "") == id and node.is_visible_in_tree():
			await click(node.get_global_rect().get_center())
			return game.call("selected_colonist_ids") == [id]
	return false


func run() -> void:
	print("UF_TACTICAL_STAGE started")
	if not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	print("UF_TACTICAL_STAGE profile_ok")
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	print("UF_TACTICAL_STAGE scene_requested")
	await frames(20)
	if current_scene != null:
		print("UF_TACTICAL_STAGE menu_loaded")
	if not await menu_button("ColoniesButton"):
		finish()
		return
	print("UF_TACTICAL_STAGE colonies_clicked")
	await frames(8)
	TranslationServer.set_locale("zh_CN")
	if not check(await menu_button("CreateColony"), "normal menu opens the two-resident colony"):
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
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	await frames(95)
	var actors := game.get_node("Colonists")
	var a: Node2D = actors.get_child(0)
	var b: Node2D = actors.get_child(1)
	var a_id := str(a.get("stable_id"))
	var b_id := str(b.get("stable_id"))
	# Supply the two in-game Hold statuses at their own tiles so the single
	# actual release click is tested independently of camera/ground targeting.
	check(await select_card(b_id) and int(game.call("issue_combat_position", "hold", b.call("world_tile"))) == 1
		and game.call("combat_mode", b_id) == "hold", "B receives a real in-game Hold order")
	check(await select_card(a_id) and int(game.call("issue_combat_position", "hold", a.call("world_tile"))) == 1
		and game.call("combat_mode", a_id) == "hold" and game.call("combat_mode", b_id) == "hold",
		"A is selected and both residents now have Hold orders")
	var release := hud.find_child("Combat_release", true, false) as Button
	if not check(release != null and release.is_visible_in_tree() and not release.disabled
			and release.text == "解除全体战术命令" and release.tooltip_text.contains("不取消优先工作")
			and root.get_visible_rect().encloses(release.get_global_rect()), "real release button says whom it affects"):
		finish()
		return
	var hold := hud.find_child("Combat_hold", true, false) as Button
	if not check(hold != null and hold.is_visible_in_tree(), "actual button can stage another Hold"):
		finish()
		return
	await click(hold.get_global_rect().get_center())
	var had_pending: bool = str(game.call("combat_pending")) == "hold"
	await click(release.get_global_rect().get_center())
	check(had_pending and game.call("combat_pending") == "" and game.call("selected_colonist_ids") == [a_id]
		and game.call("combat_mode", a_id) == "" and game.call("combat_mode", b_id) == "",
		"actual release click clears the pending instruction and both holds without changing selection")
	finish()
