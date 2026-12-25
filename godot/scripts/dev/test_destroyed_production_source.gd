extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const World := preload("res://scripts/world/exploration_state.gd")
var game: Node
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_DESTROYED_PRODUCTION_SOURCE passed=%d total=4" % passed)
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
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-destroyed-production-source-") \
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
	var maker: Node = game.call("_colonist_by_id", a)
	var other: Node = game.call("_colonist_by_id", b)
	var here: Vector2i = maker.call("world_tile")
	var colony: Object = game.call("colony_object")
	var lost := nearest_building(colony, Buildings.TYPE_WOOD_STORAGE, here, Vector2i.LEFT)
	var backup := nearest_building(colony, Buildings.TYPE_WOOD_STORAGE, here, Vector2i.RIGHT)
	var machine := nearest_building(colony, Buildings.TYPE_WOOD_WORKSHOP, here, Vector2i.DOWN)
	if lost.is_empty() or backup.is_empty() or machine.is_empty():
		finish()
		return
	var src := str(lost.id)
	var fallback := str(backup.id)
	var bench := str(machine.id)
	var log := Items.ID_WOOD_LOG
	game.call("debug_split_profiles")
	for resident in ids:
		var id := str(resident)
		var actor: Node = game.call("_colonist_by_id", id)
		actor.call("stop")
		game.call("_release_auto", actor)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
		game.call("debug_set_food", id, 90.0)
	game.call("set_work_priority", a, Settings.JOB_PRODUCTION, 4)
	if int((colony.call("add_storage", src, log, 1) as Dictionary).get("accepted", 0)) != 1 \
			or not bool((game.call("command_set_production", bench, true, 1) as Dictionary).get("ok", false)):
		finish()
		return
	game.call("_dispatch_pass")
	var scheduler: Object = game.get("scheduler")
	var key := "produce:" + bench
	var assignments: Dictionary = game.get("_auto_assignments")
	var initial: Dictionary = assignments.get(a, {})
	if str(scheduler.call("owner_of", key)) != a or str(initial.get("storage", "")) != src \
			or str(maker.get("work_kind")) != "produce_fetch" or not bool(maker.get("has_move_target")):
		finish()
		return
	var before: Dictionary = colony.call("cargo_of", a)
	var report: Array = game.call("production_report", bench)
	var progress: float = float(report[0].get("progress", -1.0))
	var hp := int(colony.call("building_health", src))
	game.call("apply_structure_damage", src, 1)
	if str(scheduler.call("owner_of", key)) == a and bool(maker.get("has_move_target")) \
			and int(colony.call("building_health", src)) == hp - 1:
		passed += 1
	if int((colony.call("add_storage", fallback, log, 1) as Dictionary).get("accepted", 0)) != 1:
		finish()
		return
	game.call("select_colonist", 1)
	var start: Vector2i = other.call("world_tile")
	for offset: Vector2i in [Vector2i.DOWN, Vector2i.UP, Vector2i.RIGHT, Vector2i.LEFT]:
		if bool(game.call("command_selected_move", World.tile_center_world(start + offset))) and bool(other.get("has_move_target")):
			break
	var walking := bool(other.get("has_move_target"))
	var prior_goal: Vector2 = other.get("move_target")
	game.call("apply_structure_damage", src, hp)
	report = game.call("production_report", bench)
	if not bool(colony.call("has_building", src)) and not bool(maker.get("has_move_target")) \
			and str(scheduler.call("owner_of", key)).is_empty() and colony.call("cargo_of", a) == before \
			and bool(report[0].enabled) and int(report[0].remaining) == 1 and is_equal_approx(float(report[0].progress), progress):
		passed += 1
	if walking and bool(other.get("has_move_target")) and other.get("move_target") == prior_goal:
		passed += 1
	game.call("_dispatch_pass")
	assignments = game.get("_auto_assignments")
	var rerouted: Dictionary = assignments.get(a, {})
	if str(scheduler.call("owner_of", key)) != a or str(rerouted.get("storage", "")) != fallback:
		finish()
		return
	for _i in 600:
		if not bool(colony.call("production_enabled", bench)):
			break
		game.call("debug_step_colonists", 0.05)
	var interact: Vector2i = colony.call("building_interact_tile", bench)
	var boards := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			boards += int(game.call("ground_item_count", interact + Vector2i(x, y), Items.ID_WOOD_PLANK))
	if int(colony.call("storage_total", fallback)) == 0 and boards == 1 \
			and not bool(colony.call("production_enabled", bench)) and int(colony.call("production_remaining", bench)) == 0:
		passed += 1
	finish()
