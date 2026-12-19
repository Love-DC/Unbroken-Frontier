extends SceneTree

## Native mining cancellation with a controlled ore deposit and isolated save profile.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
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
	print("CANCEL_MINE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_CANCEL_MINE passed=%d total=%d" % [passed, total])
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
	if not Guard.exact_native_window("uf-cancel-mine") or DirAccess.dir_exists_absolute("user://saves"):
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
	var assigned := false
	var tile := here
	for offset: Vector2i in [Vector2i(3, 0), Vector2i(0, 3), Vector2i(-3, 0), Vector2i(0, -3)]:
		tile = here + offset
		if bool(game.call("debug_set_surface_ore", tile, 1, 4)) and bool(game.call("command_selected_mine", tile)):
			assigned = true
			break
	var key_id := "mine:%d,%d" % [tile.x, tile.y]
	var scheduler: Object = game.get("scheduler")
	if not ck(assigned and str(scheduler.call("owner_of", key_id)) == id
			and str(first.get("work_source")) == "manual", "ordinary mining command owns the controlled visible deposit"):
		finish()
		return
	var old_rows: Array = await open_actor(first)
	var old_row := row_index(old_rows, "cancel_mine")
	if not ck(old_row >= 0 and str(old_rows[old_row].get("label", "")) == "取消这条采矿命令",
			"the real Chinese resident menu shows the named cancellation"):
		finish()
		return
	var old_ticket := int(first.get_meta("manual_mine_ticket", 0))
	var replaced: bool = game.call("command_selected_mine", tile)
	var new_ticket := int(first.get_meta("manual_mine_ticket", 0))
	await click_row(old_row)
	var stale_safe: bool = replaced and new_ticket != old_ticket and bool(first.get("has_work_target")) \
		and str(scheduler.call("owner_of", key_id)) == id
	game.call("_set_world_selection", both, id)
	var group_rows: Array = await open_actor(first)
	if not ck(stale_safe and row_index(group_rows, "cancel_mine") < 0,
			"the old open menu cannot cancel the same tile's replacement order and a group has no named cancel"):
		finish()
		return
	await key(KEY_ESCAPE)
	game.call("_set_world_selection", one, id)
	var fresh_rows: Array = await open_actor(first)
	var row := row_index(fresh_rows, "cancel_mine")
	var ore_before: Dictionary = game.call("surface_ore_info", tile)
	var other_before := bool(second.get("has_work_target"))
	if row < 0:
		finish()
		return
	await click_row(row)
	var ore_after: Dictionary = game.call("surface_ore_info", tile)
	ck(not bool(first.get("has_work_target")) and not bool(first.get("has_move_target"))
		and str(scheduler.call("owner_of", key_id)).is_empty()
		and bool(second.get("has_work_target")) == other_before
		and not ore_before.is_empty() and ore_before == ore_after,
		"click stops the exact work and approach, releases only its claim, and leaves the ore and the other worker alone")
	finish()
