extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var passed := 0
var total := 0

func _initialize() -> void:
	run.call_deferred()

func frames(n: int) -> void:
	for i in n:
		await process_frame

func check(ok: bool, label: String) -> bool:
	total += 1
	passed += int(ok)
	print("UF_HARVEST_ROSTER ", "PASS " if ok else "FAIL ", label)
	return ok

func finish(expected: int) -> void:
	print("UF_HARVEST_ROSTER ",passed,"/",total," viewport=",root.size)
	quit(0 if passed == total and total == expected else 1)

func tap(at: Vector2) -> void:
	for down in [true, false]:
		var event := InputEventScreenTouch.new()
		event.index = 0
		event.position = at
		event.pressed = down
		event.window_id = root.get_window_id()
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		await frames(2)
	await frames(5)

func button(parent: Node, id: String) -> Button:
	return parent.find_child(id,true,false) as Button if is_instance_valid(parent) else null

func press(parent: Node, id: String) -> bool:
	var b := button(parent,id)
	if not is_instance_valid(b) or not b.is_visible_in_tree() or b.disabled:
		print("UF_HARVEST_ROSTER no visible enabled ", id)
		return false
	var bounds := b.get_global_rect()
	if not root.get_visible_rect().encloses(bounds):
		print("UF_HARVEST_ROSTER offscreen ", id, " ", bounds)
		return false
	await tap(bounds.get_center())
	return true

func world_loaded() -> bool:
	for i in 360:
		if current_scene != null and current_scene.has_method("session_slot"):
			game = current_scene
			hud = game.get_node("HUD")
			await frames(20)
			return not game.call("load_failed")
		await process_frame
	return false

const Plant := preload("res://scripts/world/plant_types.gd")
var viewport_size := Vector2i(844,390)

