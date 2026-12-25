extends SceneTree

## Touch regression against a new colony and disposable Linux XDG directories.
const GUARD := preload("res://scripts/dev/finite_test_profile_guard.gd")
const WORLD := preload("res://scripts/world/exploration_state.gd")
var fails := 0
var checks := 0
var game: Node
var hud: Node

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

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true


func tap(point: Vector2) -> void:
	for down: bool in [true, false]:
		var e := InputEventScreenTouch.new()
		e.window_id = root.get_window_id()
		e.index = 0
		e.position = point
		e.pressed = down
		Input.parse_input_event(e)
		Input.flush_buffered_events()
		await frames(3)

func check(ok: bool, why: String) -> bool:
	checks += 1
	if not ok:
		fails += 1
	print("UF_INSPECTION_ACTIONS ", "PASS" if ok else "FAIL", " ", why)
	return ok

func focus_on(world: Vector2) -> Vector2:
	await frames(16)
	game.call("debug_move_camera", world)
	await frames(5)
	var zoom: float = game.call("camera_zoom")
	# Test a real map hit, not a touch on top of pre-existing GUI.
	for frac: Vector2 in [Vector2(0.5, 0.5), Vector2(0.60, 0.68), Vector2(0.69, 0.46),
			Vector2(0.68, 0.55), Vector2(0.50, 0.72), Vector2(0.26, 0.40)]:
		var desired := Vector2(root.size) * frac
		var cam: Vector2 = game.call("camera_position")
		game.call("debug_move_camera", cam + ((root.get_canvas_transform() * world) - desired) / zoom)
		await frames(5)
		var point := root.get_canvas_transform() * world
		await motion(point, point)
		if root.gui_get_hovered_control() == null:
			return point
	return root.get_canvas_transform() * world

func action_ids() -> Array:
	return (hud.call("context_menu_actions") as Array).map(func(a): return a.id)

func open_actions(point: Vector2, expected: String, desktop: bool = false) -> Array:
	if desktop:
		await click(point, MOUSE_BUTTON_RIGHT)
	else:
		await motion(point, point)
		await tap(point)
		check(game.call("inspect_target").get("id") == expected, "touch inspects " + expected)
		var action := hud.find_child("InspectActions", true, false) as Button
		if not check(action != null and action.is_visible_in_tree(), "Actions visible for " + expected):
			return []
		check(root.get_visible_rect().encloses(action.get_global_rect()) and action.size.y >= 44.0, "44px target entirely in view")
		await tap(action.get_global_rect().get_center())
	check(hud.call("context_menu_open"), ("right click" if desktop else "touch") + " opens menu")
	check(game.call("context_target").get("id") == expected, "menu retains " + expected)
	check(root.get_visible_rect().encloses(hud.call("context_menu_rect")), "menu entirely in view")
	return action_ids()

