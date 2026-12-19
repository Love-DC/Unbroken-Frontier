extends "res://scripts/dev/test_standalone_item_window.gd"

const DEPOSIT := "store_carried_food"


func finish() -> void:
	print("UF_AUTHORED_PANTRY passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {MOD: true}).ok \
			or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id: String = str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var colony: Object = game.call("colony_object")
	for id_v in ids:
		var resident: String = str(id_v)
		var worker: Node2D = game.call("_colonist_by_id", resident)
		for job: String in ["construction", "hauling", "production", "foraging", "chopping", "mining"]:
			game.call("set_work_priority", resident, job, 0)
		game.call("_release_auto", worker)
		worker.call("stop")
	var here: Vector2i = actor.call("world_tile")
	var left: Dictionary = nearest_building(colony, Buildings.TYPE_WOOD_FOOD_BIN, here, Vector2i.LEFT)
	var right: Dictionary = nearest_building(colony, Buildings.TYPE_WOOD_FOOD_BIN, here, Vector2i.RIGHT)
	if left.is_empty() or right.is_empty() or not await choose_actor(actor, id):
		finish()
		return
	var lid: String = str(left.id)
	var rid: String = str(right.id)
	colony.call("set_pantry_meals_only", lid, true)
	colony.call("set_pantry_meals_only", rid, true)
	var added: Dictionary = colony.call("add_cargo", id, CAKE, 2)
	if not ck(Food.restore_for(CAKE) == 32.0 and int(added.get("accepted", 0)) == 2
			and not bool(game.call("_automatic_storage_allows", lid, CAKE))
			and bool(game.call("_automatic_storage_allows", lid, Food.MEAL_ITEM_ID))
			and bool(colony.call("can_accept_storage", lid, Food.FOOD_ITEM_ID, 1).get("ok", false))
			and bool(colony.call("can_accept_storage", lid, Food.MEAL_ITEM_ID, 1).get("ok", false))
			and bool(colony.call("can_accept_storage", lid, Meat, 1).get("ok", false)),
			"mixed rules unchanged, meals-only automation does not accept authored cake"):
		finish()
		return
	var rows: Array = await open_site(left.tile)
	var row: int = row_index(rows, DEPOSIT)
	if not ck(row >= 0 and rows[row].get("item") == CAKE
			and int(rows[row].get("count", 0)) == 2, "actual right-click lists exact carried authored food"):
		finish()
		return
	await click_row(row)
	var cargo: Dictionary = colony.call("cargo_of", id)
	var destination: Vector2i = colony.call("building_interact_tile", lid)
	var room: int = int(colony.call("storage_remaining", lid))
	var fill: Dictionary = colony.call("add_storage", lid, Food.MEAL_ITEM_ID, room)
	if not ck(actor.get("work_kind") == DEPOSIT and actor.call("world_tile") != destination
			and int(cargo.get("count", 0)) == 2 and int(fill.get("accepted", 0)) == room
			and int(colony.call("storage_total", lid, CAKE)) == 0, "no remote transfer; another load fills the pantry before arrival"):
		finish()
		return
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	var until: int = Time.get_ticks_msec() + 20000
	while actor.get("work_kind") == DEPOSIT and Time.get_ticks_msec() < until:
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(actor.call("world_tile") == destination and colony.call("cargo_of", id) == cargo
			and int(colony.call("storage_total", lid, CAKE)) == 0,
			"failed arrival kept both original carried items"):
		finish()
		return
	rows = await open_site(right.tile)
	row = row_index(rows, DEPOSIT)
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_simulation_paused", false)
	until = Time.get_ticks_msec() + 20000
	while int(colony.call("storage_total", rid, CAKE)) != 2 and Time.get_ticks_msec() < until:
		await process_frame
	ck(actor.call("world_tile") == colony.call("building_interact_tile", rid)
		and int(colony.call("storage_total", rid, CAKE)) == 2
		and (colony.call("cargo_of", id) as Dictionary).is_empty()
		and bool(colony.call("pantry_meals_only", rid))
		and not bool(game.call("_automatic_storage_allows", rid, CAKE)),
		"other pantry receives the two exact items after physical travel, auto policy remains")
	finish()
