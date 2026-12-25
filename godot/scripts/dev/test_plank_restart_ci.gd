extends SceneTree

## Headless generated wood-stock scenario, not a player-opening or GUI test.
const Fixture := preload("res://scenes/dev/production_test.tscn")
const Launch := preload("res://scripts/rules/world_launch.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const CI_SLOT := "colony_1"
const SAVE := "user://saves/" + CI_SLOT + "/world.json"
const WITNESS := "user://ci-plank-witness.json"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var restore := args == PackedStringArray(["verify"])
	if (not restore and args != PackedStringArray(["prepare"])) or not _isolated_profile():
		printerr("UF_PLANK_CI_REJECTED profile_or_phase")
		quit(2)
		return
	if restore:
		if not FileAccess.file_exists(SAVE) or not FileAccess.file_exists(WITNESS):
			printerr("UF_PLANK_CI_REJECTED missing_checkpoint")
			quit(2)
			return
		if not bool(Launch.stage_continue(root, CI_SLOT).get("ok", false)):
			printerr("UF_PLANK_CI_REJECTED invalid_checkpoint")
			quit(2)
			return
	elif DirAccess.dir_exists_absolute("user://saves") or FileAccess.file_exists(WITNESS):
		printerr("UF_PLANK_CI_REJECTED nonfresh_profile")
		quit(2)
		return

	var scene := Fixture.instantiate()
	var old_driver := scene.get_node("ProductionDriver")
	scene.remove_child(old_driver)
	old_driver.free()
	var driver := PlankDriver.new()
	driver.verify = restore
	scene.add_child(driver)
	root.add_child(scene)


func _isolated_profile() -> bool:
	var windows := OS.get_name() == "Windows"
	var appdata := OS.get_environment("APPDATA" if windows else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_PLANK_PROFILE").replace("\\", "/").trim_suffix("/")
	var name := appdata.get_file()
	var suffix := name.trim_prefix("uf-ci-plank-")
	if appdata.is_empty() or appdata != requested or not appdata.is_absolute_path() \
			or appdata != appdata.simplify_path() or not name.begins_with("uf-ci-plank-") \
			or suffix.length() != 32 or not suffix.is_valid_hex_number(false):
		return false
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var expected := appdata.path_join(("Godot" if windows else "godot") + "/app_userdata/Unbroken Frontier")
	if windows:
		# The trusted runner creates this profile directory itself, under runner temp.
		return app.to_lower() == expected.to_lower()
	return app == expected and Guard.safe_tree(app)


class PlankDriver extends "res://scripts/dev/production_driver.gd":
	var verify := false

	func _dispatch() -> void:
		if verify:
			await _verify_plank()
		else:
			await _prepare_plank()
		# Match the existing production suite's Windows WorkerThreadPool drain.
		await _wait_frames(60)
		var total := (_report["checks"] as Dictionary).size()
		print("UF_PLANK_CI phase=%s passed=%d total=%d" % ["verify" if verify else "prepare", _passed_count(), total])
		get_tree().quit(0 if _all_checks_ok() and total == (7 if verify else 9) else 1)

	func _prepare_plank() -> void:
		var started := await _prepare_world(CI_SLOT)
		_check("fresh_controlled_scene", started)
		if not started:
			return
		var workshop := _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
		var storage := _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
		_check("real_workshop_and_crate_ready", workshop != "" and storage != "")
		if workshop == "" or storage == "":
			return
		var colony: Object = _controller.call("colony_object")
		var seed: Dictionary = colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 1)
		_check("one_input_log_and_no_seeded_planks", bool(seed.get("ok", false)) and int(_plank_total()) == 0)
		_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
		var order: Dictionary = _controller.call("command_set_production", workshop, true, 1)
		_check("actual_finite_workshop_order", bool(order.get("ok", false)))
		var produced := await _wait_until(func() -> bool:
			return int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)) == 1, 2700)
		_check("simulated_production_drops_exactly_one_plank", produced)
		if not produced:
			return
		_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
		var deposited := await _wait_until(func() -> bool:
			return int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_PLANK)) == 1, 2700)
		_check("simulated_colonists_haul_finished_plank_into_crate", deposited)
		if not deposited:
			return
		_controller.call("set_simulation_paused", true)
		_check("exactly_one_plank_and_no_input_log_anywhere", int(_plank_total()) == 1 and int(_totals().total) == 0)
		_check("finite_order_closed", not bool(colony.call("production_enabled", workshop))
			and int(colony.call("production_remaining", workshop)) == 0)
		var saved: Dictionary = _controller.call("player_save")
		var out := FileAccess.open(WITNESS, FileAccess.WRITE) if bool(saved.get("ok", false)) else null
		_check("game_save_and_process_witness_written", out != null and FileAccess.file_exists(SAVE))
		if out != null:
			out.store_string(JSON.stringify({"writer_pid": OS.get_process_id(), "workshop": workshop, "storage": storage}))
			out.close()

	func _verify_plank() -> void:
		var w: Variant = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
		_check("fresh_reader_process", w is Dictionary and int(w.get("writer_pid", 0)) > 0 and int(w.writer_pid) != OS.get_process_id())
		_check("normal_continue_preflight_was_adopted", not bool(_controller.call("load_failed"))
			and str(_controller.call("session_slot")) == CI_SLOT
			and bool((_controller.get("session_autoload_result") as Dictionary).get("ok", false)))
		if not (w is Dictionary):
			return
		_controller.call("set_simulation_paused", true)
		await _wait_frames(30)
		var storage := str(w.get("storage", ""))
		var workshop := str(w.get("workshop", ""))
		var colony: Object = _controller.call("colony_object")
		_check("saved_workshop_and_crate_restored", bool(colony.call("is_complete", storage)) and bool(colony.call("is_complete", workshop)))
		_check("produced_plank_in_same_saved_crate", int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_PLANK)) == 1)
		_check("one_plank_and_no_input_log_survive", int(_plank_total()) == 1 and int(_totals().total) == 0)
		_check("saved_order_did_not_resume", not bool(colony.call("production_enabled", workshop))
			and int(colony.call("production_remaining", workshop)) == 0)
		_check("read_phase_does_not_remove_checkpoint", FileAccess.file_exists(SAVE) and FileAccess.file_exists(WITNESS))
