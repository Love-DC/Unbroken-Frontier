extends SceneTree

## Native direct plank hauling in a controlled warehouse and ground-pile fixture.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("GROUND_PLANK_HAUL %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_GROUND_PLANK_HAUL passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 3 else 1)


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


func open_pile(tile: Vector2i) -> Array:
	var world := World.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await frames(4)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0.0)
	var camera: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", camera + (root.get_canvas_transform() * world - aim) / zoom)
	await frames(4)
	await mouse(root.get_canvas_transform() * world, MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func run() -> void:
	if not Guard.exact_native_window("uf-ground-plank-haul") or DirAccess.dir_exists_absolute("user://saves"):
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
	for frame in range(250):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(125)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var other := str(ids[1])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	for resident_id in [id, other]:
		var resident: Node = game.call("_colonist_by_id", resident_id)
		game.call("_release_auto", resident)
		resident.call("stop")
	var selection: Array[String] = [id]
	game.call("_set_world_selection", selection, id)
	var colony: Object = game.call("colony_object")
	var storage := ""
	for delta: Vector2i in [Vector2i(4, 0), Vector2i(0, 4), Vector2i(-4, 0), Vector2i(0, -4)]:
		var built: Dictionary = colony.call("place_building", "wood_storage", here + delta)
		if bool(built.get("ok", false)):
			storage = str(built.get("id", ""))
			break
	if storage.is_empty():
		finish()
		return
	var source := here
	for delta: Vector2i in [Vector2i(-2, -1), Vector2i(-2, 1), Vector2i(2, -1), Vector2i(0, -2),
			Vector2i(2, 1), Vector2i(1, 2), Vector2i(-1, 2), Vector2i(0, 2)]:
		var tile := here + delta
		if not bool(game.call("is_tile_walkable", tile)):
			continue
		var added: Dictionary = game.call("debug_add_ground_items", tile, "wood.plank", 3)
		if not bool(added.get("ok", false)):
			continue
		var candidate: Dictionary = game.call("_priority_wood_haul_offer", tile, id, null, "wood.plank")
		if str(candidate.get("storage", "")) == storage and int(candidate.get("count", 0)) == 3:
			source = tile
			break
		game.call("debug_remove_ground_items", tile, "wood.plank", 3)
	var fixture_ready := source != here
	var rows: Array = []
	if fixture_ready:
		rows = await open_pile(source)
	var hit: Dictionary = game.call("context_target")
	var reached: bool = hit.get("kind") == "item" and hit.get("tile") == source
	var row := row_index(rows, "priority_wood_haul")
	var offered: Dictionary = hit.get("offered_priority_wood_haul", {})
	var item_ok: bool = row >= 0 and offered.get("item_type_id") == "wood.plank"
	var dest_ok: bool = row >= 0 and offered.get("storage") == storage
	var label_ok: bool = row >= 0 and str(rows[row].get("label", "")) == "把这些木板搬进木料仓"
	print("UF_PLANK_GROUND_ENTRY bits=%d%d%d%d%d" % [
		int(fixture_ready), int(reached), int(item_ok), int(dest_ok), int(label_ok)])
	if not ck(fixture_ready and reached and item_ok and dest_ok and label_ok,
			"real Chinese ground-pile menu offers the precise compatible destination"):
		finish()
		return
	var saved := int(colony.call("storage_total", storage, "wood.plank"))
	await click_row(row)
	var scheduler: Object = game.get("scheduler")
	var key_id := "pickup:%d,%d" % [source.x, source.y]
	if not ck(str(scheduler.call("owner_of", key_id)) == id and actor.get("work_source") == "manual"
			and actor.get("work_kind") == "pickup", "click puts this resident on the exact manual pickup"):
		finish()
		return
	var carried := false
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	for frame in range(1200):
		var cargo: Dictionary = colony.call("cargo_of", id)
		carried = carried or (cargo.get("item_type_id") == "wood.plank" and int(cargo.get("count", 0)) == 3)
		if int(colony.call("storage_total", storage, "wood.plank")) == saved + 3:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(carried and int(colony.call("storage_total", storage, "wood.plank")) == saved + 3
		and int(game.call("_priority_wood_source_count", source, "wood.plank")) == 0
		and (colony.call("cargo_of", id) as Dictionary).is_empty()
		and str(scheduler.call("owner_of", key_id)).is_empty(),
		"the named resident carries and deposits exactly three, clears the claim, and leaves no duplicate pile")
	finish()
