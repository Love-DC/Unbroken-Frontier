extends "res://scripts/dev/test_direct_tree_chop.gd"

const CLI := "--uf-pan-world-selection"


func finish() -> void:
	print("UF_PAN_WORLD_SELECTION passed=%d total=%d" % [passed, total])
	quit(0 if total == 6 and passed == total else 1)


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) \
			or not Guard.exact_native_window("uf-pan-world-selection") \
			or DirAccess.dir_exists_absolute("user://saves"):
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
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or bool(game.call("load_failed")):
		finish()
		return
	hud = game.get_node("HUD")
	game.call("set_simulation_paused", true)
	await frames(95)
	hud.call("dismiss_guide")
	var actors: Node = game.get_node("Colonists")
	if actors.get_child_count() < 2:
		finish()
		return
	var a := actors.get_child(0) as Node2D
	var b := actors.get_child(1) as Node2D
	var id_a := str(a.get("stable_id"))
	var id_b := str(b.get("stable_id"))
	game.call("debug_move_colonist_keep_work", 0, World.tile_center_world(Vector2i(-2, 0)))
	game.call("debug_move_colonist_keep_work", 1, World.tile_center_world(Vector2i(2, 0)))
	game.get("fog").call("refresh_visible")
	game.call("debug_move_camera", World.tile_center_world(Vector2i.ZERO))
	game.call("debug_set_camera_zoom", 2.0)
	await frames(8)
	var initial_a := point(a.global_position)
	var initial_b := point(b.global_position)
	var start := initial_a - Vector2(18.0, 18.0)
	var hold := initial_a + Vector2(23.0, 18.0)
	var box := game.get("_world_selection_box") as Control
	await click(initial_b)
	await motion(start, start)
	await button(start, MOUSE_BUTTON_LEFT, true)
	await motion(hold, start, true)
	if not check(game.call("selected_colonist_ids") == [id_b] and box.visible
			and box.mouse_filter == Control.MOUSE_FILTER_IGNORE and box.get_global_rect().has_point(initial_a),
			"ordinary mouse starts a pointer-transparent box without changing selection"):
		await button(hold, MOUSE_BUTTON_LEFT, false)
		finish()
		return
	Input.action_press("move_right")
	for _i in 100:
		if point(a.global_position).x <= initial_a.x - 50.0:
			break
		await process_frame
	Input.action_release("move_right")
	await frames(6)
	var next_a := point(a.global_position)
	var next_b := point(b.global_position)
	var expect_left := start.x + next_a.x - initial_a.x
	check(start.x - next_a.x > 12.0 and box.visible \
			and absf(box.get_global_rect().position.x - expect_left) < 2.0 \
			and box.get_global_rect().has_point(next_a),
			"keyboard camera pan moves the origin with its world point without another mouse motion")
	var end := next_a + Vector2(16.0, 18.0)
	await motion(end, hold, true)
	check(box.get_global_rect().has_point(next_a) and not box.get_global_rect().has_point(next_b),
			"drawn rectangle matches world intent and excludes the other resident")
	await button(end, MOUSE_BUTTON_LEFT, false)
	await frames(3)
	check(game.call("selected_colonist_ids") == [id_a] and not box.visible,
			"release selects the initially boxed resident despite the old screen origin now being beside them")
	await click(next_b, MOUSE_BUTTON_LEFT, true)
	check(game.call("selected_colonist_ids") == [id_a, id_b],
			"ordinary Shift click still adds the other resident")
	await click(next_b)
	check(game.call("selected_colonist_ids") == [id_b] and game.call("inspect_target").get("id") == id_b,
			"ordinary click still single-selects and inspects after the panned gesture")
	finish()
