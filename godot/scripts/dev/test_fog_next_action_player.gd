extends SceneTree
## Normal-menu scouting followed by a controlled plant-waypoint regression.
## The fixture does not reveal tiles, spawn ore or move colonists directly.
## Require a disposable profile and a rendered desktop (never headless).
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const Plants = preload("res://scripts/world/plant_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const TARGET := Vector2i(13, -11)
const POINTER_ONLY := "--uf-fog-explore-pointer"
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, detail: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", detail)
	return ok

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func click(point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	root.warp_mouse(point)
	await frames(3)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.position = point
		e.global_position = point
		e.pressed = down
		root.push_input(e, true)
		await frames(3)

func click_button(name: String) -> bool:
	var button := current_scene.find_child(name, true, false) as BaseButton
	if not ck(button != null and button.is_visible_in_tree(), "formal menu button " + name):
		return false
	await click(button.get_global_rect().get_center())
	return true

func focus_tile(world: Node, tile: Vector2i) -> Vector2:
	var center: Vector2 = Memory.tile_center_world(tile)
	world.pan_camera(center - world.camera_position())
	await frames(8)
	return root.get_canvas_transform() * center

func esc() -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = KEY_ESCAPE
		e.pressed = down
		root.push_input(e, true)
		await frames(3)

func rows(hud: Node) -> String:
	var lines := PackedStringArray()
	for row in (hud.get("_context_rows") as Control).get_children():
		if row is Label and row.is_visible_in_tree():
			lines.append(row.text)
	return " / ".join(lines)

func walk(world: Node, actor: Node2D, hud: Node, tile: Vector2i) -> bool:
	var point := await focus_tile(world, tile)
	var hit: Dictionary = world.world_hit_at_screen(point)
	if not ck(hit.visible and hit.get("walkable", false) and hit.kind == "tile",
			"reachable visible open ground at " + str(tile)):
		return false
	await click(point, MOUSE_BUTTON_RIGHT)
	if not ck(not hud.context_menu_open() and world.colonist_navigation_state(0).get("path_goal_tile") == tile,
			"right-click directly orders walking without a context action"):
		return false
	for _i in 360:
		if actor.world_tile() == tile:
			return true
		await process_frame
	return false

func isolated_rendered_profile() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-fog-next-action.") != ""
	if DisplayServer.get_name() != "Windows":
		return false
	# The Windows CI runner creates and supplies a fresh directory explicitly.
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_FOG_PROFILE").replace("\\", "/").trim_suffix("/")
	var name := home.get_file()
	var suffix := name.trim_prefix("uf-ci-fog-")
	if home.is_empty() or home != requested or not home.is_absolute_path() \
			or home != home.simplify_path() or not name.begins_with("uf-ci-fog-") \
			or suffix.length() != 32 or not suffix.is_valid_hex_number(false):
		return false
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func run() -> void:
	if not isolated_rendered_profile() or DirAccess.dir_exists_absolute("user://saves"):
		printerr("FOG-NEXT-ACTION REJECTED profile_or_display")
		quit(2)
		return
	TranslationServer.set_locale("zh_CN")
	change_scene_to_file(MENU)
	await frames(18)
	if not await click_button("ColoniesButton") or not await click_button("CreateColony"):
		finish()
		return
	for _i in 200:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var world := current_scene
	if not ck(world != null and world.has_method("session_slot") and not world.load_failed(), "formal isolated new colony loads"):
		finish()
		return
	var hud := world.get_node("HUD")
	if hud.guide_visible():
		hud.dismiss_guide()
	world.set_simulation_paused(true)
	TranslationServer.set_locale("zh_CN")
	await frames(40)
	var actor := world.get_node("Colonists").get_child(0) as Node2D
	var mem: Object = world.map_memory()
	var point := await focus_tile(world, TARGET)
	if not ck(mem.get_state(TARGET) == Memory.UNEXPLORED and world.selected_colonist_id() != "",
			"selected founder sees an actually unknown destination"):
		finish()
		return
	if POINTER_ONLY in OS.get_cmdline_user_args():
		await check_explore_pointer(world, actor, hud, mem, point)
		finish()
		return
	var before: Dictionary = mem.serialize()
	var nav: Dictionary = world.colonist_navigation_state(0)
	for expectation in [["zh_CN", "不可见"], ["zh_TW", "不可見"],
			["en", "Not currently visible"], ["fr", "visible"]]:
		TranslationServer.set_locale(expectation[0])
		await click(point, MOUSE_BUTTON_RIGHT)
		var actual := rows(hud)
		print("FOG ACTION ", expectation[0], ": ", actual)
		var options: Array = hud.context_menu_actions()
		ck(hud.context_menu_open() and options.size() == 1 and options[0].get("id") == "explore_frontier"
			and actual.contains(expectation[1]), "unknown target offers only explicit exploration")
		ck(actual.contains(tr("Map: unexplored")) and not actual.contains(tr("Map: explored earlier")),
			"black tile says unexplored without disclosing its contents")
		ck(actual.contains(tr("Choose Explore to approach the visible edge"))
			and not actual.contains("Échap" if expectation[0] == "fr" else "Esc"),
			"black tile with Explore explains the visible edge without telling players to close the popup")
		ck(root.get_visible_rect().encloses(hud.context_menu_rect()), "translated menu fits the window")
		ck(world.colonist_navigation_state(0) == nav and mem.serialize() == before,
			"right-click orders nothing and exposes no hidden map facts")
		await esc()
		ck(not hud.context_menu_open(), "Escape closes note before the next real input")
	var other := world.get_node("Colonists").get_child(1) as Node2D
	world.toggle_selected_colonist(str(other.get("stable_id")))
	await click(point, MOUSE_BUTTON_RIGHT)
	ck(world.selected_colonist_ids().size() == 2 and hud.context_menu_actions().is_empty()
		and world.colonist_navigation_state(0) == nav,
		"group clicking unknown ground neither offers single-resident exploration nor starts a route")
	await esc()
	world.select_colonist(0)
	await click(point, MOUSE_BUTTON_RIGHT)
	var explore_options: Array = hud.context_menu_actions()
	var explore_index := explore_options.find_custom(func(action): return action.get("id") == "explore_frontier")
	if not ck(explore_index >= 0, "reopening fog menu still offers exploration"):
		finish()
		return
	hud.choose_context_action(explore_index)
	var explored_route: Dictionary = world.colonist_navigation_state(0)
	var destination: Vector2i = explored_route.get("path_goal_tile", Vector2i.ZERO)
	var only_visible := true
	for route_tile: Vector2i in explored_route.get("path_tiles", []):
		only_visible = only_visible and mem.is_visible(route_tile)
	ck(explored_route.get("path_active", false) and only_visible and destination != TARGET
		and mem.get_state(TARGET) == Memory.UNEXPLORED,
		"explicit exploration moves toward a visible frontier without revealing the black destination")
	var chosen_cells: Array = explored_route.get("path_tiles", [])
	if not ck(chosen_cells.size() > 1, "exploration route contains a real next step"):
		finish()
		return
	# Simulated public blocker in this isolated test: seal all adjacent
	# destinations around the actor without editing any hidden cell.
	var walkability: Object = world.get("walkability")
	var center: Vector2i = actor.call("world_tile")
	var isolated: Array[Vector2i] = []
	for dy: int in range(-1, 2):
		for dx: int in range(-1, 2):
			if dx == 0 and dy == 0:
				continue
			var cell := center + Vector2i(dx, dy)
			if mem.is_visible(cell):
				isolated.append(cell)
				walkability.call("set_dynamic_blocked", cell, true)
	await click(point, MOUSE_BUTTON_RIGHT)
	var denied: Dictionary = world.execute_context_action("explore_frontier")
	ck(not bool(denied.get("ok", true)) and world.colonist_navigation_state(0) == explored_route,
		"no-route exploration request keeps the existing order before it moves")
	await esc()
	world.select_colonist(1)
	actor.call("_advance_path", 0.1)
	ck(world.selected_colonist_id() == str(other.get("stable_id"))
		and world.toast_text() == tr("Movement blocked. Issue a new move order."),
		"interrupted exploration gives generic feedback after selecting another resident")
	world.select_colonist(0)
	var interrupted: Dictionary = world.colonist_navigation_state(0)
	ck(not interrupted.get("path_active", true) and not interrupted.get("has_move_target", true)
		and interrupted.get("path_replans", -1) == 0 and interrupted.get("tile") == center
		and interrupted.get("path_failure") == "exploration path interrupted",
		"dynamic blocker stops the original exploration without an unrestricted replan")
	for cell: Vector2i in isolated:
		walkability.call("set_dynamic_blocked", cell, false)
	actor.call("stop")
	world.set_player_simulation_speed(3.0)
	world.set_simulation_paused(false)
	if not ck(await walk(world, actor, hud, Vector2i(6, -4)), "colonist actually reaches first visible waypoint") \
			or not ck(await walk(world, actor, hud, Vector2i(12, -9)), "colonist actually reaches second visible waypoint"):
		finish()
		return
	world.set_simulation_paused(true)
	ck(mem.is_visible(TARGET) and mem.get_remembered_ore(TARGET).get("ore_id", 0) > 0,
		"natural scouting reveals the actual iron previously outside sight")
	point = await focus_tile(world, TARGET)
	await click(point, MOUSE_BUTTON_RIGHT)
	ck(hud.context_menu_actions().any(func(action): return action.get("id") == "mine"),
		"same point now offers a real mine command only after discovery")
	await esc()
	await check_plant_waypoint(world, hud, actor, mem)
	finish()

func check_explore_pointer(world: Node, actor: Node2D, hud: Node, mem: Object, point: Vector2) -> void:
	var before: Dictionary = mem.serialize()
	var prior: Dictionary = world.colonist_navigation_state(0)
	var start: Vector2i = actor.call("world_tile")
	await click(point, MOUSE_BUTTON_RIGHT)
	var actions: Array = hud.context_menu_actions()
	var button := hud.find_child("Action_explore_frontier", true, false) as Button
	if not ck(hud.context_menu_open() and actions.size() == 1 and actions[0].get("id") == "explore_frontier"
			and is_instance_valid(button) and button.is_visible_in_tree() and not button.disabled
			and button.text == tr("Explore toward here"),
			"right-clicking unknown ground renders the single live explore button"):
		return
	var rect := button.get_global_rect()
	if not ck(rect.has_area() and root.get_visible_rect().encloses(rect),
			"explore button is clickable inside the rendered window"):
		return
	if not ck(world.colonist_navigation_state(0) == prior and mem.serialize() == before,
			"opening the popup issues no move and reveals nothing"):
		return
	await click(rect.get_center())
	var route: Dictionary = world.colonist_navigation_state(0)
	var destination: Vector2i = route.get("path_goal_tile", start)
	var tiles: Array = route.get("path_tiles", [])
	var only_visible := not tiles.is_empty()
	for tile: Vector2i in tiles:
		only_visible = only_visible and bool(mem.call("is_visible", tile))
	if not ck(not hud.context_menu_open() and route.get("path_active", false) and only_visible
			and destination != start and destination != TARGET and mem.get_state(TARGET) == Memory.UNEXPLORED,
			"left-clicking the actual button starts a visible route without exposing the black destination"):
		return
	world.set_player_simulation_speed(3.0)
	world.set_simulation_paused(false)
	var stopped := false
	var until := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < until:
		var current: Dictionary = world.colonist_navigation_state(0)
		if not current.get("path_active", true) and not current.get("has_move_target", true):
			stopped = actor.call("world_tile") == destination
			break
		await process_frame
	world.set_simulation_paused(true)
	ck(stopped, "resident physically walks and stops at the visible frontier")


func check_plant_waypoint(world: Node, hud: Node, actor: Node2D, mem: Object) -> void:
	TranslationServer.set_locale("en")
	# Use the earlier naturally walked-to tile; only its terrain decoration is
	# controlled. This proves a real nav waypoint, not a debug teleport.
	var tile := Vector2i(6, -4)
	var point := await focus_tile(world, tile)
	if not ck(mem.is_visible(tile) and world.is_tile_walkable(tile), "visited waypoint can be used again"):
		return
	if not ck(world.debug_set_tree(tile, 1, 85), "place controlled tree on waypoint"):
		return
	await frames(8)
	await click(point, MOUSE_BUTTON_RIGHT)
	ck(world.world_hit_at_screen(point).kind == "tree"
		and not hud.context_menu_actions().any(func(action): return action.get("id") == "move_to_tile"),
		"tree context does not gain plant walking")
	await esc()
	world.debug_set_tree(tile, 0, 0)
	if not ck(world.debug_set_plant(tile, Plants.BERRY_BUSH, Plants.mature_biomass(Plants.BERRY_BUSH)), "seed controlled wild berries"):
		return
	await frames(8)
	var visible_hit: Dictionary = world.world_hit_at_screen(point)
	ck(visible_hit.kind == "plant" and visible_hit.visible and world.is_tile_walkable(tile),
		"the rendered passable plant is the actual click target")
	var prior_nav: Dictionary = world.colonist_navigation_state(0)
	await click(point, MOUSE_BUTTON_RIGHT)
	var offered: Array = hud.context_menu_actions()
	var move_index := offered.find_custom(func(action): return action.get("id") == "move_to_tile")
	if not ck(hud.context_menu_open() and move_index >= 0 and rows(hud).contains("felled automatically"),
			"plant offers Move while keeping its existing work explanation"):
		return
	mem.clear_visible()
	var remembered_menu: Dictionary = world.context_actions_for_target({"tile": tile, "visible": false})
	ck(mem.get_state(tile) == Memory.EXPLORED and remembered_menu["actions"].is_empty()
		and "Map: explored earlier" in remembered_menu["notes"]
		and "Esc, then right-click visible open ground to scout closer" in remembered_menu["notes"]
		and not "Choose Explore to approach the visible edge" in remembered_menu["notes"],
		"a remembered tile keeps the visible-ground guidance without offering hidden actions")
	var hidden: Dictionary = world.execute_context_action("move_to_tile")
	ck(hidden == {"ok": false, "error": "Not currently visible"} and world.colonist_navigation_state(0) == prior_nav,
		"an outdated plant menu cannot issue a move under fog")
	await esc()
	var fog: Object = world.get("fog")
	fog.call("refresh_visible")
	await click(point, MOUSE_BUTTON_RIGHT)
	offered = hud.context_menu_actions()
	move_index = offered.find_custom(func(action): return action.get("id") == "move_to_tile")
	if not ck(move_index >= 0, "Move returns after the plant is visible again"):
		return
	hud.choose_context_action(move_index)
	ck(not hud.context_menu_open() and world.colonist_navigation_state(0).get("path_goal_tile") == tile,
		"choosing Move closes the menu and plans to the plant tile")
	world.set_simulation_paused(false)
	for _i in 360:
		if actor.world_tile() == tile:
			break
		await process_frame
	ck(actor.world_tile() == tile, "colonist physically walks back to the plant")

func finish() -> void:
	# Let pending chunk workers finish before quitting, especially on Windows.
	await frames(60)
	print("FOG-NEXT-ACTION %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)
