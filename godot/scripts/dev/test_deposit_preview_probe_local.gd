extends SceneTree

## Controlled deposit fixture; drives actual GUI and world mouse events.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Geology := preload("res://scripts/world/underground_geology.gd")
const Ore := preload("res://scripts/world/surface_ore.gd")
const Research := preload("res://scripts/world/research_tree.gd")
const DRILL := Buildings.TYPE_DEEP_DRILLER
const FLOOR := "wood_floor"
const NONE := Vector2i(-9999, -9999)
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
	print("UF_DEPOSIT_PREVIEW %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_DEPOSIT_PREVIEW passed=%d total=%d" % [passed, total])
	quit(0 if total == 12 and passed == total else 1)


func exact_home() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "headless" and Guard.exact_home("uf-deposit-preview.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-deposit-preview-") and home.to_lower() == expected.to_lower() \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()



func at(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)


func place_focus(tile: Vector2i) -> void:
	var world := World.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await frames(4)
	var aim := Vector2(590, 355)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (at(tile) - aim) / zoom)
	await frames(5)


func find_drill_tile(center: Vector2i, colony: Object, near: Variant = null) -> Vector2i:
	for dy in range(-5, 6):
		for dx in range(-5, 6):
			var start := center + Vector2i(dx, dy)
			if near is Vector2i and (start == near or start.distance_squared_to(near) > 16):
				continue
			var clear := int(game.call("tile_state", Buildings.interact_tile(DRILL, start))) == World.VISIBLE
			for cell in Buildings.footprint_cells(DRILL, start):
				if int(game.call("tile_state", cell)) != World.VISIBLE:
					clear = false
			var hit: Dictionary = game.call("world_hit_at_screen", at(start))
			if clear and hit.get("tile") == start and hit.get("kind") in ["tile", "item", "ore"] \
					and (colony.call("can_place", DRILL, start) as Dictionary).get("ok", false):
				return start
	return NONE

func aim_from_context(tile: Vector2i) -> bool:
	await click(at(tile), MOUSE_BUTTON_RIGHT)
	var actions: Array = hud.call("context_menu_actions")
	for i in actions.size():
		if actions[i].get("id") != "plan_drill_at_deposit":
			continue
		var rect: Rect2 = hud.call("context_menu_row_rect", i)
		await click(rect.get_center())
		var status: Dictionary = game.call("architect_status")
		return status.get("state") == "placing" and status.get("type_id") == DRILL
	print("No aim action: ", actions, " camera point=", at(tile))
	return false

func unselect_tool() -> void:
	game.call("toggle_architect")
	await frames(3)

