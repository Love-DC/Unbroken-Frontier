extends SceneTree
## Run Godot 4.7.2 headless with a fresh /tmp/uf-warehouse-tie.* profile.
const Fixture := preload("res://scenes/dev/production_test.tscn")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")

func _initialize() -> void:
	start.call_deferred()

func start() -> void:
	if Guard.exact_home("uf-warehouse-tie.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var scene := Fixture.instantiate()
	var old := scene.get_node("ProductionDriver")
	scene.remove_child(old)
	old.free()
	scene.add_child(Probe.new())
	root.add_child(scene)

class Probe extends "res://scripts/dev/production_driver.gd":
	const LOG := ItemTypesScript.ID_WOOD_LOG

	func _dispatch() -> void:
		await exercise()
		var n := (_report.checks as Dictionary).size()
		print("UF_WAREHOUSE_TIE passed=%d total=%d" % [_passed_count(), n])
		get_tree().quit(0 if n == 6 and _all_checks_ok() else 1)

	func exercise() -> void:
		if not await _prepare_world("uf_warehouse_tie"):
			return
		_controller.call("set_simulation_paused", true)
		var first := _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
		var second := _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
		var ledger: Object = _controller.call("colony_object")
		var id := _colonist_id(0)
		var worker: Node = _controller.call("_colonist_by_id", id)
		_check("two distinct physical parallel destinations", worker != null and not first.is_empty() and not second.is_empty() and first != second)
		if worker == null or first.is_empty() or second.is_empty() or first == second:
			return
		var left: Vector2i = ledger.call("building_interact_tile", first)
		var right: Vector2i = ledger.call("building_interact_tile", second)
		var middle := (left + right) / 2
		var equal_from: Variant = null
		for radius in range(5):
			for y in range(-radius, radius + 1):
				for x in range(-radius, radius + 1):
					if maxi(absi(x), absi(y)) != radius:
						continue
					var from := middle + Vector2i(x, y)
					if from == left or from == right:
						continue
					var a: Dictionary = _controller.call("_plan_direct", from, left, 4096)
					var b: Dictionary = _controller.call("_plan_direct", from, right, 4096)
					if a.get("ok", false) and b.get("ok", false) and is_equal_approx(float(a.cost), float(b.cost)):
						equal_from = from
						break
				if equal_from != null:
					break
			if equal_from != null:
				break
		_check("physical walkability admits an equal-cost origin", equal_from is Vector2i)
		if not equal_from is Vector2i:
			return
		_controller.call("debug_move_colonist_keep_work", 0, ExplorationScript.tile_center_world(equal_from))
		_set_priority(id, WorkSettingsScript.JOB_HAULING, 1)
		var cargo: Dictionary = ledger.call("add_cargo", id, LOG, 1)
		var candidates: Array = _controller.call("_haul_candidates", [id]).filter(func(row):
			return row.get("carrier") == id and row.get("job") == WorkSettingsScript.JOB_HAULING and row.get("item") == LOG and row.get("building") in [first, second])
		_check("normal provider offers both destinations for the same real cargo", cargo.ok and candidates.size() == 2)
		if candidates.size() != 2:
			return
		var ordering := [first, second]
		ordering.sort()
		var expected: String = ordering[0]
		for i in range(2):
			var ranked := candidates.duplicate(true)
			for row: Dictionary in ranked:
				row["priority"] = 1
			var measured: Array = _controller.call("_measure_candidates", worker, id, ranked, {"calls": 0, "limit": 100})
			_check("measured physical costs tie and prefer stable ID (provider order %d)" % i,
				measured.size() == 2 and is_equal_approx(float(measured[0].cost), float(measured[1].cost))
				and measured[0].building == expected, str(measured))
			candidates.reverse()
		_controller.call("set_simulation_paused", false)
		_controller.call("debug_dispatch_now")
		_check("normal assignment picks the same store without consuming cargo early",
			worker.get("work_building_id") == expected and ledger.call("cargo_id_of", id) == cargo.get("cargo_id")
			and ledger.call("storage_total_all", LOG) == 0)
