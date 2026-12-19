extends "res://scripts/dev/test_direct_tree_chop.gd"

const GROUP_MINE_CLI := "--uf-group-mine"
const WORK := preload("res://scripts/world/work_settings.gd")
const NO_TILE := Vector2i(32767, 32767)


func finish() -> void:
	print("UF_GROUP_MINE passed=%d total=%d" % [passed, total])
	quit(0 if total == 6 and passed == total else 1)


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray([GROUP_MINE_CLI]) \
			or not Guard.exact_native_window("uf-group-mine") \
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
	var tiles := _make_deposits(a, b)
	if not check(tiles.size() == 2, "two reachable visible surface deposits before ordering"):
		finish()
		return
	var first: Vector2i = tiles[0]
	var second: Vector2i = tiles[1]
	var first_key := "mine:%d,%d" % [first.x, first.y]
	var second_key := "mine:%d,%d" % [second.x, second.y]
	var group: Array = [id_a, id_b]
	var a_pos: Rect2 = hud.call("colonist_strip_button_rect", id_a)
	await click(a_pos.get_center())
	await chop_menu(first)
	check(menu_action("mine") != null and menu_action("group_mine") == null,
			"single resident still sees the ordinary mine action")
	hud.call("close_context_menu")
	await _select_both(id_a, id_b)
	await chop_menu(first)
	var choice := menu_action("group_mine")
	if choice == null:
		finish()
		return
	game.call("select_colonist", 0)
	await click(choice.get_global_rect().get_center())
	var claims: Dictionary = game.call("work_claims")
	check(not claims.has(first_key), "stale group row refuses the changed selection")
	await _select_both(id_a, id_b)
	await chop_menu(first)
	choice = menu_action("group_mine")
	if choice == null:
		finish()
		return
	var first_label := choice.text
	await click(choice.get_global_rect().get_center())
	claims = game.call("work_claims")
	var ready := str(claims.get(first_key, ""))
	var other := id_b if ready == id_a else id_a
	var first_worker: Node = game.call("_colonist_by_id", ready)
	if not check(ready in group and first_worker != null and first_worker.get("work_kind") == "mine"
			and first_label == tr("From this group, assign %s to mine this deposit") % str(game.call("_resident_display_name", ready))
			and game.call("selected_colonist_ids") == group, "named first miner gets the real ordinary mining order"):
		finish()
		return
	await chop_menu(first)
	var no_steal := menu_action("group_mine") == null
	hud.call("close_context_menu")
	await chop_menu(second)
	choice = menu_action("group_mine")
	if choice == null:
		finish()
		return
	var second_label := choice.text
	await click(choice.get_global_rect().get_center())
	claims = game.call("work_claims")
	var second_worker: Node = game.call("_colonist_by_id", other)
	check(no_steal and claims.get(first_key) == ready and claims.get(second_key) == other
			and second_worker.get("work_kind") == "mine"
			and second_label == tr("From this group, assign %s to mine this deposit") % str(game.call("_resident_display_name", other))
			and game.call("selected_colonist_ids") == group, "second order sends the other member without stealing the first")
	game.call("set_simulation_paused", false)
	for _frame in 1000:
		if _ore_on_ground(first) > 0 and _ore_on_ground(second) > 0:
			break
		await process_frame
	check(_ore_on_ground(first) > 0 and _ore_on_ground(second) > 0,
			"ordinary cycles of both named residents produce real ground ore on their separate deposits")
	finish()


func _make_deposits(a: Node2D, b: Node2D) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var here: Vector2i = a.call("world_tile")
	var there: Vector2i = b.call("world_tile")
	for offset: Vector2i in [Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3),
			Vector2i(3, 2), Vector2i(-3, -2), Vector2i(2, -3), Vector2i(-2, 3)]:
		var tile := here + offset
		if tile == there or (not result.is_empty() and result[0].distance_squared_to(tile) < 9) \
				or game.call("tile_state", tile) != World.VISIBLE or _ore_on_ground(tile) != 0:
			continue
		var routes_a: Dictionary = game.call("_plan_adjacent", here, tile, 6, 2000)
		var routes_b: Dictionary = game.call("_plan_adjacent", there, tile, 6, 2000)
		if routes_a.get("ok", false) and routes_b.get("ok", false) \
				and bool(game.call("debug_set_surface_ore", tile, 1, 1)):
			result.append(tile)
		if result.size() == 2:
			break
	return result


func _ore_on_ground(tile: Vector2i) -> int:
	var items: Dictionary = game.call("ground_items_at", tile)
	var count := 0
	for item: Dictionary in items.get("items", []):
		if str(item.get("item_type_id", "")) in ["ore.iron", "ore.copper"]:
			count += int(item.get("count", 0))
	return count


func _select_both(id_a: String, id_b: String) -> void:
	var ap: Rect2 = hud.call("colonist_strip_button_rect", id_a)
	var bp: Rect2 = hud.call("colonist_strip_button_rect", id_b)
	await click(ap.get_center())
	await click(bp.get_center(), MOUSE_BUTTON_LEFT, true)


