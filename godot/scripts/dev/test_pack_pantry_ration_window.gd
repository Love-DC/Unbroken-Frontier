extends "res://scripts/dev/test_authored_cabinet_window.gd"

const Settings := preload("res://scripts/world/work_settings.gd")
const Food := preload("res://scripts/world/food_config.gd")


func finish() -> void:
	print("UF_PANTRY_RATION passed=%d total=%d" % [passed, total])
	quit(0 if passed == 3 and total == 3 else 1)


func normal_move_destination(from: Vector2i) -> Variant:
	game.call("debug_move_camera", World.tile_center_world(from))
	await frames(8)
	for offset: Vector2i in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
		var tile := from + offset
		var context: Dictionary = game.call("context_actions_at_screen", point(tile))
		var target: Dictionary = context.get("target", {})
		if target.get("kind", "") == "tile" and bool(target.get("visible", false)) \
				and bool(target.get("walkable", false)) and (context.get("actions", []) as Array).is_empty():
			var path: Dictionary = game.call("_plan_direct", from, tile, 4096)
			if bool(path.get("ok", false)):
				return tile
	return null


func run() -> void:
	if not exact_window() or OS.get_cmdline_user_args() != PackedStringArray(["--pantry-ration"]) \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	for resident: String in ids:
		for job: String in Settings.KNOWN_JOBS:
			game.call("set_work_priority", resident, job, 0)
		var pawn: Node2D = game.call("_colonist_by_id", resident)
		game.call("_release_auto", pawn)
		pawn.call("stop")
		game.call("debug_set_food", resident, 90.0)
	var id := str(ids[0])
	var a: Node2D = game.call("_colonist_by_id", id)
	var colony: Object = game.call("colony_object")
	var scheduler: Object = game.get("scheduler")
	var pantry := nearest_building(colony, Buildings.TYPE_WOOD_FOOD_BIN, a.call("world_tile"), Vector2i.DOWN)
	if pantry.is_empty() or not await choose_actor(a, id):
		finish()
		return
	var bin := str(pantry.id)
	if not bool(colony.call("add_storage", bin, Food.MEAL_ITEM_ID, 1).get("ok", false)) \
			or not bool(colony.call("add_storage", bin, Food.FOOD_ITEM_ID, 1).get("ok", false)):
		finish()
		return
	var reservation := "eat:storage:" + bin
	if not bool(scheduler.call("claim", reservation, str(ids[1]))):
		finish()
		return
	var rows := await open_site(pantry.tile)
	if not ck(bool(hud.call("context_menu_open")) and row_index(rows, "pack_pantry_ration") < 0
			and int(colony.call("storage_total", bin, Food.MEAL_ITEM_ID)) == 1
			and str(scheduler.call("owner_of", reservation)) == str(ids[1]),
		"existing meal reservation hides packing and keeps the shared stock"):
		finish()
		return
	hud.call("close_context_menu")
	scheduler.call("release", reservation, str(ids[1]))
	rows = await open_site(pantry.tile)
	var pack := row_index(rows, "pack_pantry_ration")
	if pack < 0:
		finish()
		return
	await click_row(pack)
	if str(a.get("work_kind")) != "retrieve" or int(colony.call("carried_count", id)) != 0:
		finish()
		return
	var deadline := Time.get_ticks_msec() + 22000
	game.call("set_simulation_paused", false)
	while int(colony.call("carried_count", id)) < 1 and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	var cargo: Dictionary = colony.call("cargo_of", id)
	var interact: Vector2i = colony.call("building_interact_tile", bin)
	if not ck(cargo.get("item_type_id", "") == Food.MEAL_ITEM_ID and int(cargo.get("count", 0)) == 1
			and int(colony.call("storage_total", bin, Food.MEAL_ITEM_ID)) == 0
			and int(colony.call("storage_total", bin, Food.FOOD_ITEM_ID)) == 1
			and float(colony.call("food_value", id)) < 91.0 and at_output(interact, Food.MEAL_ITEM_ID) == 0,
		"walk reaches the pantry and carries exactly one cooked meal without eating or dropping it"):
		finish()
		return
	var exit: Variant = await normal_move_destination(a.call("world_tile"))
	if not exit is Vector2i:
		finish()
		return
	await mouse(point(exit), MOUSE_BUTTON_RIGHT)
	game.call("set_simulation_paused", false)
	deadline = Time.get_ticks_msec() + 16000
	while a.call("world_tile") != exit and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	ck(a.call("world_tile") == exit and (colony.call("cargo_of", id) as Dictionary) == cargo,
		"ordinary map movement leaves the packed personal ration intact")
	finish()
