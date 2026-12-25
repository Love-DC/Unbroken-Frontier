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
		print("UF_MANUAL_STARVATION passed=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if total == 9 and _all_checks_ok() else 1)

	func exercise() -> void:
		if not await _prepare_world("uf_manual_starvation"):
			return
		_controller.call("set_simulation_paused", true)
		var id := _colonist_id(0)
		var actor: Node = _controller.call("_colonist_by_id", id)
		var colony: Object = _controller.call("colony_object")
		var cargo: Dictionary = colony.call("add_cargo", id, FoodConfigScript.FOOD_ITEM_ID, 1)
		_check("real edible cargo is on hand", bool(cargo.get("ok", false)))
		_controller.call("debug_set_food", id, FoodConfigScript.SEEK_THRESHOLD)
		_check("direct walk accepted", _issue_detour(_detour_tiles(actor.call("world_tile")), 0))
		var goal: Vector2i = actor.get("path_goal_tile")
		_controller.call("show_toast", "prior feedback")
		_controller.call("_tick_food_state", 1.0)
		_controller.call("_dispatch_food")
		_check("ordinary low food preserves direct walk", colony.call("should_seek_food", id) and colony.call("food_value", id) > 0.0 and bool(actor.get("has_move_target")) and actor.get("work_source") == "manual" and actor.get("path_goal_tile") == goal and _controller.call("toast_text") == "prior feedback")
		# Start half a normal step above zero, then use the actual health/food tick.
		_controller.call("debug_set_food", id, FoodConfigScript.DRAIN_PER_SIMULATED_SECOND / 2.0)
		var health: float = colony.call("health_value", id)
		_controller.call("_tick_food_state", 1.0)
		_check("same simulation step reaches zero and deals starvation damage", colony.call("food_value", id) == 0.0 and colony.call("health_value", id) < health and colony.call("is_alive", id))
		_controller.call("_dispatch_food")
		_check("zero food yields to existing carried-food order", actor.get("work_kind") == "eat" and bool(actor.get("has_work_target")) and actor.get("work_source") != "manual" and _controller.call("toast_text") == tr("Food %d%% · very hungry") % 0)
		_check("routing decision does not duplicate or preconsume cargo", colony.call("cargo_id_of", id) == cargo.get("cargo_id") and colony.call("cargo_of", id).get("count") == 1)
		_controller.call("show_toast", "prior feedback")
		_controller.call("_dispatch_food")
		_check("second pass keeps the same recovery order", actor.get("work_kind") == "eat" and colony.call("cargo_id_of", id) == cargo.get("cargo_id") and _controller.call("toast_text") == "prior feedback")
		# A non-edible load cannot start life-saving action; keep both it and the manual command.
		var other := _colonist_id(1)
		var worker: Node = _controller.call("_colonist_by_id", other)
		var timber: Dictionary = colony.call("add_cargo", other, ItemTypesScript.ID_WOOD_LOG, 1)
		_controller.call("select_colonist", 1)
		_check("second direct walk accepted with a non-food load", bool(timber.get("ok", false)) and _issue_detour(_detour_tiles(worker.call("world_tile")), 0))
		_controller.call("debug_set_food", other, 0.0)
		_controller.call("_dispatch_food")
		_check("no carried food leaves direct walk and timber intact", worker.get("work_source") == "manual" and bool(worker.get("has_move_target")) and colony.call("cargo_id_of", other) == timber.get("cargo_id") and _controller.call("toast_text") == "prior feedback")
