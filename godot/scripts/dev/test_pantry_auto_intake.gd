extends SceneTree

const Fixture := preload("res://scenes/dev/production_test.tscn")
const Save := preload("res://scripts/world/world_save.gd")
const PANTRY_SLOT := "pantry_intake_ci"

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var windows := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if windows else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if windows else "godot") + "/app_userdata/Unbroken Frontier")
	var cold := OS.get_cmdline_user_args() == PackedStringArray(["--pantry-cold"])
	if not home.is_absolute_path() or home != home.simplify_path() or not home.get_file().begins_with("uf-pantry-intake-") \
			or (actual.to_lower() != expected.to_lower() if windows else actual != expected) \
			or (not cold and DirAccess.dir_exists_absolute("user://saves")) \
			or (cold and not Save.new(PANTRY_SLOT).has_save_file()):
		quit(2)
		return
	var scene := Fixture.instantiate()
	var old := scene.get_node("ProductionDriver")
	scene.remove_child(old)
	old.free()
	var driver := PantryDriver.new()
	driver.cold = cold
	scene.add_child(driver)
	root.add_child(scene)

class PantryDriver extends "res://scripts/dev/production_driver.gd":
	const BERRY := "food.berry"
	const MEAL := "food.meal"
	const BIN := "wood_food_bin"
	const STOVE := "wood_cookstove"
	const TEST_SLOT := "pantry_intake_ci"
	var cold := false

	func _dispatch() -> void:
		if cold:
			await verify()
		else:
			await exercise()
		var total := (_report["checks"] as Dictionary).size()
		print("UF_PANTRY_INTAKE phase=%s passed=%d total=%d" % ["cold" if cold else "play", _passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() and total == (6 if cold else 19) else 1)

	func choose_mode(id: String, action: String) -> bool:
		var tile := _origin_tile(id)
		_controller.call("debug_move_colonist_keep_work", 1, ExplorationScript.tile_center_world(tile + Vector2i(0, 2)))
		(_controller.get("fog") as Object).call("refresh_visible")
		_focus(tile)
		await _wait_frames(3)
		var payload: Dictionary = _controller.call("context_actions_at_screen", _world_to_screen(tile))
		if not _has_action(payload, action):
			return false
		return bool(_controller.call("execute_context_action", action).get("ok", false))

	func exercise() -> void:
		var started := await _prepare_world(TEST_SLOT)
		if not started:
			return
		_controller.call("set_simulation_paused", true)
		_controller.call("debug_split_profiles")
		var colony: Object = _controller.call("colony_object")
		var a := _place_finished(BIN, WORKSHOP_ORIGINS)
		var b := _place_finished(BIN, WORKSHOP_ORIGINS)
		var stove := _place_finished(STOVE, [Vector2i(4, 6), Vector2i(6, 4), Vector2i(6, 8)])
		_check("two completed pantries and a stove", a != "" and b != "" and stove != "")
		if a.is_empty() or b.is_empty() or stove.is_empty():
			return
		var old_data: Dictionary = colony.call("serialize")
		var legacy := ColonyStateScript.new()
		_check("legacy absent field is mixed in both pantries", legacy.deserialize(old_data)
			and not bool(legacy.get_building(a).get("pantry_meals_only", false))
			and not bool(legacy.get_building(b).get("pantry_meals_only", false)))
		var label := await choose_mode(b, "pantry_meals_only")
		_check("real pantry context offers a per-building mode", label)
		if not label:
			return
		_check("sets only one pantry", colony.call("pantry_meals_only", b) and not colony.call("pantry_meals_only", a))
		colony.call("add_storage", a, BERRY, 2)
		var tile: Vector2i = colony.call("building_interact_tile", a)
		_controller.call("debug_move_colonist_keep_work", 0, ExplorationScript.tile_center_world(tile))
		var worker: Node = _controller.get_node("Colonists").get_child(0)
		_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 3)
		colony.call("add_cargo", CARRIER, BERRY, 1)
		_controller.call("set_simulation_paused", false)
		_controller.call("debug_dispatch_now")
		var dispatched: bool = worker.get("work_kind") == "haul" and worker.get("work_building_id") == a
		_controller.call("set_simulation_paused", true)
		_check("sole hauler gets the mixed pantry, not the meals-only pantry", dispatched)
		if not dispatched:
			return
		var switched := await choose_mode(a, "pantry_meals_only")
		_check("switches destination while berries are in transit", switched)
		if not switched:
			return
		_controller.call("_apply_storage_deposit_cycle", worker, a, BERRY, 1, CARRIER)
		_check("late restriction preserves cargo and existing berries exactly",
			int(colony.call("cargo_of", CARRIER).get("count", 0)) == 1
			and int(colony.call("storage_total", a, BERRY)) == 2)
		_check("legacy berries are still eligible for ordinary extraction",
			colony.call("can_remove_storage", a, BERRY, 1).get("ok", false))
		_check("single accepted class never falls back to mixed while both are meals-only",
			not _controller.call("_haul_candidates", [CARRIER]).any(func(v): return v.get("item", "") == BERRY))
		switched = await choose_mode(b, "pantry_mixed")
		_check("can restore the other pantry to mixed", switched)
		_controller.call("set_simulation_paused", false)
		var rerouted := await _wait_until(func() -> bool: return int(colony.call("storage_total", b, BERRY)) == 1, 1100)
		_check("same held berry reaches other pantry after switching back", rerouted and colony.call("cargo_of", CARRIER).is_empty())
		_controller.call("set_simulation_paused", true)
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 4)
		# Restrict the partner's roles and use the real cooking order/cycle.
		var producer: Dictionary = _controller.call("command_set_production", stove, true, 1)
		_controller.call("command_set_production", stove, false)
		_controller.call("set_simulation_paused", false)
		await _wait_frames(50)
		_check("paused stove produces nothing and keeps ingredients", producer.get("ok", false)
			and int(colony.call("storage_total_all", MEAL)) == 0 and int(colony.call("storage_total_all", BERRY)) == 3)
		_controller.call("command_set_production", stove, true, 1)
		var served := await _wait_until(func() -> bool: return int(colony.call("storage_total", a, MEAL)) == 1, 1800)
		_check("resumed real cooking makes a meal and old berries remain usable", served and int(colony.call("storage_total_all", BERRY)) == 2)
		_controller.call("set_simulation_paused", true)
		_check("F5 save endpoint protects per-pantry settings", _controller.call("player_save").get("ok", false))
		var data: Dictionary = colony.call("serialize")
		var filtered: Dictionary = {}
		var mixed: Dictionary = {}
		for row: Dictionary in data.buildings:
			if row.get("id") == a: filtered = row
			if row.get("id") == b: mixed = row
		_check("only the enabled optional key is serialized", filtered.get("pantry_meals_only", false) and not mixed.has("pantry_meals_only"))
		filtered["pantry_meals_only"] = "true"
		var probe := ColonyStateScript.new()
		_check("bad field type cannot silently enable or disable intake", not probe.deserialize(data))

	func verify() -> void:
		var loaded: Dictionary = _controller.call("load_slot", TEST_SLOT)
		_check("separate process can read same slot", loaded.get("ok", false))
		if not loaded.get("ok", false):
			return
		var colony: Object = _controller.call("colony_object")
		var ids: Array = colony.call("storage_ids")
		_check("both pantries restored as complete", ids.size() == 2 and colony.call("is_complete", ids[0]) and colony.call("is_complete", ids[1]))
		if ids.size() != 2:
			return
		_check("modes independently persist", colony.call("pantry_meals_only", ids[0]) and not colony.call("pantry_meals_only", ids[1]))
		_check("real meal and remaining berries persist", colony.call("storage_total", ids[0], MEAL) == 1 and colony.call("storage_total_all", BERRY) == 2)
		_check("disabling the filter can immediately restore mixed intake", await choose_mode(ids[0], "pantry_mixed")
			and not colony.call("pantry_meals_only", ids[0]))