func finger(at: Vector2, pressed: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.index = 0
	event.position = at
	event.pressed = pressed
	event.window_id = root.get_window_id()
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	await create_timer(0.023).timeout

func swipe(start: Vector2, finish_at: Vector2) -> void:
	await finger(start, true)
	var previous := start
	for i in range(1,9):
		var next := start.lerp(finish_at,float(i)/8.0)
		var event := InputEventScreenDrag.new()
		event.index = 0
		event.position = next
		event.relative = next - previous
		event.screen_relative = event.relative
		event.window_id = root.get_window_id()
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		await create_timer(0.023).timeout
		previous = next
	await finger(finish_at,false)
	await create_timer(0.55).timeout

func roster_child_visible(control: Control) -> bool:
	return control != null and control.is_visible_in_tree() and (hud.call("roster_view_rect") as Rect2).encloses(control.get_global_rect())

func fixture_berry() -> Variant:
	var screen := Vector2(root.size) * Vector2(0.68,0.55)
	var center := World.world_pos_to_tile(game.call("screen_to_world",screen))
	for dy in range(-4,5):
		for dx in range(-4,5):
			var tile := center + Vector2i(dx,dy)
			if game.call("tile_state",tile) == World.VISIBLE and game.call("is_tile_walkable",tile):
				if game.call("debug_set_plant",tile,Plant.BERRY_BUSH,Plant.max_biomass(Plant.BERRY_BUSH),true):
					await frames(8)
					return tile
	return null

func open_farm() -> bool:
	return await press(hud,"ColonistsWorkButton") and not button(hud,"Harvest").is_visible_in_tree() \
		and await press(hud,"FarmOrdersView")

func roster_probe_activate(at: Vector2, desktop: bool) -> void:
	if not desktop:
		await tap(at)
		return
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	root.push_input(motion, true)
	await frames(1)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = at
		event.global_position = at
		event.pressed = down
		root.push_input(event, true)
		await frames(2)
	await frames(5)

func probe_resident_drag() -> void:
	var desktop := "--desktop" in OS.get_cmdline_user_args()
	var scroll := hud.find_child("FarmOrders", true, false).get_parent().get_parent() as ScrollContainer
	var rows := scroll.get_node("Rows")
	var resident: Control = null
	for node in rows.get_children():
		if node.get_meta("tag", "") == "colonist:0":
			resident = node as Control
			break
	if resident == null:
		finish(6)
		return
	scroll.ensure_control_visible(resident)
	await frames(8)
	var vis: Rect2 = (hud.call("roster_view_rect") as Rect2).intersection(resident.get_global_rect())
	if not check(vis.size.y >= 15, "resident row can receive pointer input"):
		finish(6)
		return
	var at := vis.get_center()
	var ids: Array = game.call("colonist_ids")
	await roster_probe_activate(at, desktop)
	check(hud.call("roster_selection") == [ids[0]], "one tap selects exactly the hit resident")
	scroll.ensure_control_visible(resident)
	await frames(8)
	at = (hud.call("roster_view_rect") as Rect2).intersection(resident.get_global_rect()).get_center()
	await roster_probe_activate(at, desktop)
	check(hud.call("roster_selection").is_empty(), "a second tap clears that resident")
	if desktop:
		var select_again: bool = bool(hud.call("press_roster_key", KEY_1, false)) and hud.call("roster_selection") == [ids[0]]
		var clear_again: bool = bool(hud.call("press_roster_key", KEY_1, false)) and hud.call("roster_selection").is_empty()
		check(select_again and clear_again, "desktop number-key selection still toggles the same resident")
		finish(6)
		return
	scroll.ensure_control_visible(resident)
	await frames(8)
	var view: Rect2 = hud.call("roster_view_rect")
	at = view.intersection(resident.get_global_rect()).get_center()
	var before := scroll.scroll_vertical
	var starts := [0]
	scroll.scroll_started.connect(func(): starts[0] += 1)
	var direction := -1.0 if before < (scroll.get_v_scroll_bar().max_value - scroll.get_v_scroll_bar().page) * 0.75 else 1.0
	var old_world_selection: Array = game.call("selected_colonist_ids")
	Input.emulate_touch_from_mouse = true
	await swipe(at, at + Vector2(0, direction * 96.0))
	Input.emulate_touch_from_mouse = false
	check(hud.call("roster_selection").is_empty() and game.call("selected_colonist_ids") == old_world_selection
		and starts[0] > 0 and scroll.scroll_vertical != before,
		"drag from a resident row scrolls without selecting or touching the world (before=%s after=%s started=%s roster=%s)" % [
			before, scroll.scroll_vertical, starts[0], str(hud.call("roster_selection"))])
	finish(6)

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if Guard.exact_home("uf-roster-harvest.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	viewport_size = Vector2i(740,416) if "--740" in args else (Vector2i(900,600) if "--desktop" in args else Vector2i(844,390))
	root.size = viewport_size
	TranslationServer.set_locale("zh_CN")
	change_scene_to_file(MENU)
	await frames(32)
	if not check(await press(current_scene,"ColoniesButton") and await press(current_scene,"CreateColony") and await world_loaded(),"touch through official new colony"):
		finish(15)
		return
	if hud.call("guide_visible"):
		await press(hud,"GuideStartButton")
	await press(hud,"PauseButton")
	var settings: Object = game.get("work_settings")
	var overlay: Node = game.get("_berry_overlay")
	if not check(await press(hud,"ColonistsWorkButton") and hud.call("roster_visible"),"open existing work roster by touch"):
		finish(15)
		return
	await frames(15)
	if "--resident-drag" in args:
		await probe_resident_drag()
		return
	var modes := hud.find_child("CompactRosterModes",true,false) as HBoxContainer
	var harvest := button(hud,"Harvest")
	var scroll := hud.find_child("FarmOrders",true,false).get_parent().get_parent() as ScrollContainer
	if "--desktop" in args:
		check(not modes.is_visible_in_tree() and hud.find_child("RosterWorkHeader",true,false).get_parent() != scroll.get_node("Rows"),"desktop keeps sticky work header and existing FarmOrders")
		check(is_instance_valid(harvest) and harvest.is_visible_in_tree() and (hud.call("roster_view_rect") as Rect2).size.y >= 210.0,
			"unchanged spacious desktop roster scroll")
		var mouse := InputEventMouseButton.new()
		mouse.button_index = MOUSE_BUTTON_WHEEL_UP
		mouse.pressed = true
		mouse.position = scroll.get_global_rect().get_center()
		mouse.global_position = mouse.position
		for i in 6:
			root.push_input(mouse,true)
			await frames(2)
		check(roster_child_visible(harvest),"desktop wheel still reveals the original Harvest row")
		finish(5)
		return
	if not check(await press(hud,"FarmOrdersView") and modes.is_visible_in_tree(), "tap Harvest and Field Orders"):
		finish(15)
		return
	var view: Rect2 = hud.call("roster_view_rect")
	print("UF_HARVEST_ROSTER harvest=",harvest.get_global_rect()," scroll=",view," offset=",scroll.scroll_vertical)
	if not check(roster_child_visible(harvest) and roster_child_visible(button(hud,"UnmarkHarvest")) and roster_child_visible(button(hud,"GrowZone")) and roster_child_visible(button(hud,"RemoveZone")), "all four map tools visible without scrolling"):
		finish(15)
		return
	var identity_state := (game.call("work_profile_report") as Array).duplicate(true)
	var marks_before: int = settings.berry_marks.size()
	var point := harvest.get_global_rect().get_center()
	var starts := [0]
	scroll.scroll_started.connect(func(): starts[0] += 1)
	Input.emulate_touch_from_mouse = true
	await swipe(point,Vector2(point.x,view.position.y + 5.0))
	Input.emulate_touch_from_mouse = false
	check(starts[0] == 1 and scroll.scroll_vertical > 0 and not overlay.active and settings.berry_marks.size() == marks_before,
		"swipe starting on Harvest scrolls but never activates the tool")
	check(roster_child_visible(button(hud,"ToggleAutomaticSowing")),"lower field setting is reachable after swipe")
	check(await press(hud,"WorkOrdersView") and hud.call("roster_visible") and not harvest.is_visible_in_tree()
		and hud.find_child("RosterWorkHeader",true,false).is_visible_in_tree() and game.call("work_profile_report") == identity_state,
		"return to existing work header without changing shared identity")
	var grid := hud.find_child("SharedWorkGrid",true,false)
	var work_action: Control = grid as Control if grid else button(hud,"WorkPriorityJob")
	var resident_row: bool = scroll.get_node("Rows").get_children().any(func(row: Node) -> bool:
		return row.get_meta("tag", "") == "colonist:0" and (row as Control).is_visible_in_tree())
	check(work_action != null and work_action.is_visible_in_tree() and resident_row
		and (hud.call("roster_view_rect") as Rect2).intersection(work_action.get_global_rect()).size.y >= 25,
		"work priority and original roster row remain accessible")
	if not check(await press(hud,"CloseWorkPanel") and not hud.call("roster_visible") and not overlay.active, "touch Close leaves clean focus"):
		finish(15)
		return
	var tile: Variant = await fixture_berry()
	if not check(tile is Vector2i and await open_farm() and await press(hud,"Harvest") and overlay.active and not hud.call("roster_visible"),
			"reopen and activate the original harvest tool by touch"):
		finish(15)
		return
	var screen := root.get_canvas_transform() * World.tile_center_world(tile)
	await tap(screen)
	if not check(settings.berry_marks.has(tile) and settings.berry_marks.size() == marks_before + 1 and not overlay.active,
			"touch marks exactly one real ripe berry plot in the authoritative queue"):
		finish(15)
		return
	check(await open_farm() and await press(hud,"UnmarkHarvest") and overlay.active,
		"reopen and choose the original unmark tool")
	await tap(screen)
	check(not settings.berry_marks.has(tile) and settings.berry_marks.size() == marks_before and not overlay.active,
		"touch clears that exact standing order and does not touch other marks")
	check(await open_farm() and await press(hud,"Harvest") and overlay.active and await press(hud,"ColonistsWorkButton")
		and not overlay.active and hud.call("roster_visible") and settings.berry_marks.size() == marks_before,
		"reopening the Work panel cancels an armed map tool without committing")
	check(await press(hud,"CloseWorkPanel") and not hud.call("roster_visible") and not overlay.active,
		"closing again leaves no stale tool or focus")
	finish(15)
