extends SceneTree

## Isolated data pack and controlled stock, real production food dispatcher/work cycles.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const Mods := preload("res://scripts/rules/official_mods.gd")
const Plants := preload("res://scripts/rules/plant_extension.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const MOD := "garden.tableleaf"
const CROP := "crop.tableleaf"
var game: Node
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func ck(ok: bool) -> bool:
	total += 1
	passed += int(ok)
	print("CROP_STOCKPILE %s gate=%d" % ["PASS" if ok else "FAIL", total])
	return ok


func finish() -> void:
	print("UF_CROP_STOCKPILE passed=%d total=%d" % [passed, total])
	quit(0 if passed == 4 and total == 4 else 1)


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-crop-stockpile.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-crop-stockpile-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()




func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves") \
			or not FileAccess.file_exists("user://mods/" + MOD + ".json"):
		quit(2)
		return
	if not Launch.stage_new(root, {MOD: true}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	for i in range(120):
		await process_frame
	game.call("set_simulation_paused", true)
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2 or not ck(Food.restore_for(CROP) == 18.0 and bool(game.call("_stockpile_item_allowed", CROP))
			and not bool(game.call("_stockpile_item_allowed", Food.MEAL_ITEM_ID))
			and bool(game.call("_stockpile_item_allowed", "wood.log"))
			and bool(game.call("_stockpile_item_allowed", "food.raw_meat"))):
		finish()
		return
	var id := str(ids[0])
	var other := str(ids[1])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var origin: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var copy: Dictionary = game.call("duplicate_work_profile", game.call("work_profile_of", other))
	if not copy.get("ok", false) or not bool(game.call("assign_work_profile", [other], copy.id).get("ok", false)):
		finish()
		return
	for resident: String in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", resident, job, 1 if resident == id and job == Settings.JOB_HAULING else 0)
		var unit: Object = game.call("_colonist_by_id", resident)
		game.call("_release_auto", unit)
		unit.call("stop")
	var cells: Array[Vector2i] = []
	for dy in range(-4, 5):
		for dx in range(-4, 5):
			var tile := origin + Vector2i(dx, dy)
			if maxi(absi(dx), absi(dy)) < 2 or not bool(game.call("_stockpile_ground", tile)) \
					or bool(game.call("has_ground_items", tile)) or not bool(game.call("find_path", origin, tile, 256).get("ok", false)):
				continue
			cells.append(tile)
	if cells.size() < 2:
		finish()
		return
	var source := cells[0]
	var target := cells[-1]
	if not ck(int(game.call("mark_stockpile_rect", target, target, false)) == 1 and
			bool(game.call("_add_ground_items", source, CROP, 1).get("ok", false))):
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	var reserved := str(game.call("_food_target_key", source))
	if not bool(scheduler.call("claim", reserved, other)):
		finish()
		return
	game.call("set_simulation_paused", false)
	for i in range(140):
		await process_frame
	if not ck(int(game.call("ground_item_count", source, CROP)) == 1 and
			int(game.call("ground_item_count", target, CROP)) == 0 and (colony.call("cargo_of", id) as Dictionary).is_empty()):
		finish()
		return
	scheduler.call("release", reserved, other)
	var carried := false
	for i in range(1700):
		var cargo: Dictionary = colony.call("cargo_of", id)
		carried = carried or (cargo.get("item_type_id", "") == CROP and int(cargo.get("count", 0)) == 1)
		if int(game.call("ground_item_count", target, CROP)) == 1:
			break
		await process_frame
	ck(carried and int(game.call("ground_item_count", source, CROP)) == 0
		and int(game.call("ground_item_count", target, CROP)) == 1
		and (colony.call("cargo_of", id) as Dictionary).is_empty())
	finish()
