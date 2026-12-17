extends SceneTree

## Controlled real controller, menus, item stacks, and save. No real profile.
const Fixture := preload("res://scenes/dev/production_test.tscn")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var windows := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if windows else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var expected := home.path_join(("Godot" if windows else "godot") + "/app_userdata/Unbroken Frontier")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or home != home.simplify_path() or not home.get_file().begins_with("uf-construction-staff-") \
			or (app.to_lower() != expected.to_lower() if windows else app != expected) \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var scene := Fixture.instantiate()
	var old := scene.get_node("ProductionDriver")
	scene.remove_child(old)
	old.free()
	scene.add_child(StaffDriver.new())
	root.add_child(scene)

class StaffDriver extends "res://scripts/dev/production_driver.gd":
	func _dispatch() -> void:
		var started := await _prepare_world("construction_staff_ci")
		_check("fresh_controlled_colony", started)
		if not started:
			get_tree().quit(1)
			return
		_controller.call("set_simulation_paused", true)
		_controller.call("debug_split_profiles")
		var colony: Object = _controller.call("colony_object")
		var other := "Colonist1"
		for job in [WorkSettingsScript.JOB_HAULING, WorkSettingsScript.JOB_CONSTRUCTION]:
			_controller.call("set_work_priority", CARRIER, job, 3)
			_controller.call("set_work_priority", other, job, 0)
		var row := _place_blueprint(BuildingTypesScript.TYPE_WOOD_BED)
		var id := str(row.get("id", ""))
		_check("bed_awaits_material", id != "" and _staff(id, "waiting for materials") == "")
		if id.is_empty():
			get_tree().quit(1)
			return
		colony.call("apply_damage", CARRIER, 100.0)
		_controller.call("_set_colonist_dead", CARRIER)
		_check("dead_colonist_retains_enabled_identity", not colony.call("is_alive", CARRIER)
			and colony.call("is_alive", other)
			and (_controller.get("work_settings") as Object).call("is_enabled", CARRIER, WorkSettingsScript.JOB_HAULING))
		_check("waiting_on_materials_needs_living_hauler", _staff(id, "waiting for materials") == "hauling")
		_controller.call("set_work_priority", other, WorkSettingsScript.JOB_HAULING, 3)
		_check("living_hauler_clears_hint", _staff(id, "waiting for materials") == "")
		colony.call("deliver_material", id, "wood.log", 6)
		_check("supplied_site_needs_living_builder", _staff(id, "ready to build") == "construction")
		_controller.call("set_work_priority", other, WorkSettingsScript.JOB_CONSTRUCTION, 3)
		_check("living_constructor_clears_hint", _staff(id, "ready to build") == "")
		colony.call("apply_damage", other, 100.0)
		_controller.call("_set_colonist_dead", other)
		_check("no_impossible_advice_without_survivors", _staff(id, "ready to build") == "")
		var total := (_report["checks"] as Dictionary).size()
		print("UF_CONSTRUCTION_STAFF passed=%d total=%d" % [_passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() and total == 8 else 1)

	func _staff(id: String, expected_status: String) -> String:
		for row: Dictionary in _controller.call("construction_report"):
			if str(row.get("id", "")) == id and str(row.get("status", "")) == expected_status:
				return str(row.get("unstaffed", ""))
		return "wrong stage"