func place_fixture(kind: String, center: Vector2i) -> Dictionary:
	var col: Object = game.call("colony_object")
	for y in range(1, 6):
		for x in range(1, 6):
			var tile := center + Vector2i(x, y)
			if game.call("tile_state", tile) != WORLD.VISIBLE:
				continue
			if col.call("can_place", kind, tile).get("ok", false):
				var record: Dictionary = col.call("place_building", kind, tile)
				if record.get("ok", false):
					record["tile"] = tile
					return record
	return {}

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or args[0] != "--uf-inspection-actions" \
			or GUARD.exact_home("uf-inspection-qa.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var dims := args[1].split("x")
	root.size = Vector2i(dims[0].to_int(), dims[1].to_int())
	change_scene_to_file("res://scenes/menus/main_menu/main_menu.tscn")
	await frames(25)
	if not await menu_button("ColoniesButton"):
		check(false, "formal Colonies menu")
		quit(2)
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		check(false, "formal new colony menu")
		quit(2)
		return
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(30)
	print("UF_INSPECTION_ACTIONS viewport=", root.size)
	var resident := game.get_node("Colonists").get_child(0) as Node2D
	var rid: String = resident.get("stable_id")
	var start: Vector2i = resident.call("world_tile")
	var point: Vector2 = await focus_on(resident.global_position)
	var results: Array = await open_actions(point, rid)
	if not check(not results.is_empty(), "resident real actions"):
		quit(1)
		return
	var outside := Vector2(root.size) - Vector2(8, 8)
	if (hud.call("context_menu_rect") as Rect2).has_point(outside):
		outside = Vector2(4, 4)
	await tap(outside)
	check(not hud.call("context_menu_open") and game.call("inspect_target").get("id") == rid, "outside touch only dismisses")
	var mouse: Array = await open_actions(point, rid, true)
	check(mouse == results, "desktop resident parity")
	hud.call("close_context_menu")
	var col: Object = game.call("colony_object")
	for kind in ["wood_food_bin", "wood_workshop"]:
		var placed := place_fixture(kind, start)
		if not check(not placed.is_empty(), "controlled finished " + kind):
			quit(2)
			return
		var fixture_world := WORLD.tile_center_world(placed.tile)
		var fixture_id := str(placed.id)
		point = await focus_on(fixture_world)
		results = await open_actions(point, fixture_id)
		check(not results.is_empty(), "existing " + kind + " actions")
		hud.call("close_context_menu")
		mouse = await open_actions(point, fixture_id, true)
		check(mouse == results, "desktop parity " + kind)
		hud.call("close_context_menu")
		if kind != "wood_food_bin":
			for index in game.get_node("Colonists").get_child_count():
				game.call("debug_move_colonist_keep_work", index, WORLD.tile_center_world(start + Vector2i(-18 + index, -18)))
			game.get("fog").call("refresh_visible")
			await frames(4)
			var memory: Object = game.call("map_memory")
			memory.call("clear_visible")
			var under_fog: Dictionary = game.call("inspect_target")
			check(under_fog.get("id") == fixture_id and under_fog.get("managed_workshop", false) \
				and not under_fog.get("visible", true) and not under_fog.has("hp"), "owned workshop keeps only the narrow fogged projection")
			var fog_actions: Array = await open_actions(point, fixture_id)
			var batch := fog_actions.find("production_1")
			if check(batch >= 0, "touch offers the existing production controls behind fog"):
				var bill_row: Rect2 = hud.call("context_menu_row_rect", batch)
				await tap(bill_row.get_center())
				check(col.call("production_enabled", fixture_id) and col.call("production_remaining", fixture_id) == 1 \
					and not hud.call("context_menu_open"),
					"fogged touch action changes the existing order only on the inspected workshop")
			await frames(4)
			var fog_button := hud.find_child("InspectActions", true, false) as Button
			if not check(fog_button != null and fog_button.is_visible_in_tree(), "fogged work order can be reopened"):
				quit(1)
				return
			await tap(fog_button.get_global_rect().get_center())
			var old_pause: int = action_ids().find("production_toggle")
			if not check(old_pause >= 0, "fogged order has a pause action before replacement"):
				quit(1)
				return
			var old_row: Rect2 = hud.call("context_menu_row_rect", old_pause)
			col.call("remove_building", fixture_id)
			var new_workshop: Dictionary = col.call("place_building", kind, placed.tile)
			if not check(new_workshop.get("ok", false) and new_workshop.id != fixture_id, "replacement has a new workshop ID"):
				quit(1)
				return
			col.call("set_production_enabled", new_workshop.id, true, 4)
			await tap(old_row.get_center())
			check(col.call("production_enabled", new_workshop.id) and col.call("production_remaining", new_workshop.id) == 4 \
				and not hud.call("context_menu_open") and game.call("context_actions_for_inspection", fixture_id).is_empty(),
				"stale fogged touch action never affects same-cell replacement")
			continue
		game.call("debug_move_camera", fixture_world + Vector2(112, 18))
		await frames(16)
		var a := hud.find_child("InspectActions", true, false) as Button
		await tap(a.get_global_rect().get_center())
		check(hud.call("context_menu_open") and game.call("context_target").get("id") == fixture_id, "camera moved; inspected ID retained")
		var pause := action_ids().find("pantry_pause_intake")
		if not check(pause >= 0, "pantry pause available"):
			quit(2)
			return
		var row: Rect2 = hud.call("context_menu_row_rect", pause)
		check(root.get_visible_rect().encloses(row), "existing action fits")
		await tap(row.get_center())
		check(not hud.call("context_menu_open") and col.call("pantry_intake_paused", fixture_id), "touch actually pauses intake")
		await frames(16)
		await tap(a.get_global_rect().get_center())
		var resume: int = action_ids().find("pantry_resume_intake")
		if not check(resume >= 0, "reopen reflects pause with Resume"):
			quit(2)
			return
		row = hud.call("context_menu_row_rect", resume)
		col.call("remove_building", fixture_id)
		var replacement: Dictionary = col.call("place_building", kind, placed.tile)
		col.call("set_pantry_intake_paused", replacement.id, true)
		await tap(row.get_center())
		check(not hud.call("context_menu_open") and col.call("pantry_intake_paused", replacement.id), "stale option never reaches replacement")
		check(game.call("context_actions_for_inspection", fixture_id).is_empty(), "stale inspection cannot reopen")
	game.call("choose_building", "wood_floor")
	hud.call("refresh_now")
	var action := hud.find_child("InspectActions", true, false) as Button
	check(not action.is_visible_in_tree(), "Actions hidden during placement")
	check(game.call("context_actions_for_inspection", rid).is_empty(), "placement blocks world action menu")
	print("UF_INSPECTION_ACTIONS checks=", checks, " failures=", fails)
	quit(0 if fails == 0 else 1)
