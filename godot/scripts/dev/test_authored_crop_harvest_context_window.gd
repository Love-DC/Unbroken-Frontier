extends "res://scripts/dev/test_authored_cabinet_window.gd"

## Only place a context-menu order on an existing visible, naturally grown crop.
const CROP_MOD := "garden.tableleaf"
const CROP_ITEM := "crop.tableleaf"
const Settings := preload("res://scripts/world/work_settings.gd")


func finish() -> void:
	print("UF_AUTHORED_CROP_HARVEST passed=%d total=%d" % [passed, total])
	quit(0 if passed == 3 and total == 3 else 1)


func find_ripe_crop(here: Vector2i) -> Dictionary:
	for radius in range(1, 9):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := here + Vector2i(x, y)
				var plant: Dictionary = game.call("_forage_info", tile, true)
				if not bool(plant.get("mature", false)) \
						or ItemTypes.harvest_item_id(int(plant.get("species", 0))) != CROP_ITEM:
					continue
				var route: Dictionary = game.call("_plan_adjacent", here, tile, 4, 4096)
				if bool(route.get("ok", false)):
					return {"tile": tile}
	return {}


func run() -> void:
	if not exact_window() or OS.get_cmdline_user_args() != PackedStringArray(["--authored-crop-harvest"]) \
			or DirAccess.dir_exists_absolute("user://saves") \
			or not FileAccess.file_exists("user://mods/" + CROP_MOD + ".json"):
		quit(2)
		return
	if not Launch.stage_new(root, {CROP_MOD: true}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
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
	if ids.is_empty():
		finish()
		return
	for resident: String in ids:
		for job: String in Settings.KNOWN_JOBS:
			game.call("set_work_priority", resident, job, 0)
		var pawn: Node2D = game.call("_colonist_by_id", resident)
		pawn.call("stop")
	var actor: Node2D = game.call("_colonist_by_id", str(ids[0]))
	var location := find_ripe_crop(actor.call("world_tile"))
	if location.is_empty():
		finish()
		return
	var tile: Vector2i = location.tile
	var settings: Object = game.get("work_settings")
	var rows := await open_site(tile)
	var row := row_index(rows, "authored_crop_harvest")
	if row < 0 or str(rows[row].label) != "Mark for harvest":
		finish()
		return
	await click_row(row)
	if not ck((settings.get("berry_marks") as Dictionary).has(tile),
			"real right-click marks this single ripe authored crop"):
		finish()
		return
	rows = await open_site(tile)
	row = row_index(rows, "authored_crop_harvest")
	if row < 0 or str(rows[row].label) != "Cancel harvest designation":
		finish()
		return
	await click_row(row)
	if not ck(not (settings.get("berry_marks") as Dictionary).has(tile),
			"same crop's cancel removes only its existing designation"):
		finish()
		return
	rows = await open_site(tile)
	row = row_index(rows, "authored_crop_harvest")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("set_work_priority", str(ids[0]), Settings.JOB_FORAGING, 1)
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 30000
	while int(game.call("ground_item_count", tile, CROP_ITEM)) == 0 and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	ck(int(game.call("ground_item_count", tile, CROP_ITEM)) > 0
		and (settings.get("berry_marks") as Dictionary).has(tile),
		"existing worker harvests the exact registered crop and keeps the ordinary recurring designation")
	finish()
