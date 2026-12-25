extends SceneTree

## Priority wood haul before and after real pickup in an isolated native window.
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
	print("CANCEL_WOOD_HAUL %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_CANCEL_WOOD_HAUL passed=%d total=%d" % [passed, total])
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


func run() -> void:
	if not Guard.exact_native_window("uf-cancel-wood-haul") or DirAccess.dir_exists_absolute("user://saves"):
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
	var other_id := str(ids[1])
	var first: Node2D = game.call("_colonist_by_id", id)
	var second: Node2D = game.call("_colonist_by_id", other_id)
	var here: Vector2i = first.call("world_tile")
	for actor in [first, second]:
		game.call("_release_auto", actor)
		actor.call("stop")
	var one: Array[String] = [id]
	var both: Array[String] = [id, other_id]
	game.call("_set_world_selection", one, id)
	var zone_ready := false
	for delta: Vector2i in [Vector2i(4, 0), Vector2i(0, 4), Vector2i(-4, 0), Vector2i(0, -4)]:
		if int(game.call("mark_stockpile_rect", here + delta, here + delta, false)) == 1:
			zone_ready = true
			break
	var source := here
	var order: Dictionary = {}
	if zone_ready:
		for delta: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]:
			source = here + delta
			if bool((game.call("debug_add_ground_items", source, "wood.log", 3) as Dictionary).get("ok", false)):
				var notes: Array = []
				var offer: Dictionary = game.call("_priority_wood_haul_offer", source, id, notes)
				if not offer.is_empty():
					order = {"actor_id": id, "tile": source, "storage": offer.storage, "count": offer.count}
					if offer.has("stockpile_destination"):
						order.stockpile_destination = offer.stockpile_destination
					break
	var colony: Object = game.call("colony_object")
	var scheduler: Object = game.get("scheduler")
	var key_id := "pickup:%d,%d" % [source.x, source.y]
	if not ck(not order.is_empty() and bool((game.call("_command_priority_wood_haul", order) as Dictionary).get("ok", false))
			and str(scheduler.call("owner_of", key_id)) == id, "normal priority command holds its exact pickup claim"):
		finish()
		return
	var first_rows: Array
	if "--uf-cancel-haul-at-source" in OS.get_cmdline_user_args():
		var source_pos: Vector2 = World.tile_center_world(source)
		game.call("debug_move_camera", source_pos)
		await frames(8)
		await mouse(root.get_canvas_transform() * source_pos, MOUSE_BUTTON_RIGHT)
		first_rows = hud.call("context_menu_actions")
	else:
		first_rows = await open_actor(first)
	var first_row := row_index(first_rows, "cancel_priority_wood_haul")
	if first_row < 0 or str(first_rows[first_row].get("label", "")) != "取消这条优先运木命令":
		finish()
		return
	var before := int(game.call("_priority_wood_source_count", source))
	await click_row(first_row)
	if not ck(not bool(first.get("has_work_target")) and str(scheduler.call("owner_of", key_id)).is_empty()
			and int(game.call("_priority_wood_source_count", source)) == before,
			"cancel before pickup stops the worker and leaves all logs in place"):
		finish()
		return
	if not bool((game.call("_command_priority_wood_haul", order) as Dictionary).get("ok", false)):
		finish()
		return
	game.call("_advance_priority_wood_haul", first, source)
	var cargo: Dictionary = (colony.call("cargo_of", id) as Dictionary).duplicate(true)
	game.call("_set_world_selection", both, id)
	var group_rows: Array = await open_actor(first)
	if not ck(row_index(group_rows, "cancel_priority_wood_haul") < 0 and not cargo.is_empty()
			and str(first.get("work_kind")) == "haul", "real pickup creates cargo and group selection cannot cancel it"):
		finish()
		return
	await key(KEY_ESCAPE)
	game.call("_set_world_selection", one, id)
	var haul_rows: Array = await open_actor(first)
	var haul_row := row_index(haul_rows, "cancel_priority_wood_haul")
	if haul_row < 0:
		finish()
		return
	var other_before := bool(second.get("has_work_target"))
	await click_row(haul_row)
	ck(not bool(first.get("has_work_target")) and not bool(first.get("has_move_target"))
		and str(scheduler.call("owner_of", key_id)).is_empty()
		and colony.call("cargo_of", id) == cargo and bool(second.get("has_work_target")) == other_before,
		"cancel after pickup keeps the exact carried cargo and does not touch the other resident")
	finish()
