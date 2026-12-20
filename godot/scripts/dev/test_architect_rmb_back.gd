extends SceneTree

## Native Architect cancellation probe through the official new-colony menu.
## Windows: isolated 900×600 `uf-architect-rmb-<suffix>` profile + --research-guide-rmb.
## Existing X11 profile and default 14 assertions still work unchanged.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Text := preload("res://scripts/ui/player_text.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var actor: Array[Node2D] = []
var total := 0
var passed := 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false, double := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	event.double_click = double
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
	print("ARCH_BACK %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func _research_case() -> bool:
	return OS.get_cmdline_user_args() == PackedStringArray(["--research-guide-rmb"])

func finish() -> void:
	print("UF_ARCH_BACK passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == (17 if _research_case() else 14) else 1)

func hud_button(name: String) -> bool:
	var item := hud.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true

func arch_state() -> String:
	return str(game.call("architect_status").get("state"))

func point_for(tile: Vector2i) -> Vector2:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(3)
	return root.get_canvas_transform() * World.tile_center_world(tile)

func queued_for(id: String) -> Array:
	return (game.get("_walk_waypoints") as Dictionary).get(id, [])

func run() -> void:
	var windows := OS.get_name() == "Windows"
	var valid_window := _research_case() and Guard.exact_native_window("uf-architect-rmb") if windows \
			else DisplayServer.get_name() == "X11" and Guard.exact_home("uf-architect-rmb.") != ""
	var profile := DirAccess.open("user://")
	if not valid_window or profile == null or profile.dir_exists("saves") or profile.file_exists("saves") \
			or profile.is_link("saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(24)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not check(await menu_button("CreateColony"), "official new colony through existing menu"):
		finish()
		return
	for i in 360:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	if not check(current_scene != null and current_scene.has_method("session_slot") \
			and not current_scene.call("load_failed") and root.get_visible_rect().size == Vector2(900, 600),
			"formal world enters fresh rendered 900x600"):
		finish()
		return
	game = current_scene
	hud = game.get_node("HUD")
	await frames(25)
	if hud.call("guide_visible"):
		await key(KEY_ENTER)
		await frames(8)
	game.call("set_simulation_paused", true)
	var unit: Node = game.get_node("Colonists").get_child(0)
	unit.call("stop")
	var from: Vector2i = unit.call("world_tile")
	var target := from
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var cell := from + Vector2i(dx, dy)
			if from.distance_to(cell) < 2.0:
				continue
			game.call("debug_move_camera", World.tile_center_world(cell))
			await frames(2)
			var pos: Vector2 = root.get_canvas_transform() * World.tile_center_world(cell)
			var hit: Dictionary = game.call("world_hit_at_screen", pos)
			var ctx: Dictionary = game.call("context_actions_for_target", hit)
			var route: Dictionary = game.call("find_path", from, cell, 1024)
			if hit.get("kind") == "tile" and hit.get("visible") and hit.get("walkable") \
					and (ctx.get("actions", []) as Array).is_empty() and route.get("ok"):
				target = cell
				break
		if target != from:
			break
	if not check(target != from, "fixed real visible reachable ground clear of HUD"):
		finish()
		return
	var spot: Vector2 = root.get_canvas_transform() * World.tile_center_world(target)
	if not check(await hud_button("BuildButton") and arch_state() == "menu", "one click on existing Build opens Architect"):
		finish()
		return
	await frames(3)
	var status: Dictionary = game.call("architect_status")
	var selected_row: Dictionary = status.get("selected", {})
	var button_name := "Building_" + str(selected_row.get("type_id", ""))
	var choice := await hud_button(button_name)
	if not check(choice and arch_state() == "placing", "actual visible building row starts placement"):
		finish()
		return
	await frames(3)
	await click(spot, MOUSE_BUTTON_RIGHT)
	check(arch_state() == "menu" and not unit.get("has_move_target"), "first right click returns to menu and does not move")
	await click(spot, MOUSE_BUTTON_RIGHT)
	check(arch_state() == "closed", "next right click closes the menu")
	check(not unit.get("has_move_target"), "closing the build menu does not issue a move")
	if arch_state() == "menu":
		await key(KEY_ESCAPE)
	unit.call("stop")
	await click(spot, MOUSE_BUTTON_RIGHT)
	check(unit.get("has_move_target") and unit.get("path_goal_tile") == target, "when build mode is closed the same click orders the correct move")
	var primary := str(game.call("selected_colonist_id"))
	var ids: Array = game.call("selected_colonist_ids")
	var waypoint := from
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var cell := from + Vector2i(dx, dy)
			if from.distance_to(cell) < 2.0 or cell == target:
				continue
			var candidate := await point_for(cell)
			var hit: Dictionary = game.call("world_hit_at_screen", candidate)
			var ctx: Dictionary = game.call("context_actions_for_target", hit)
			if hit.get("tile") == cell and hit.get("kind") == "tile" and hit.get("visible") \
					and hit.get("walkable") and (ctx.get("actions", []) as Array).is_empty():
				waypoint = cell
				break
		if waypoint != from:
			break
	if waypoint != from:
		await click(await point_for(waypoint), MOUSE_BUTTON_RIGHT, true)
	var staged := queued_for(primary).duplicate()
	check(waypoint != from and staged == [waypoint] and unit.get("path_goal_tile") == target,
		"normal move and actual Shift waypoint are present before opening Build again")
	var opened := await hud_button("BuildButton")
	await frames(3)
	var current: Dictionary = game.call("architect_status")
	var row: Dictionary = current.get("selected", {})
	var inside := hud.find_child("Building_" + str(row.get("type_id", "")), true, false) as BaseButton
	var clicked_inside := inside != null
	if clicked_inside:
		await click(inside.get_global_rect().get_center(), MOUSE_BUTTON_RIGHT)
	check(opened and clicked_inside and arch_state() == "closed" and not hud.call("context_menu_open"),
		"right clicking inside a real build button closes the menu without showing a world menu")
	check(staged == [waypoint] and queued_for(primary) == staged and unit.get("path_goal_tile") == target \
		and game.call("selected_colonist_id") == primary and game.call("selected_colonist_ids") == ids,
		"cancel did not change selected actors, existing move, or the exact pending waypoint")
	if arch_state() == "menu":
		await key(KEY_ESCAPE)
	var object_found := false
	var object_point := Vector2.ZERO
	var object_tile := from
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var cell := from + Vector2i(dx, dy)
			var screen := await point_for(cell)
			var hit: Dictionary = game.call("world_hit_at_screen", screen)
			if hit.get("tile") == cell and hit.get("kind") in ["tree", "ore", "plant"] and hit.get("visible"):
				object_found = true
				object_point = screen
				object_tile = cell
				break
		if object_found:
			break
	if object_found:
		await click(object_point, MOUSE_BUTTON_RIGHT)
	var open := bool(hud.call("context_menu_open"))
	check(object_found and open, "a visible natural object still opens its original context menu normally")
	if open:
		var panel := hud.find_child("ContextMenu", true, false) as Control
		if panel != null:
			await click(panel.get_global_rect().get_center(), MOUSE_BUTTON_RIGHT)
		check(panel != null and hud.call("context_menu_open") and unit.get("path_goal_tile") == target,
			"right click inside the object menu still stays isolated and does not reissue movement")
	else:
		check(false, "original object context did not open")
	if _research_case():
		if hud.call("context_menu_open"):
			await key(KEY_ESCAPE)
		hud.call("reopen_guide")
		var lesson := Text.GUIDE_STEPS.size() - 1
		hud.set("_guide_step", lesson)
		hud.call("_fill_guide")
		await key(KEY_B)
		check(hud.call("guide_visible") and arch_state() == "menu", "ordinary B opens Architect during the research lesson")
		var cancel_spot := await point_for(target)
		await click(cancel_spot, MOUSE_BUTTON_RIGHT, true)
		check(arch_state() == "closed" and not hud.call("context_menu_open") and queued_for(primary) == staged
				and unit.get("path_goal_tile") == target and game.call("selected_colonist_ids") == ids,
				"Shift-right-click closes Architect rather than adding a waypoint during the research lesson")
		if object_found:
			await click(await point_for(object_tile), MOUSE_BUTTON_RIGHT)
		check(hud.call("guide_visible") and hud.call("guide_step_index") == lesson
				and hud.call("context_menu_open"), "next deliberate click opens world context with the research lesson intact")
	finish()
