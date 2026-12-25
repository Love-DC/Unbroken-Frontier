extends SceneTree
## Run in a fresh /tmp/uf-manual-starvation.* HOME/XDG_DATA_HOME after importing the project.
const Fixture := preload("res://scenes/dev/production_test.tscn")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")

func _initialize() -> void:
	start.call_deferred()

func start() -> void:
	if Guard.exact_home("uf-manual-starvation.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var scene := Fixture.instantiate()
	var old := scene.get_node("ProductionDriver")
	scene.remove_child(old)
	old.free()
	scene.add_child(Probe.new())
	root.add_child(scene)

class Probe extends "res://scripts/dev/production_driver.gd":
	const FoodConfigScript := preload("res://scripts/world/food_config.gd")
	func _dispatch() -> void:
		await exercise()
		var total := (_report.checks as Dictionary).size()
		print("UF_MANUAL_VISIBLE_FOOD passed=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if total == 11 and _all_checks_ok() else 1)

	func exercise() -> void:
		if not await _prepare_world("uf_manual_starvation_visible_food"):
			return
		_controller.call("set_simulation_paused", true)
		var id := _colonist_id(0)
		var other := _colonist_id(1)
		var actor: Node = _controller.call("_colonist_by_id", id)
		var colony: Object = _controller.call("colony_object")
		var scheduler: Object = _controller.get("scheduler")
		var nutrition := FoodConfigScript.FOOD_ITEM_ID
		var here: Vector2i = actor.call("world_tile")
		var seed := await _seed(here, 1, nutrition)
		_check("visible real food is present while resident has empty cargo", bool(seed.get("ok", false))
			and (colony.call("cargo_of", id) as Dictionary).is_empty())
		var stocked: Array = _controller.call("_food_candidates", actor, id,
			{"calls": 0, "limit": 40}, {"visible": false, "hidden": false})
		_check("existing bounded search reaches the known pile", not stocked.is_empty())
		if stocked.is_empty():
			return
		var pile_key: String = str(stocked[0].get("key", ""))
		_controller.call("debug_set_food", id, FoodConfigScript.SEEK_THRESHOLD)
		_check("ordinary direct walk accepted", _issue_detour(_detour_tiles(here), 0))
		var goal: Vector2i = actor.get("path_goal_tile")
		var path: Array = actor.get("path_tiles").duplicate()
		_controller.call("_dispatch_food")
		_check("positive ordinary hunger preserves the manual walk", actor.get("work_source") == "manual"
			and actor.get("path_goal_tile") == goal)
		_controller.call("debug_set_food", id, 0.0)
		_controller.call("show_toast", "previous manual feedback")
		var blocked: bool = bool(scheduler.call("claim", pile_key, other))
		_controller.call("_dispatch_food")
		_check("failed food bid preserves manual path, feedback and other resident's claim", blocked
			and actor.get("work_source") == "manual" and actor.get("has_move_target")
			and actor.get("path_goal_tile") == goal and actor.get("path_tiles") == path
			and scheduler.call("owner_of", pile_key) == other
			and _controller.call("toast_text") == "previous manual feedback"
			and (colony.call("cargo_of", id) as Dictionary).is_empty())
		scheduler.call("release", pile_key, other)
		_controller.call("_dispatch_food")
		_check("zero food starts reachable known ground eating only after a bid wins",
			actor.get("work_kind") == "eat" and actor.get("has_work_target") and actor.get("work_source") != "manual")
		_check("accepted ground handoff records claim without early food or cargo change",
			scheduler.call("owner_of", pile_key) == id and colony.call("food_value", id) == 0.0
			and (colony.call("cargo_of", id) as Dictionary).is_empty()
			and _controller.call("toast_text") == tr("Food %d%% · very hungry") % 0)
		var bin := _place_finished(BuildingTypesScript.TYPE_WOOD_FOOD_BIN, STORAGE_ORIGINS)
		var stocked_bin: Dictionary = colony.call("add_storage", bin, nutrition, 1) if not bin.is_empty() else {}
		_check("second case has a stocked, visible pantry", bool(stocked_bin.get("ok", false))
			and _controller.call("tile_state", _origin_tile(bin)) == ExplorationScript.VISIBLE)
		if bin.is_empty():
			return
		_controller.call("select_colonist", 1)
		var worker: Node = _controller.call("_colonist_by_id", other)
		var worker_here: Vector2i = worker.call("world_tile")
		_check("second resident accepts their own manual move", _issue_detour(_detour_tiles(worker_here), 0))
		_controller.call("debug_set_food", other, 0.0)
		_controller.call("_dispatch_food")
		_check("zero food can start a real pantry recovery trip for another resident",
			worker.get("work_kind") == "eat" and worker.get("has_work_target")
			and worker.get("work_source") != "manual" and worker.get("work_tile") == _interact_tile(bin))
		_check("storage and ground claims are separate and pantry stock is not debited at assignment",
			scheduler.call("owner_of", "eat:storage:" + bin) == other
			and scheduler.call("owner_of", pile_key) == id
			and colony.call("storage_total", bin, nutrition) == 1 and colony.call("food_value", other) == 0.0)
