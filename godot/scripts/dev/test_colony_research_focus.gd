extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Research := preload("res://scripts/world/research_tree.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const World := preload("res://scripts/world/exploration_state.gd")
var game: Node2D
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_COLONY_RESEARCH_FOCUS passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func nearest_building(colony: Object, type_id: String, here: Vector2i, aside: Vector2i) -> Dictionary:
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius or (x * aside.x + y * aside.y) <= 0:
					continue
				var at := here + Vector2i(x, y)
				if int(game.call("tile_state", at)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.RIGHT)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.DOWN)) != World.VISIBLE:
					continue
				if game.call("_colonist_on_tile", at) != null or game.call("_colonist_on_tile", at + Vector2i.RIGHT) != null:
					continue
				if not bool((game.call("_plan_direct", here, at + Vector2i.DOWN, 2000) as Dictionary).get("ok", false)):
					continue
				var placed: Dictionary = colony.call("place_building", type_id, at)
				if bool(placed.get("ok", false)):
					return {"id": str(placed.id), "tile": at}
	return {}



func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-colony-research-focus-") \
			or not ProjectSettings.globalize_path("user://").replace("\\", "/").to_lower().begins_with(home.to_lower() + "/") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	game.call("set_simulation_paused", true)
	for _i in 100:
		await process_frame
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var a := str(ids[0])
	var b := str(ids[1])
	var first: Node = game.call("_colonist_by_id", a)
	var second: Node = game.call("_colonist_by_id", b)
	var here: Vector2i = first.call("world_tile")
	var colony: Object = game.call("colony_object")
	var primary := nearest_building(colony, Buildings.TYPE_RESEARCH_BENCH, here, Vector2i.LEFT)
	var alternate := nearest_building(colony, Buildings.TYPE_RESEARCH_BENCH, here, Vector2i.RIGHT)
	if primary.is_empty() or alternate.is_empty():
		finish()
		return
	var first_bench := str(primary.id)
	var other_bench := str(alternate.id)
	var manual := Research.TECH_STOCK_PLANNING
	var automatic := Research.TECH_DEEP_DRILLING
	game.call("debug_split_profiles")
	for resident in ids:
		var id := str(resident)
		var node: Node = game.call("_colonist_by_id", id)
		node.call("stop")
		game.call("_release_auto", node)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
		game.call("debug_set_food", id, 90.0)
	game.call("set_work_priority", a, Settings.JOB_RESEARCH, 2)
	game.call("_dispatch_pass")
	var scheduler: Object = game.get("scheduler")
	if str(scheduler.call("owner_of", "research:" + automatic)) != a \
			or str(scheduler.call("owner_of", "research:" + manual)) != "":
		finish()
		return
	passed += 1
	if not choose_focus(primary.tile) or not choose_focus(primary.tile) \
			or not str(game.call("_active_automatic_research_focus")).is_empty() \
			or not choose_focus(primary.tile):
		finish()
		return
	var prior_goal: Vector2 = first.get("move_target")
	game.call("set_work_priority", b, Settings.JOB_RESEARCH, 2)
	game.call("_dispatch_pass")
	if str(scheduler.call("owner_of", "research:" + automatic)) == a \
			and str(scheduler.call("owner_of", "research:" + manual)) == b \
			and str(first.get("work_building_id")) == first_bench \
			and first.get("move_target") == prior_goal \
			and str(second.get("work_building_id")) == other_bench \
			and str(second.get("work_source")) == "auto":
		passed += 1
	for _i in 650:
		if bool(colony.call("is_unlocked", manual)) and bool(colony.call("is_unlocked", automatic)):
			break
		game.call("debug_step_colonists", 0.05)
	if bool(colony.call("is_unlocked", manual)) and bool(colony.call("is_unlocked", automatic)) \
			and str(game.call("_active_automatic_research_focus")).is_empty() \
			and not choose_focus(primary.tile):
		passed += 1
	game.call("_dispatch_pass")
	var scanner := Research.TECH_SCANNER
	if str(scheduler.call("owner_of", "research:" + scanner)) in [a, b] \
			or bool(colony.call("is_unlocked", scanner)):
		passed += 1
	finish()


func choose_focus(tile: Vector2i) -> bool:
	var screen: Vector2 = game.get_global_transform_with_canvas() * World.tile_center_world(tile)
	var data: Dictionary = game.call("context_actions_at_screen", screen)
	for action: Dictionary in data.get("actions", []):
		if str(action.get("id", "")) == "automatic_research_focus":
			return bool((game.call("execute_context_action", "automatic_research_focus") as Dictionary).get("ok", false))
	return false
