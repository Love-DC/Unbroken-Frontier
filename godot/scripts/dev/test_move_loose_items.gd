extends "res://scripts/dev/test_pickup_cooked_meal.gd"

## Reuse the native input helpers, not the meal pickup scenario.
func finish() -> void:
	print("UF_MOVE_LOOSE_ITEMS passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 4 else 1)

func run() -> void:
	if not exact_native_window("uf-move-loose-items") or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(20)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not check(await menu_button("CreateColony"), "formal menu opens isolated colony"):
		finish()
		return
	for _i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	game.call("set_simulation_paused", true)
	await frames(115)
	var start := hud.find_child("GuideStartButton", true, false) as Button
	if start != null and start.is_visible_in_tree():
		await click(start.get_global_rect().get_center())
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var id := str(actor.get("stable_id"))
	var here: Vector2i = actor.call("world_tile")
	var source := NONE
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var tile := here + Vector2i(dx, dy)
			if tile.distance_squared_to(here) < 9 or not bool(game.call("_stockpile_ground", tile)):
				continue
			if not (game.call("ground_items_at", tile).get("items", []) as Array).is_empty() \
					or not bool((game.call("_plan_direct", here, tile, 2000) as Dictionary).get("ok", false)):
				continue
			source = tile
			break
		if source != NONE:
			break
	if source == NONE:
		finish()
		return
	var berries: Dictionary = game.call("debug_add_ground_items", source, Food.FOOD_ITEM_ID, 3)
	var meal: Dictionary = game.call("debug_add_ground_items", source, Food.MEAL_ITEM_ID, 1)
	await frames(8)
	if not check(bool(berries.get("ok", false)) and bool(meal.get("ok", false)) and await select_actor(actor, id),
			"selected resident and controlled mixed loose items"):
		finish()
		return
	await open_at(source)
	var option := menu_action("move_to_tile")
	if not check(option != null and menu_action("pickup") != null,
			"real item menu separately offers Move and Pick up"):
		finish()
		return
	await click(option.get_global_rect().get_center())
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	for _i in 300:
		if actor.call("world_tile") == source:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	check(actor.call("world_tile") == source
		and int(game.call("ground_item_count", source, Food.MEAL_ITEM_ID)) == 1
		and int(game.call("ground_item_count", source, Food.FOOD_ITEM_ID)) == 3,
		"selected resident reached the item tile without picking anything up")
	finish()
