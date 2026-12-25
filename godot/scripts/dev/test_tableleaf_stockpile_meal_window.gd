extends "res://scripts/dev/test_authored_cabinet_window.gd"

const Settings := preload("res://scripts/world/work_settings.gd")
const Food := preload("res://scripts/world/food_config.gd")
const CROP_PACK := "garden.tableleaf"
const LEAF_RECIPE := "garden.leaf_meal"
const LEAF := "crop.tableleaf"


func finish() -> void:
	print("UF_TABLELEAF_STOCKPILE_MEAL passed=%d total=%d" % [passed, total])
	quit(0 if passed == 3 and total == 3 else 1)


func garden_buffer(from: Vector2i, item: String, excluded: Variant = null) -> Variant:
	for offset: Vector2i in [Vector2i.LEFT * 2, Vector2i.RIGHT * 2, Vector2i.DOWN * 2, Vector2i(-2, 1)]:
		var tile := from + offset
		if tile == excluded or not bool(game.call("_stockpile_ground", tile)):
			continue
		var path: Dictionary = game.call("_plan_direct", tile, from, 4096)
		if bool(path.get("ok", false)) and int(game.call("mark_stockpile_rect", tile, tile, false)) == 1:
			var pile: Dictionary = game.call("debug_add_ground_items", tile, item, 1)
			if bool(pile.get("ok", false)):
				return tile
	return null


func run() -> void:
	if not exact_window() or OS.get_cmdline_user_args() != PackedStringArray(["--tableleaf-stockpile-meal"]) \
			or DirAccess.dir_exists_absolute("user://saves") \
			or not FileAccess.file_exists("user://mods/" + CROP_PACK + ".json") \
			or not FileAccess.file_exists("user://mods/" + LEAF_RECIPE + ".json"):
		quit(2)
		return
	if not Launch.stage_new(root, {CROP_PACK: true, LEAF_RECIPE: true}).ok \
			or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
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
	var a: Node2D = game.call("_colonist_by_id", str(ids[0]))
	var colony: Object = game.call("colony_object")
	var stove := nearest_building(colony, Buildings.TYPE_WOOD_COOKSTOVE, a.call("world_tile"), Vector2i.RIGHT)
	if stove.is_empty():
		finish()
		return
	var bench := str(stove.id)
	var interact: Vector2i = colony.call("building_interact_tile", bench)
	var leaf_tile: Variant = garden_buffer(interact, LEAF)
	var berry_tile: Variant = garden_buffer(interact, Food.FOOD_ITEM_ID, leaf_tile)
	if not leaf_tile is Vector2i or not berry_tile is Vector2i:
		finish()
		return
	var rows := await open_site(stove.tile)
	var alternate := row_index(rows, "alternate_recipe:" + LEAF_RECIPE)
	if not ck(alternate >= 0 and Food.restore_for(LEAF) > 0.0
			and (colony.call("storage_ids") as Array).is_empty(),
		"the installed crops and recipe are selectable with no cupboard fallback"):
		finish()
		return
	await click_row(alternate)
	var scheduler: Object = game.get("scheduler")
	var claim: String = game.call("_food_target_key", leaf_tile)
	var owner := str(ids[1])
	if not bool(scheduler.call("claim", claim, owner)):
		finish()
		return
	game.call("set_work_priority", str(ids[0]), Settings.JOB_PRODUCTION, 1)
	var offer: Array = game.call("_production_candidates", ids)
	if not ck(offer.is_empty() and str(scheduler.call("owner_of", claim)) == owner
			and str(colony.call("production_recipe_of", bench)) == LEAF_RECIPE
			and int(game.call("ground_item_count", leaf_tile, LEAF)) == 1
			and int(game.call("ground_item_count", berry_tile, Food.FOOD_ITEM_ID)) == 1,
		"an older dining claim protects the exact leaf; the active recipe does not silently use the berry"):
		finish()
		return
	scheduler.call("release", claim, owner)
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 32000
	while at_output(interact, Food.MEAL_ITEM_ID) == 0 and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	ck(at_output(interact, Food.MEAL_ITEM_ID) == 1
		and int(game.call("ground_item_count", leaf_tile, LEAF)) == 0
		and int(game.call("ground_item_count", berry_tile, Food.FOOD_ITEM_ID)) == 1,
		"actual cooker walks to the marked buffer, consumes only its tableleaf and drops one cooked meal")
	finish()
