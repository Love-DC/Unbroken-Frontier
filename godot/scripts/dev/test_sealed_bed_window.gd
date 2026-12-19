extends SceneTree

## Native resident selection, bed preference, cold Continue and auto-bed travel.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var stage := 0



func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("SEALED_BED %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_SEALED_STAGE %d" % stage)
	print("UF_SEALED_BED phase=%s passed=%d total=%d" % ["new", passed, total])
	quit(0 if passed == total and total == 4 else 1)


func click_node(name: String, tree: Node) -> bool:
	var target := tree.find_child(name, true, false) as Button
	if target == null or not target.is_visible_in_tree() or target.disabled:
		return false
	var pos := target.get_global_rect().get_center()
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event, true)
		await process_frame
	return true


func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func mouse(pos: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, additive: bool = false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	root.push_input(motion, true)
	await process_frame
	for held in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = which
		event.shift_pressed = additive
		event.button_mask = (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if held else 0
		event.pressed = held
		root.push_input(event, true)
		await process_frame


func open_actor(actor: Node2D) -> Array:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position, MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func screen_site(tile: Vector2i) -> Vector2:
	var world := World.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await frames(5)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0.0)
	var camera: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", camera + (root.get_canvas_transform() * world - aim) / zoom)
	await frames(5)
	return root.get_canvas_transform() * world



func select_at(actor: Node2D) -> void:
	game.call("clear_resident_selection")
	await screen_site(actor.call("world_tile"))
	await mouse(root.get_canvas_transform() * actor.global_position)


func bed_rows(tile: Vector2i) -> Array:
	await mouse(await screen_site(tile), MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--sealed-bed"]) \
			or not Guard.exact_native_window("uf-sealed-bed") or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("CreateColony", current_scene):
		finish()
		return
	for i in range(250):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(110)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var witness := str(ids[1])
	var outside: Node2D = game.call("_colonist_by_id", id)
	var inside: Node2D = game.call("_colonist_by_id", witness)
	var origin: Vector2i = outside.call("world_tile")
	var colony: Object = game.call("colony_object")
	stage = 1
	# A bed is 1×2. Keep both bed squares inside and reserve the next column for the observer.
	var ring := [Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(2, 0), Vector2i(2, 1), Vector2i(0, -1), Vector2i(1, -1), Vector2i(0, 2), Vector2i(1, 2)]
	var bed_tile := origin
	for dy in range(-5, 6):
		for dx in range(-5, 6):
			var tile := origin + Vector2i(dx, dy)
			if maxi(absi(dx), absi(dy)) < 3 or int(game.call("tile_state", tile)) != World.VISIBLE \
					or not bool(colony.call("can_place", "wood_bed", tile).get("ok", false)) \
					or not bool(game.call("is_tile_walkable", tile + Vector2i.RIGHT)):
				continue
			var legal := true
			for step: Vector2i in ring:
				if not bool(colony.call("can_place", "wood_wall", tile + step).get("ok", false)):
					legal = false
					break
			if legal:
				bed_tile = tile
				break
		if bed_tile != origin:
			break
	if bed_tile == origin:
		finish()
		return
	for actor in [inside, outside]:
		game.call("_release_auto", actor)
		actor.call("stop")
	inside.global_position = World.tile_center_world(bed_tile + Vector2i.RIGHT)
	stage = 2
	var bed := str(colony.call("place_building", "wood_bed", bed_tile).get("id", ""))
	var door_wall := ""
	for step: Vector2i in ring:
		var wall := str(colony.call("place_building", "wood_wall", bed_tile + step).get("id", ""))
		if wall.is_empty():
			finish()
			return
		if step == Vector2i.LEFT:
			door_wall = wall
	var fog: Object = game.get("fog")
	stage = 3
	fog.call("refresh_visible")
	game.call("debug_set_energy", id, 45.0)
	game.call("debug_set_food", id, 100.0)
	await select_at(outside)
	var rows := await bed_rows(bed_tile)
	if not ck(not bed.is_empty() and str(game.call("selected_colonist_id")) == id
			and bool(game.call("_selected_resident_outside_doorless_bed", bed))
			and row_index(rows, "bed_preference") == -1 and row_index(rows, "rest_at_bed") == -1, "outside cannot assign a visibly sealed bed"):
		finish()
		return
	await key(KEY_ESCAPE)
	stage = 4
	# Seed an existing preference to show that the cut does not prevent removing one.
	if not bool(colony.call("set_bed_preference", bed, id, true)):
		finish()
		return
	rows = await bed_rows(bed_tile)
	var row := row_index(rows, "bed_preference")
	if row < 0:
		ck(false, "existing preference clear remains available")
		finish()
		return
	await click_row(row)
	if not ck(str(colony.call("bed_preference_owner", bed)).is_empty(), "existing clear works outside"):
		finish()
		return
	stage = 5
	await select_at(inside)
	rows = await bed_rows(bed_tile)
	row = row_index(rows, "bed_preference")
	if row >= 0:
		await click_row(row)
	if not ck(str(colony.call("bed_preference_owner", bed)) == witness, "inside resident can still assign"):
		finish()
		return
	colony.call("set_bed_preference", bed, witness, false)
	stage = 6
	# Controlled construction state switch, not a wall-to-door feature.
	if not bool(game.call("demolish_building", door_wall)) \
			or not bool(colony.call("place_building", "wood_door", bed_tile + Vector2i.LEFT).get("ok", false)):
		finish()
		return
	fog.call("refresh_visible")
	await select_at(outside)
	rows = await bed_rows(bed_tile)
	row = row_index(rows, "bed_preference")
	if row >= 0:
		await click_row(row)
	rows = await bed_rows(bed_tile)
	row = row_index(rows, "rest_at_bed")
	if row >= 0:
		await click_row(row)
	stage = 7
	game.call("set_simulation_paused", false)
	for i in range(800):
		if bool(outside.get("is_resting")):
			break
		await process_frame
	ck(str(colony.call("bed_preference_owner", bed)) == id and bool(outside.get("is_resting"))
		and outside.call("world_tile") == bed_tile, "same bed after door is actually reached and used")
	finish()
