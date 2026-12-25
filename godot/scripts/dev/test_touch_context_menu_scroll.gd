extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var col: Object
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func frames(n: int) -> void:
	for i in n:
		await process_frame

func check(ok: bool, label: String) -> bool:
	checks += 1
	failures += int(not ok)
	print("UF_CONTEXT_SCROLL ", "PASS " if ok else "FAIL ", label)
	return ok

func finish(expected: int) -> void:
	print("UF_CONTEXT_SCROLL ", checks-failures, "/", checks, " viewport=", root.size)
	quit(0 if failures == 0 and checks == expected else 1)

func dispatch(e: InputEvent) -> void:
	e.window_id = root.get_window_id()
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await create_timer(0.028).timeout

func finger(at: Vector2, pressed: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.position = at
	e.index = 0
	e.pressed = pressed
	await dispatch(e)

func tap(at: Vector2) -> void:
	await finger(at,true)
	await finger(at,false)
	await frames(4)

func drag(start: Vector2, finish_at: Vector2) -> void:
	await finger(start,true)
	var previous := start
	for i in range(1,9):
		var e := InputEventScreenDrag.new()
		e.position = start.lerp(finish_at,float(i)/8.0)
		e.relative = e.position - previous
		e.screen_relative = e.relative
		previous = e.position
		await dispatch(e)
	await finger(finish_at,false)
	await create_timer(0.55).timeout

func mouse(at: Vector2, which: MouseButton, pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.position = at
	e.global_position = at
	e.button_index = which
	e.pressed = pressed
	await dispatch(e)

func wheel(at: Vector2, direction: MouseButton) -> void:
	await mouse(at,direction,true)
	await mouse(at,direction,false)

func press(parent: Node, n: String) -> bool:
	var b := parent.find_child(n,true,false) as Button if is_instance_valid(parent) else null
	if b == null or not b.is_visible_in_tree() or b.disabled or not root.get_visible_rect().encloses(b.get_global_rect()):
		return false
	await tap(b.get_global_rect().get_center())
	return true

func menus() -> Control:
	return hud.get_node("ContextMenu") as Control

func actions_at(tile: Vector2i, id: String) -> bool:
	await tap(root.get_canvas_transform() * World.tile_center_world(tile))
	return game.call("inspect_target").get("id") == id and await press(hud,"InspectActions") and hud.call("context_menu_open") \
		and game.call("context_target").get("id") == id

func state_of(id: String) -> Array:
	return [col.call("production_enabled",id), col.call("production_remaining",id),
		game.call("camera_position"), game.call("camera_zoom"), game.call("selected_colonist_ids")]

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if Guard.exact_home("uf-touch-context-scroll.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	root.size = Vector2i(900,600) if "--desktop" in args else (Vector2i(740,416) if "--740" in args else Vector2i(844,390))
	TranslationServer.set_locale("zh_CN")
	change_scene_to_file(MENU)
	await frames(32)
	var fresh := await press(current_scene,"ColoniesButton") and await press(current_scene,"CreateColony")
	if fresh:
		for i in 360:
			if current_scene != null and current_scene.has_method("session_slot"):
				game = current_scene
				hud = game.get_node("HUD")
				break
			await process_frame
	if not check(fresh and is_instance_valid(game) and not game.call("load_failed"),"tap through formal new colony"):
		finish(15)
		return
	await frames(25)
	if hud.call("guide_visible"):
		await press(hud,"GuideStartButton")
	await press(hud,"PauseButton")
	col = game.call("colony_object")
	# Controlled UI fixture: no simulated claim about player-built structures.
	var stove := Vector2i(6,-2)
	var bin := Vector2i(5,-2)
	var pantry: Dictionary = col.call("place_building","wood_food_bin",bin)
	var station: Dictionary = col.call("place_building","wood_cookstove",stove)
	if not check(pantry.get("ok",false) and station.get("ok",false) and col.call("add_storage",pantry.id,"food.berry",17).get("ok",false),"fixture stove and pantry are ready"):
		finish(15)
		return
	await frames(12)
	var point := stove + (Vector2i.RIGHT if "--second" in args else Vector2i.ZERO)
	var id := str(station.id)
	if not check(await actions_at(point,id),"actual inspected footprint opens same stove menu"):
		finish(15)
		return
	var menu := menus()
	var wanted := menu.find_child("Action_production_4",true,false) as Button
	var scroller := menu.find_child("Scroll",true,false) as ScrollContainer
	var before := state_of(id)
	var bounded := root.get_visible_rect().encloses(menu.get_global_rect())
	print("UF_CONTEXT_SCROLL menu=",menu.get_global_rect()," row=",wanted.get_global_rect() if wanted else Rect2())
	if not check(bounded and scroller != null and wanted != null,"long menu stays within the viewport"):
		finish(15)
		return
	var clip := scroller.get_global_rect()
	if not check("--desktop" in args or not clip.encloses(wanted.get_global_rect()),"small viewport initially clips the tail instead of enlarging the panel"):
		finish(15)
		return
	var previous_scroll := scroller.scroll_vertical
	await wheel(clip.get_center(),MOUSE_BUTTON_WHEEL_DOWN)
	await frames(7)
	check(("--desktop" in args or scroller.scroll_vertical > previous_scroll) and state_of(id) == before,
		"desktop wheel goes to the menu, not camera or production")
	var origin := Vector2.ZERO
	for row in wanted.get_parent().get_children():
		if row is Button and clip.grow(-8).has_point(row.get_global_rect().get_center()):
			origin = row.get_global_rect().get_center()
	var pre_drag := scroller.scroll_vertical
	Input.emulate_touch_from_mouse = true # Native gesture events on headless Godot's built-in touchscreen path.
	await drag(origin,Vector2(origin.x,clip.position.y - 8.0))
	Input.emulate_touch_from_mouse = false
	check(("--desktop" in args or scroller.scroll_vertical > pre_drag) and hud.call("context_menu_open") and state_of(id) == before,
		"swipe from an action, releasing above the panel, scrolls without ordering or panning")
	if not clip.encloses(wanted.get_global_rect()):
		for i in 7:
			await wheel(clip.get_center(),MOUSE_BUTTON_WHEEL_DOWN)
			if clip.encloses(wanted.get_global_rect()):
				break
	if not check(clip.encloses(wanted.get_global_rect()),"four-meal action can be exposed"):
		finish(15)
		return
	var presses := [0]
	wanted.pressed.connect(func(): presses[0] += 1)
	await tap(wanted.get_global_rect().get_center())
	check(presses[0] == 1 and not hud.call("context_menu_open") and col.call("production_enabled",id)
		and col.call("production_remaining",id) == 4,"actual touch queues exactly four meals once, from the same stove")
	if not check(await actions_at(point,id) and scroller.scroll_vertical == 0,"reopening resets scroll to the first action"):
		finish(15)
		return
	var outside := Vector2(6,root.size.y-8)
	var after := state_of(id)
	await wheel(outside,MOUSE_BUTTON_WHEEL_UP)
	check(hud.call("context_menu_open") and state_of(id) == after,"outside wheel does not dismiss, zoom or change orders")
	await tap(outside)
	check(not hud.call("context_menu_open") and game.call("inspect_target").get("id") == id and state_of(id) == after,
		"outside tap only dismisses and returns focus without changing target")
	hud.call("open_context_menu",{"actions":[{"id":"witness_only","label":"Short action"}],"notes":[]},Vector2(20,25))
	await frames(8)
	check(menu.size.y < 130.0 and menu.position == Vector2(32,37) and scroller.scroll_vertical == 0,
		"short menus remain compact near the pointer")
	await tap(outside)
	var long_note := "Localized note stays in the menu instead of widening the window. ".repeat(120)
	hud.call("open_context_menu",{"actions":[{"id":"witness_only","label":"Short action"}],
		"notes":[long_note]},outside)
	await frames(10)
	var note := scroller.get_node("Rows").get_child(1) as Label
	var body := scroller.get_global_rect()
	print("UF_CONTEXT_SCROLL note rect=",note.get_global_rect()," body=",body," popup=",menu.get_global_rect()," wrap=",note.autowrap_mode)
	check(note.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART and note.size.y > body.size.y
		and root.get_visible_rect().encloses(menu.get_global_rect()),"very long note wraps and is bounded")
	var start := Vector2(body.get_center().x,body.end.y-8.0)
	Input.emulate_touch_from_mouse = true
	await drag(start,start-Vector2(0,105))
	Input.emulate_touch_from_mouse = false
	check(scroller.scroll_vertical > 0 and hud.call("context_menu_open") and state_of(id) == after,
		"swipe on note body scrolls, with no map movement or action")
	finish(15)
