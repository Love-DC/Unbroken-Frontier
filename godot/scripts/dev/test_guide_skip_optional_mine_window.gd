extends SceneTree

## Official new-colony UI: use the mouse to skip only the optional ore lesson.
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
		event.button_mask = MOUSE_BUTTON_MASK_MIDDLE if which == MOUSE_BUTTON_MIDDLE else (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT)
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
	print("GUIDE_SKIP_MINE %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_GUIDE_SKIP_MINE passed=%d total=%d" % [passed, total])
	quit(0 if passed == 6 and total == 6 else 1)


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-guide-skip-mine.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-guide-skip-mine-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func step() -> int:
	return int(hud.call("guide_step_index"))


func run() -> void:
	if not exact_window() or FileAccess.file_exists("user://player_guide_seen.json") \
		or DirAccess.dir_exists_absolute("user://saves"):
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
	TranslationServer.set_locale("zh_CN")
	await frames(20)
	var guide := hud.get_node("FirstEntryGuide") as Control
	var start := guide.get_node_or_null("GuideStartButton") as Button
	var skip := guide.get_node_or_null("GuideSkipMineButton") as Button
	if not check(guide.is_visible_in_tree() and step() == 0 and start != null \
		and start.is_visible_in_tree() and skip != null and not skip.is_visible_in_tree(),
		"ordinary first entry still has Start and no irrelevant skip"):
		finish()
		return
	var actors := game.get_node("Colonists")
	var actor := actors.get_child(0) as Node2D
	var id := str(actor.get("stable_id"))
	# Frame the pawn outside the centred guide, then use real map input.
	var zoom: float = float(game.call("camera_zoom"))
	var native_hit := false
	var selected := false
	for desired: Vector2 in [Vector2(800, 330), Vector2(815, 215), Vector2(90, 382), Vector2(450, 462)]:
		game.call("debug_move_camera", actor.global_position - (desired - root.get_visible_rect().get_center()) / zoom)
		await frames(8)
		var screen_actor := root.get_canvas_transform() * actor.global_position
		var hit: Dictionary = game.call("world_hit_at_screen", screen_actor)
		if guide.get_global_rect().has_point(screen_actor) or not root.get_visible_rect().has_point(screen_actor) \
			or str(hit.get("kind", "")) != "colonist" or str(hit.get("id", "")) != id:
			continue
		native_hit = true
		await click(screen_actor)
		selected = str(game.call("selected_colonist_id")) == id and step() == 1
		if selected:
			break
	var start_camera: Vector2 = game.call("camera_position")
	var drag_attempted := false
	for edge: Vector2 in [Vector2(805, 320), Vector2(95, 398), Vector2(455, 467), Vector2(803, 260)]:
		if not selected or step() == 2:
			break
		var delta := Vector2(30, 0) if edge.x < 450.0 else Vector2(-24, 6)
		if guide.get_global_rect().has_point(edge) or guide.get_global_rect().has_point(edge + delta):
			continue
		drag_attempted = true
		await motion(edge, edge)
		await button(edge, MOUSE_BUTTON_MIDDLE, true)
		var drag := InputEventMouseMotion.new()
		drag.position = edge + delta
		drag.global_position = drag.position
		drag.relative = delta
		drag.button_mask = MOUSE_BUTTON_MASK_MIDDLE
		root.push_input(drag, true)
		await process_frame
		await button(drag.position, MOUSE_BUTTON_MIDDLE, false)
		await motion(drag.position, drag.position)
	var panned: bool = start_camera.distance_to(game.call("camera_position")) > 1.0
	print("UF_GUIDE_REACH native_hit=%d selected=%d drag=%d panned=%d step=%d" % [
		int(native_hit), int(selected), int(drag_attempted), int(panned), step()])
	if not check(selected and panned and step() == 2, "actual map selection and camera drag reach optional mining"):
		finish()
		return
	await frames(6)
	var skip_rect := skip.get_global_rect()
	var body := guide.get_node("Body") as Label
	if not check(skip.is_visible_in_tree() and skip.text == "跳过可选采矿" and start.text == "开始游戏" \
		and guide.get_global_rect().encloses(skip_rect) and root.get_visible_rect().encloses(skip_rect) \
		and not skip_rect.intersects(body.get_global_rect()) and not skip_rect.intersects(start.get_global_rect()),
		"Chinese actions fit separately in the narrow visible guide"):
		finish()
		return
	await key(KEY_F1)
	var help_open: bool = not guide.is_visible_in_tree() and bool(hud.call("help_visible"))
	await key(KEY_ENTER)
	if not check(help_open and guide.is_visible_in_tree() and step() == 2 and skip.is_visible_in_tree(),
		"leaving help returns to the same optional lesson"):
		finish()
		return
	var serial := int(actor.get("move_order_serial"))
	var target: Vector2i = actor.get("path_goal_tile")
	await click(skip.get_global_rect().get_center())
	if not check(guide.is_visible_in_tree() and step() == 3 and not skip.is_visible_in_tree() \
		and str(game.call("selected_colonist_id")) == id and int(actor.get("move_order_serial")) == serial \
		and actor.get("path_goal_tile") == target and not bool(hud.call("context_menu_open")),
		"clicking skip keeps the guide at work priorities and cannot leak a map order"):
		finish()
		return
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://player_guide_progress.json"))
	var progress: Dictionary = raw if raw is Dictionary else {}
	var slot := str(game.call("session_slot"))
	var data: Dictionary = progress.get(slot, {})
	check(int(data.get("step", -1)) == 3 and not bool(hud.call("guide_marked_seen")),
		"the existing progress file records only this step, not tutorial dismissal")
	finish()
