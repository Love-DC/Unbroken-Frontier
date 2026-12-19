extends "res://scripts/dev/test_data_ground_food_window.gd"

const FIXTURE_NUTRITION: float = 17.0


func exact_window() -> bool:
	return Guard.exact_native_window("uf-builtin-ground-edibility")


func finish() -> void:
	print("UF_BUILTIN_GROUND_EDIBLE passed=%d total=%d" % [passed, total])
	quit(0 if passed == 3 and total == 3 else 1)


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var changed: bool = "--nutrition-json" in OS.get_cmdline_user_args()
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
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
	for resident: String in ids:
		for job: String in Work.KNOWN_JOBS:
			game.call("set_work_priority", resident, job, 0)
		var worker: Node2D = game.call("_colonist_by_id", resident)
		game.call("_release_auto", worker)
		worker.call("stop")
	var tile: Vector2i = find_food_tile(actor.call("world_tile"))
	if tile.x == 32767 or not bool(game.call("_add_ground_items", tile, Meat, 2).get("ok", false)) \
			or not bool(game.call("_add_ground_items", tile, Food.MEAL_ITEM_ID, 1).get("ok", false)) \
			or not bool(game.call("_add_ground_items", tile, Food.FOOD_ITEM_ID, 1).get("ok", false)):
		finish()
		return
	game.call("debug_set_food", id, 55.0)
	var selected: bool = await choose_actor(actor, id)
	var rows: Array = await open_site(tile)
	var meat_row: int = row_index(rows, RAW_MEAT_ACTION)
	var berry: int = row_index(rows, "eat_ground_berry")
	var meal: int = row_index(rows, "eat_ground_meal")
	var nutrition: float = FIXTURE_NUTRITION if changed else 0.0
	if not ck(selected and ItemTypes.is_builtin(Meat) and Food.restore_for(Meat) == nutrition
			and meal >= 0 and berry > meal, "same built-in ID; meal then berry remain first"):
		finish()
		return
	if not changed:
		var refused: Dictionary = game.call("execute_context_action", RAW_MEAT_ACTION)
		ck(meat_row < 0 and not bool(refused.get("ok", false)), "original JSON does not offer or accept meat eating")
		ck(int(game.call("ground_item_count", tile, Meat)) == 2
			and is_equal_approx(float(colony.call("food_value", id)), 55.0),
			"refusal leaves both items and hunger unchanged")
		finish()
		return
	if not ck(meat_row > berry, "cold runtime offers the same visible meat ID after changing only nutrition JSON"):
		finish()
		return
	await click_row(meat_row)
	game.call("set_simulation_paused", false)
	var deadline: int = Time.get_ticks_msec() + 25000
	while Time.get_ticks_msec() < deadline and int(game.call("ground_item_count", tile, Meat)) == 2:
		await process_frame
	game.call("set_simulation_paused", true)
	var food: float = float(colony.call("food_value", id))
	ck(int(game.call("ground_item_count", tile, Meat)) == 1
		and int(game.call("ground_item_count", tile, Food.MEAL_ITEM_ID)) == 1
		and int(game.call("ground_item_count", tile, Food.FOOD_ITEM_ID)) == 1
		and food > 55.0 + FIXTURE_NUTRITION - 1.0 and food <= 55.0 + FIXTURE_NUTRITION,
		"click consumes one exact original meat stack unit and adds the declared food value")
	finish()
