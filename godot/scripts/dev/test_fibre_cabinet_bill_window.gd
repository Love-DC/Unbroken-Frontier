extends "res://scripts/dev/test_authored_bill_window.gd"

const FIBRE_MOD := "garden.fibre_cabinet"
const OTHER := "garden.reed_source"
const FIBRE_BOX := "garden.fibre_box"
const REED_BOX := "garden.reed_box"
const FIBRE := ItemTypes.ID_PLANT_MATERIAL
const REED := "crop.basket_reed"


func exact_window() -> bool:
	return Guard.exact_native_window("uf-fibre-cabinet-bill")


func finish() -> void:
	print("UF_FIBRE_CABINET_BILL passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)


func fixture_valid() -> bool:
	var manifests: Dictionary = {}
	for id: String in Mods.INSTALLED:
		manifests[id] = Catalog.read(id, true).get("data", {})
	manifests[FIBRE_MOD] = Catalog.read(FIBRE_MOD, false).get("data", {})
	if not Mods._resolve(manifests, {FIBRE_MOD: true}).ok or ItemTypes.is_valid_id(REED):
		return false
	for bad: String in ["food.berry", "food.raw_meat", "game.missing"]:
		var bad_bill: Dictionary = manifests.duplicate(true)
		bad_bill[FIBRE_MOD].buildings[1].materials = {bad: 1}
		if Mods._resolve(bad_bill, {FIBRE_MOD: true}).ok:
			return false
	var cross_pack: Dictionary = manifests.duplicate(true)
	cross_pack[OTHER] = {"schema": 1, "id": OTHER, "version": 1, "default_enabled": false,
		"provider": "content", "plants": cross_pack[FIBRE_MOD].plants}
	cross_pack[FIBRE_MOD].erase("plants")
	if Mods._resolve(cross_pack, {FIBRE_MOD: true, OTHER: true}).ok:
		return false
	cross_pack[FIBRE_MOD].requires = {OTHER: 1}
	return Mods._resolve(cross_pack, {FIBRE_MOD: true, OTHER: true}).ok \
		and not Mods._resolve(cross_pack, {FIBRE_MOD: true}).ok


func place_by_mouse(type: String, here: Vector2i) -> String:
	game.call("toggle_architect")
	if not bool(game.call("choose_building", type).get("ok", false)):
		return ""
	var plan: Dictionary = find_site(here)
	if plan.is_empty():
		return ""
	var tile: Vector2i = plan.tile
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(8)
	await mouse(point(tile))
	if bool(game.call("architect_status").get("active", false)):
		game.call("toggle_architect")
	return str(game.call("building_at", tile).get("id", ""))


func ground_site(here: Vector2i, avoid: Vector2i = Vector2i(32767, 32767)) -> Vector2i:
	for radius in range(1, 5):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				var tile: Vector2i = here + Vector2i(x, y)
				if maxi(absi(x), absi(y)) != radius or tile == avoid \
						or game.call("tile_state", tile) != World.VISIBLE \
						or not bool(game.call("is_tile_walkable", tile)) \
						or game.call("_colonist_on_tile", tile) != null \
						or bool(game.call("has_ground_items", tile)):
					continue
				if bool(game.call("find_path", here, tile, 2048).get("ok", false)):
					return tile
	return Vector2i(32767, 32767)


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not ck(fixture_valid(), "own crop and declared dependency accepted; unknown, food and undeclared dependency refused"):
		finish()
		return
	if not Launch.stage_new(root, {FIBRE_MOD: true}).ok \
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
	var aid: String = str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", aid)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var labour: Array[String] = ["hauling", "construction", "production", "foraging", "chopping", "mining"]
	for resident: String in ids:
		var worker: Node2D = game.call("_colonist_by_id", resident)
		game.call("_release_auto", worker)
		worker.call("stop")
		for job: String in labour:
			game.call("set_work_priority", resident, job, 0)
	var fibre_box: String = await place_by_mouse(FIBRE_BOX, here)
	var reed_box: String = await place_by_mouse(REED_BOX, here)
	if not ck(not fibre_box.is_empty() and not reed_box.is_empty() and fibre_box != reed_box
			and colony.call("missing_materials", fibre_box) == {FIBRE: 2}
			and colony.call("missing_materials", reed_box) == {REED: 3}
			and Buildings.build_materials(Buildings.TYPE_WOOD_STORAGE) == {ItemTypes.ID_WOOD_LOG: 4},
			"ordinary Architect placements have exact new bills; base wood bin is unchanged"):
		finish()
		return
	var fibre_tile: Vector2i = ground_site(here)
	var reed_tile: Vector2i = ground_site(here, fibre_tile)
	if not ck(fibre_tile.x != 32767 and reed_tile.x != 32767
			and bool(game.call("_add_ground_items", fibre_tile, FIBRE, 2).get("ok", false))
			and bool(game.call("_add_ground_items", reed_tile, REED, 3).get("ok", false))
			and not bool(colony.call("is_complete", fibre_box)) and not bool(colony.call("is_complete", reed_box)),
			"both real loose stacks are present before any resident delivers"):
		finish()
		return
	for resident: String in ids:
		game.call("set_work_priority", resident, "hauling", 1)
		game.call("set_work_priority", resident, "construction", 1)
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	var end: int = Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < end:
		if bool(colony.call("is_complete", fibre_box)) and bool(colony.call("is_complete", reed_box)):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(bool(colony.call("is_complete", fibre_box)) and bool(colony.call("is_complete", reed_box))
		and colony.call("delivered_of", fibre_box) == {FIBRE: 2}
		and colony.call("delivered_of", reed_box) == {REED: 3}
		and int(game.call("ground_item_count", fibre_tile, FIBRE)) == 0
		and int(game.call("ground_item_count", reed_tile, REED)) == 0,
		"ordinary logistics take both physical stacks and finish their own cabinet")
	ck(colony.call("storage_accepted_items", fibre_box) == [ItemTypes.ID_WOOD_LOG]
		and colony.call("storage_accepted_items", reed_box) == [ItemTypes.ID_WOOD_PLANK]
		and not bool(colony.call("can_accept_storage", reed_box, REED, 1).get("ok", false)),
		"the finished containers still obey their declared contents rules")
	finish()