func run() -> void:
	root.size = Vector2i(900, 600)
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-deposit-preview"]) \
			or not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(25)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		finish()
		return
	for _i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or bool(game.call("load_failed")):
		finish()
		return
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(90)
	var colony: Object = game.call("colony_object")
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var here: Vector2i = actor.call("world_tile")
	colony.call("add_research_seconds", Research.TECH_DEEP_DRILLING, Research.required_seconds(Research.TECH_DEEP_DRILLING))
	var deposit := find_drill_tile(here, colony)
	var other := find_drill_tile(here, colony, deposit)
	if deposit == NONE or other == NONE:
		print("No suitable real terrain: ", here, deposit, other)
		finish()
		return
	var cells: Array = []
	for offset in [Vector2i.ZERO, Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
		var tile: Vector2i = deposit + offset
		cells.append({"x": tile.x, "y": tile.y, "initial": Geology.CELL_RESERVE, "remaining": Geology.CELL_RESERVE})
	var row := {"id": Geology.deposit_id(1234, "building:500", 0), "scanner_id": "building:500",
		"index": 0, "seed": 1234, "version": Geology.VERSION, "ore_id": Ore.ORE_COPPER, "cells": cells}
	if not bool(colony.get("_underground").call("deserialize", {"deposits": [row], "next": {"building:500": 1}})):
		print("Controlled scanned deposit rejected")
		finish()
		return
	await place_focus(deposit)
	print("DEPOSIT_FIXTURE ", game.call("world_hit_at_screen", at(deposit)), " cell=", colony.call("discovered_underground_at", deposit), " unlocks=", colony.call("unlocked_ids"), " offer=", game.call("_deep_drill_deposit_offer", deposit), " can_place=", colony.call("can_place", DRILL, deposit))
	var before: int = int(game.call("building_count"))
	if not check(await aim_from_context(deposit), "right-click actual discovered tile and choose actual drill menu row"):
		finish()
		return
	var preview: Dictionary = game.call("preview_report")
	check(preview.get("origin") == deposit and preview.get("valid") \
		and int(game.call("building_count")) == before, "aims ghost on deposit without placing")
	await button(at(other), MOUSE_BUTTON_LEFT, true)
	await button(at(other), MOUSE_BUTTON_LEFT, false)
	preview = game.call("preview_report")
	check(preview.get("origin") == other and int(game.call("building_count")) == before,
		"wrong tile press without motion only re-aims, no order")
	await unselect_tool()
	if not check(await aim_from_context(deposit), "closing and reopening re-arms deposit intent"):
		finish()
		return
	await motion(at(other), at(deposit))
	preview = game.call("preview_report")
	check(preview.get("origin") == other and int(game.call("building_count")) == before,
		"normal mouse motion restores ordinary preview without placing")
	await unselect_tool()
	if not check(await aim_from_context(deposit), "can reopen after mouse retarget"):
		finish()
		return
	var chosen: Dictionary = game.call("choose_building", FLOOR)
	check(chosen.get("ok", false) and game.call("_build_cursor_tile") != deposit \
		and int(game.call("building_count")) == before,
		"explicit tool change clears anchor and does not commit")
	await unselect_tool()
	if not check(await aim_from_context(deposit), "drill can be aimed again after tool change"):
		finish()
		return
	await button(at(deposit), MOUSE_BUTTON_LEFT, true)
	await button(at(deposit), MOUSE_BUTTON_LEFT, false)
	var ids: Array = game.call("blueprint_ids")
	var placed: String = str(ids.back()) if not ids.is_empty() else ""
	check(int(game.call("building_count")) == before + 1 and not placed.is_empty() \
		and colony.call("building_origin", placed) == deposit \
		and (colony.call("get_building", placed) as Dictionary).get("type") == DRILL,
		"same-tile press without motion commits exactly one ordinary drill blueprint")
	await button(at(deposit), MOUSE_BUTTON_LEFT, true)
	await button(at(deposit), MOUSE_BUTTON_LEFT, false)
	check(int(game.call("building_count")) == before + 1,
		"subsequent press on occupied target cannot duplicate the drill")
	await unselect_tool()
	# Restore the unobstructed fixture after the occupied-site witness.
	colony.call("remove_building", placed, true)
	if not check(await aim_from_context(deposit), "reopen drill aim before same-frame cancel"):
		finish()
		return
	var frame := Engine.get_process_frames()
	var selected: String = game.call("selected_colonist_id")
	var path: Array = actor.get("path_tiles").duplicate()
	push_button(at(other), MOUSE_BUTTON_RIGHT, true)
	push_button(at(other), MOUSE_BUTTON_RIGHT, false)
	var menu: Dictionary = game.call("architect_status")
	var rows: Array = menu.get("rows", [])
	for i in mini(rows.size(), 9):
		if rows[i].get("type_id") == DRILL:
			for pressed in [true, false]:
				var event := InputEventKey.new()
				event.keycode = KEY_1 + i
				event.physical_keycode = event.keycode
				event.pressed = pressed
				root.push_input(event, true)
			break
	var reselected: Dictionary = game.call("architect_status")
	push_button(at(other), MOUSE_BUTTON_LEFT, true)
	push_button(at(other), MOUSE_BUTTON_LEFT, false)
	ids = game.call("blueprint_ids")
	var next_id := str(ids.back()) if not ids.is_empty() else ""
	check(frame == Engine.get_process_frames() and menu.get("state") == "menu"
		and reselected.get("type_id") == DRILL and reselected.get("state") == "placing"
		and int(game.call("building_count")) == before + 1 and not next_id.is_empty()
		and colony.call("building_origin", next_id) == other and game.call("selected_colonist_id") == selected
		and actor.get("path_tiles") == path and not hud.call("context_menu_open"),
		"same-frame cancel and reselect places at the requested tile first click without moving the resident")
	finish()


func push_button(point: Vector2, which: MouseButton, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = which
	event.pressed = pressed
	root.push_input(event, true)
