extends "res://scripts/dev/test_group_tree_chop_window.gd"

const NEXT_CHOP_CLI := "--uf-next-tree-chop"


func finish() -> void:
	print("UF_NEXT_TREE_CHOP passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray([NEXT_CHOP_CLI]) \
			or not Guard.exact_native_window("uf-next-tree-chop") \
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
	var id := str(a.get("stable_id"))
	for worker in actors.get_children():
		for job in WORK.KNOWN_JOBS:
			game.call("set_work_priority", str(worker.get("stable_id")), str(job), 0)
	var first: Vector2i = await _naturally_reachable_tree(a)
	var second: Vector2i = await _next_natural_tree(a, first)
	if not check(first != NO_TILE and second != NO_TILE, "two nearby naturally generated mature trees"):
		finish()
		return
	var first_key := "chop:%d,%d" % [first.x, first.y]
	var next_key := "chop:%d,%d" % [second.x, second.y]
	var first_before: int = ground_wood(first)
	var next_before: int = ground_wood(second)
	await reselect(a)
	var initial_queued: bool = await _start_and_queue(first, second)
	var claims: Dictionary = game.call("work_claims")
	var queued: Dictionary = game.get("_manual_next_chop")
	if not check(initial_queued and claims.get(first_key) == id and not claims.has(next_key)
			and a.get("work_tile") == first and queued.has(id),
			"second tree remains a pending intent, not a premature claim"):
		finish()
		return
	var origin: Vector2i = a.call("world_tile")
	var replaced := false
	for delta in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]:
		var target: Vector2i = origin + delta
		if game.call("tile_state", target) == World.VISIBLE and bool(game.call("is_tile_walkable", target)) \
				and bool(game.call("command_selected_move", World.tile_center_world(target))):
			replaced = true
			break
	if not check(replaced and not queued.has(id) and not (game.call("work_claims") as Dictionary).has(next_key)
			and ground_wood(first) == first_before, "replacing the first task drops the follow-up without any wood"):
		finish()
		return
	if not await _start_and_queue(first, second):
		finish()
		return
	game.call("set_simulation_paused", false)
	for _i in 1000:
		if ground_wood(first) > first_before:
			break
		await process_frame
	claims = game.call("work_claims")
	if not check(ground_wood(first) > first_before and ground_wood(second) == next_before
			and not claims.has(first_key) and claims.get(next_key) == id and a.get("work_tile") == second
			and a.get("work_kind") == "chop" and a.get("work_source") == "manual",
			"first actual wood precedes that same resident starting the ordinary second chop"):
		finish()
		return
	for _i in 1000:
		if ground_wood(second) > next_before:
			break
		await process_frame
	claims = game.call("work_claims")
	check(ground_wood(second) > next_before and not claims.has(next_key) and not queued.has(id),
			"second natural tree produces real wood and clears reservations and pending intent")
	finish()


func _start_and_queue(first: Vector2i, second: Vector2i) -> bool:
	await chop_menu(first)
	var row := menu_action("chop_tree")
	if row == null:
		return false
	await click(row.get_global_rect().get_center())
	await chop_menu(second)
	row = menu_action("queue_next_chop")
	if row == null or row.text != tr("Chop this tree after the current one"):
		return false
	await click(row.get_global_rect().get_center())
	return true


func _next_natural_tree(a: Node2D, first: Vector2i) -> Vector2i:
	if first == NO_TILE:
		return NO_TILE
	var here: Vector2i = a.call("world_tile")
	var natural: Array = game.call("debug_active_tree_tiles")
	for tile: Vector2i in natural:
		if tile == first or first.distance_squared_to(tile) > 16 or game.call("tile_state", tile) != World.VISIBLE:
			continue
		var info: Dictionary = game.call("tree_info", tile)
		var path: Dictionary = game.call("_plan_adjacent", here, tile, 6, 2000)
		if not bool(info.get("mature", false)) or bool(info.get("corrupted", false)) or not bool(path.get("ok", false)):
			continue
		game.call("debug_move_camera", World.tile_center_world(tile))
		await frames(6)
		var hit: Dictionary = game.call("world_hit_at_screen", point(World.tile_center_world(tile)))
		if hit.get("kind") == "tree":
			return tile
	return NO_TILE
