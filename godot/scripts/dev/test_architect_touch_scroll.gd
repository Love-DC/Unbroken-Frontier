extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var checks := 0
var failures := 0
var game: Node
var hud: Node

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func dispatch(event: InputEvent) -> void:
	event.window_id = root.get_window_id()
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	await create_timer(0.028).timeout

func finger(point: Vector2, down: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.index = 0
	event.position = point
	event.pressed = down
	await dispatch(event)

func slide(start: Vector2, end: Vector2, segments: int = 8) -> void:
	var prev := start
	for i in range(1, segments + 1):
		var e := InputEventScreenDrag.new()
		e.index = 0
		e.position = start.lerp(end, float(i) / segments)
		e.relative = e.position - prev
		e.screen_relative = e.relative
		prev = e.position
		await dispatch(e)

func tap(node: Control) -> void:
	var p := node.get_global_rect().get_center()
	await finger(p, true)
	await finger(p, false)
	await frames(8)

func mouse(at: Vector2, index: MouseButton, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.position = at
	e.global_position = at
	e.button_index = index
	e.pressed = down
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if down and index == MOUSE_BUTTON_LEFT else 0
	await dispatch(e)

func check(ok: bool, label: String) -> bool:
	checks += 1
	failures += int(not ok)
	print("UF_SCROLL ", "PASS " if ok else "FAIL ", label)
	return ok

func finish() -> void:
	print("UF_SCROLL ", checks-failures, "/", checks, " viewport=", root.size)
	quit(0 if failures == 0 and checks == 14 else 1)

func controls_inside(scroll: ScrollContainer, rows: VBoxContainer) -> Array[Button]:
	var controls: Array[Button] = []
	var box := scroll.get_global_rect().grow(-4)
	for row in rows.get_children():
		if row is Button and box.has_point(row.get_global_rect().get_center()):
			controls.append(row)
	return controls

func run() -> void:
	if Guard.exact_home("uf-architect-scroll.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	root.size = Vector2i(740,416) if "--740" in OS.get_cmdline_user_args() else Vector2i(844,390)
	TranslationServer.set_locale("zh_CN")
	# On the standalone headless display the engine reports no touchscreen by
	# default. Enable Godot's native testing emulation only in this process.
	Input.emulate_touch_from_mouse = true
	if not check(DisplayServer.is_touchscreen_available() and Input.emulate_mouse_from_touch, "engine touch test mode active"):
		finish()
		return
	change_scene_to_file(MENU)
	await frames(32)
	await tap(current_scene.find_child("ColoniesButton", true, false))
	await tap(current_scene.find_child("CreateColony", true, false))
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if not check(game != null and game.has_method("session_slot") and not game.call("load_failed"), "official menu opens fresh colony"):
		finish()
		return
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(42)
	await tap(hud.find_child("BuildButton", true, false))
	await tap(hud.find_child("Category_structure", true, false))
	var scroller := hud.get_node("ArchitectPanel/Menu/Scroll") as ScrollContainer
	var rows := scroller.get_node("Choices") as VBoxContainer
	await frames(12)
	var strip := hud.get_node("ColonistStripPanel") as Control
	check(scroller.get_global_rect().size.y >= 140 and not strip.is_visible_in_tree(),
		"compact catalog reuses portrait space and shows at least 140px of choices")
	var initial := controls_inside(scroller,rows)
	if not check(not initial.is_empty() and scroller.get_v_scroll_bar().max_value > scroller.get_v_scroll_bar().page, "existing directory is long and has selectable rows"):
		finish()
		return
	var start_scroll := scroller.scroll_vertical
	var start: Vector2 = initial.back().get_global_rect().get_center()
	var end := Vector2(start.x, scroller.get_global_rect().position.y + 6)
	var start_camera: Vector2 = game.call("camera_position")
	var before_sites := (game.call("blueprint_ids") as Array).size()
	var begins := [0]
	scroller.scroll_started.connect(func(): begins[0] += 1)
	await finger(start,true)
	await slide(start,end)
	check(scroller.scroll_vertical > start_scroll and begins[0] == 1,"swiping on a row moves list before releasing")
	await finger(end,false)
	await create_timer(0.55).timeout
	check(game.call("architect_status").get("state") == "menu" and (game.call("blueprint_ids") as Array).size() == before_sites,"swipe does not select or build")
	check((game.call("camera_position") as Vector2).is_equal_approx(start_camera),"swipe does not pan map")
	if scroller.scroll_vertical <= start_scroll:
		finish()
		return
	print("UF_SCROLL scroll start=",start_scroll," end=",scroller.scroll_vertical)
	# The scroll bar, not selecting a row, is the only authority here.
	var before_wheel := scroller.scroll_vertical
	var wheel_point := scroller.get_global_rect().get_center()
	Input.emulate_touch_from_mouse = false
	await mouse(wheel_point,MOUSE_BUTTON_WHEEL_UP,true)
	check(scroller.scroll_vertical < before_wheel,"desktop wheel scroll still moves the same list")
	Input.emulate_touch_from_mouse = true
	var visible := controls_inside(scroller,rows)
	if not check(not visible.is_empty(),"a row is visible after scroll"):
		finish()
		return
	var deep := visible.back() as Button
	var chosen := str(deep.get_meta("building_id",""))
	check(not chosen.is_empty() and deep not in initial,"a previously hidden building is now tappable")
	var center := deep.get_global_rect().get_center()
	await finger(center,true)
	await slide(center,center + Vector2(0,-2),2)
	await finger(center + Vector2(0,-2),false)
	check(game.call("architect_status").get("type_id") == chosen and game.call("architect_status").get("state") == "placing","tap with slight finger motion chooses that exact row")
	check((game.call("blueprint_ids") as Array).size() == before_sites,"selecting a building starts preview without placing")
	check(strip.is_visible_in_tree(), "portraits return for placement")
	await tap(hud.find_child("ArchitectBack",true,false))
	await tap(hud.find_child("ArchitectClose",true,false))
	check(game.call("architect_status").get("state") == "closed" and strip.is_visible_in_tree()
		and (game.call("blueprint_ids") as Array).size() == before_sites,
		"touch closes catalog, restores portraits and places nothing")
	finish()
