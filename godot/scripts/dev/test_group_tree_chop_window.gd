extends "res://scripts/dev/test_direct_tree_chop.gd"

const GROUP_CHOP_CLI := "--uf-group-tree-chop"
const WORK := preload("res://scripts/world/work_settings.gd")
const NO_TILE := Vector2i(32767, 32767)


func finish() -> void:
	print("UF_GROUP_CHOP passed=%d total=%d" % [passed, total])
	quit(0 if total == 6 and passed == total else 1)


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray([GROUP_CHOP_CLI]) \
			or not Guard.exact_native_window("uf-group-tree-chop") \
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
	TranslationServer.set_locale("en")
	game.call("set_simulation_paused", true)
	await frames(100)
	hud.call("dismiss_guide")
	var actors: Node = game.get_node("Colonists")
	if actors.get_child_count() < 2:
		finish()
		return
	var a := actors.get_child(0) as Node2D
	var b := actors.get_child(1) as Node2D
	var id_a := str(a.get("stable_id"))
	var id_b := str(b.get("stable_id"))
	# Keep ordinary auto-dispatch quiet. The job under test is player-issued.
	for id in [id_a, id_b]:
		for job in WORK.KNOWN_JOBS:
			game.call("set_work_priority", id, str(job), 0)
	var tree: Vector2i = await _naturally_reachable_tree(a)
	var move_ok: bool = _keep_b_moving(b)
	if not check(tree != NO_TILE and move_ok, "natural tree, other resident has an existing ordinary route"):
		finish()
		return
	var key_name := "chop:%d,%d" % [tree.x, tree.y]
	var before: int = ground_wood(tree)
	var b_serial := int(b.get("move_order_serial"))
	var b_goal: Vector2i = b.get("path_goal_tile")
	var group: Array = [id_a, id_b]
	await _select_both(id_a, id_b)
	await chop_menu(tree)
	var choice := menu_action("group_chop_tree")
	var name: String = game.call("_resident_display_name", id_a)
	if not check(choice != null and choice.text == tr("From this group, assign %s to chop this tree") % name
			and game.call("selected_colonist_ids") == group, "group menu names the idle selected resident"):
		finish()
		return
	# Simulate a newer selection after the row opened, then press the real old row.
	game.call("select_colonist", 1)
	await click(choice.get_global_rect().get_center())
	var claims: Dictionary = game.call("work_claims")
	check(not claims.has(key_name) and int(b.get("move_order_serial")) == b_serial,
			"old row refuses changed selection without redirecting")
	await _select_both(id_a, id_b)
	await chop_menu(tree)
	choice = menu_action("group_chop_tree")
	if choice == null:
		finish()
		return
	await click(choice.get_global_rect().get_center())
	claims = game.call("work_claims")
	check(claims.get(key_name) == id_a and a.get("work_kind") == "chop"
			and a.get("work_source") == "manual" and b.get("path_goal_tile") == b_goal
			and int(b.get("move_order_serial")) == b_serial and game.call("selected_colonist_ids") == group,
			"existing chop scheduler sends only the named worker and preserves group/route")
	await chop_menu(tree)
	var settings: Object = game.get("work_settings")
	check(menu_action("group_chop_tree") == null and not (settings.get("timber_marks") as Dictionary).has(tree),
			"cannot steal a claimed tree or alter the colony timber priority")
	hud.call("close_context_menu")
	game.call("set_simulation_paused", false)
	for _i in 900:
		if ground_wood(tree) > before:
			break
		await process_frame
	check(ground_wood(tree) > before and not (game.call("work_claims") as Dictionary).has(key_name),
			"real chopping work fells the natural tree and creates wood")
	finish()


func _select_both(id_a: String, id_b: String) -> void:
	var ap: Rect2 = hud.call("colonist_strip_button_rect", id_a)
	var bp: Rect2 = hud.call("colonist_strip_button_rect", id_b)
	await click(ap.get_center())
	await click(bp.get_center(), MOUSE_BUTTON_LEFT, true)


func _keep_b_moving(b: Node2D) -> bool:
	var origin: Vector2i = b.call("world_tile")
	game.call("select_colonist", 1)
	for delta in [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2)]:
		var target: Vector2i = origin + delta
		if game.call("tile_state", target) == World.VISIBLE and bool(game.call("is_tile_walkable", target)) \
				and bool(game.call("command_selected_move", World.tile_center_world(target))):
			return bool(b.get("has_move_target"))
	return false


func _naturally_reachable_tree(a: Node2D) -> Vector2i:
	for _turn in 4:
		var natural: Array = game.call("debug_active_tree_tiles")
		var here: Vector2i = a.call("world_tile")
		var near := NO_TILE
		var best := INF
		for tile: Vector2i in natural:
			var info: Dictionary = game.call("tree_info", tile)
			if not bool(info.get("mature", false)) or bool(info.get("corrupted", false)):
				continue
			var distance := float(here.distance_squared_to(tile))
			if distance < best:
				near = tile
				best = distance
			if game.call("tile_state", tile) != World.VISIBLE or distance > 81.0:
				continue
			var path: Dictionary = game.call("_plan_adjacent", here, tile, 6, 2000)
			if not bool(path.get("ok", false)):
				continue
			game.call("debug_move_camera", World.tile_center_world(tile))
			await frames(6)
			var hit: Dictionary = game.call("world_hit_at_screen", point(World.tile_center_world(tile)))
			if hit.get("kind") == "tree":
				return tile
		if near == NO_TILE:
			break
		var scout := here
		for dy in range(-4, 5):
			for dx in range(-4, 5):
				var tile := here + Vector2i(dx, dy)
				var distance := float(tile.distance_squared_to(near))
				if distance >= best or game.call("tile_state", tile) != World.VISIBLE \
						or not bool(game.call("is_tile_walkable", tile)):
					continue
				var route: Dictionary = game.call("_plan_direct", here, tile, 2000)
				if bool(route.get("ok", false)):
					scout = tile
					best = distance
		game.call("select_colonist", 0)
		if scout == here or not bool(game.call("command_selected_move", World.tile_center_world(scout))):
			break
		game.call("set_simulation_paused", false)
		for _i in 260:
			if not bool(a.get("has_move_target")):
				break
			await process_frame
		game.call("set_simulation_paused", true)
		await frames(8)
	return NO_TILE
