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
	print("UF_TACTICAL_STOP %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_TACTICAL_STOP passed=%d total=%d" % [passed, total])
	quit(0 if total == 1 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-tactical-stop.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-tactical-stop-") and home.to_lower() == expected.to_lower() \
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
	if not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	TranslationServer.set_locale("en")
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
	await frames(85)
	var actors := game.get_node("Colonists")
	var a: Node2D = actors.get_child(0)
	var b: Node2D = actors.get_child(1)
	var ids: Array = game.call("colonist_ids")
	var a_id: String = str(ids[0])
	var b_id: String = str(ids[1])
	if not await select_card(a_id):
		finish()
		return
	var origin: Vector2i = a.call("world_tile")
	for offset in [Vector2i(4, 0), Vector2i(-4, 0), Vector2i(0, 4), Vector2i(0, -4)]:
		var target: Vector2i = origin + offset
		if int(game.call("issue_combat_position", "rally", target)) == 2 \
				and bool(a.get("has_move_target")) and bool(b.get("has_move_target")):
			break
	if not bool(a.get("has_move_target")) or not bool(b.get("has_move_target")):
		finish()
		return
	var other_goal: Vector2i = b.get("path_goal_tile")
	game.call("debug_move_camera", a.global_position)
	game.call("debug_set_camera_zoom", 2.0)
	await frames(5)
	var point: Vector2 = root.get_canvas_transform() * a.global_position
	await click(point, MOUSE_BUTTON_RIGHT)
	var stop_button := hud.find_child("Action_stop_selected_tactical_move", true, false) as Button
	if stop_button == null or not stop_button.is_visible_in_tree():
		finish()
		return
	await click(stop_button.get_global_rect().get_center())
	check(not bool(a.get("has_move_target")) and a.call("world_tile") == origin
		and game.call("combat_mode", a_id) == "hold" and game.call("selected_colonist_ids") == [a_id]
		and bool(b.get("has_move_target")) and b.get("path_goal_tile") == other_goal
		and game.call("combat_mode", b_id) == "rally", "real context click stops the selected tactical resident only")
	finish()
