extends SceneTree
const Fixture = preload("res://scenes/dev/food_loop_test.tscn")
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const SLOT := "sowing_pause"
func _initialize() -> void:
	run.call_deferred()
func isolated_profile() -> bool:
	if OS.get_name() == "Windows":
		var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
		var temp := OS.get_environment("RUNNER_TEMP").replace("\\", "/").trim_suffix("/")
		var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
		return home.is_absolute_path() and temp.is_absolute_path() and home == home.simplify_path() \
			and home.get_base_dir().to_lower() == temp.to_lower() and home.get_file().begins_with("uf-sowing-pause-") \
			and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()
	return OS.get_name() == "Linux" and not Guard.exact_home("uf-sowing-pause-").is_empty()


func run() -> void:
	var verify := OS.get_cmdline_user_args() == PackedStringArray(["--verify"])
	if not isolated_profile() or FileAccess.file_exists("user://saves/" + SLOT + "/world.json") != verify:
		quit(2)
		return
	var scene := Fixture.instantiate()
	var old := scene.get_node("FoodLoopDriver")
	scene.remove_child(old)
	old.free()
	var driver := SowingDriver.new()
	driver.verify = verify
	scene.add_child(driver)
	root.add_child(scene)


class SowingDriver extends "res://scripts/dev/food_loop_driver.gd":
	const SLOT := "sowing_pause"
	const BERRY := "food.berry"
	const TAG := "SOWING_PAUSE_RESULT"
	const REPORT := "user://sowing_pause_result.json"
	var verify := false

	func _ready() -> void:
		_controller = get_parent()
		call_deferred("_dispatch_probe")

	func _dispatch_probe() -> void:
		await _wait_frames(12)
		var w := _controller
		w.set_process(false)
		if verify:
			var loaded: Dictionary = w.load_slot(SLOT)
			_check("cold_continue_loads_real_slot", bool(loaded.get("ok", false)), str(loaded))
			var ids: Array = w.colonist_ids()
			_check("cold_pause_and_held_seed_survive",
				w.work_settings.sowing_paused and w.work_settings.farm_marks.size() == 2
				and not ids.is_empty() and int(w.colony.cargo_of(str(ids[0])).get("count", 0)) == 1
				and str(w.colony.cargo_of(str(ids[0])).get("item_type_id", "")) == BERRY, str(ids))
			_finish(REPORT, TAG)
			return
		_check("new_controlled_world", w.start_new_world(SLOT), "")
		if not await _wait_active(Vector2i.ZERO):
			_check("world_chunk_active", false, "")
			_finish(REPORT, TAG)
			return
		var data: Object = w.chunk_data(Vector2i.ZERO)
		var home := Vector2i(10, 10)
		var plot := Vector2i(12, 10)
		var second := Vector2i(12, 11)
		var manual := Vector2i(11, 10)
		var ripe := Vector2i(10, 9)
		for x in range(7, 18):
			for y in range(7, 18):
				var tile := Vector2i(x, y)
				data.set_tile(tile, GeneratorScript.TERRAIN_GRASS)
				w.debug_set_tree(tile, 0, 0)
				w.debug_set_surface_ore(tile, 0, 0)
				_set_cell(data, tile, PlantTypesScript.NONE, 0.0, false)
		w.teleport_colonist(0, ExplorationScript.tile_center_world(home))
		w.teleport_colonist(1, ExplorationScript.tile_center_world(home + Vector2i.LEFT))
		w.fog.refresh_visible()
		w.debug_split_profiles()
		var ids: Array = w.colonist_ids()
		var id := str(ids[0])
		for member in ids:
			for job in WorkSettingsScript.KNOWN_JOBS:
				w.set_work_priority(str(member), str(job), 0)
			w.debug_set_food(str(member), 100.0)
		w.set_work_priority(id, WorkSettingsScript.JOB_FORAGING, 1)
		var pantry: Dictionary = w.place_building("wood_food_bin", Vector2i(10, 12))
		if not bool(pantry.get("ok", false)):
			_check("actual_pantry_created", false, str(pantry))
			_finish(REPORT, TAG)
			return
		var storage := str(pantry.id)
		w.colony.add_storage(storage, BERRY, 1)
		w.mark_farm_rect(plot, second, false)
		var legacy: Dictionary = w.work_settings.serialize()
		var parser = WorkSettingsScript.new()
		_check("old_missing_field_defaults_to_sowing",
			not legacy.berries.has("sowing_paused") and parser.deserialize(legacy)
			and not parser.sowing_paused and parser.farm_marks.size() == 2, "")
		var worker: Node = w.colonist_node(0)
		w._dispatch_pass()
		_check("normal_seed_fetch_exists", str(worker.get("work_kind")) == "sow_fetch", str(w.work_report()[0]))

		var hud: Node = w.get_node("HUD")
		hud.toggle_roster()
		TranslationServer.set_locale("en")
		hud._fill_roster()
		var button := hud.find_child("ToggleAutomaticSowing", true, false) as Button
		if button == null:
			_check("real_roster_button_exists", false, "")
			_finish(REPORT, TAG)
			return
		button.pressed.emit()
		_check("roster_toggle_explains_scope",
			w.work_settings.sowing_paused and button.text == "Colony: resume automatic sowing"
			and button.tooltip_text.contains("Mature crops and manual planting")
			and button.tooltip_text.contains("Individually paused plots stay paused."), button.tooltip_text)
		_check("pausing_fetch_preserves_source", w.colony.storage_total(storage, BERRY) == 1
			and w.colony.cargo_of(id).is_empty() and not str(worker.get("work_kind")).begins_with("sow"), "")
		button.pressed.emit()
		hud.close_roster()
		for _step in 360:
			w._advance_simulation(0.25)
			if int(w.colony.cargo_of(id).get("count", 0)) == 1 and str(worker.get("work_kind")) == "sow":
				break
		_check("seed_held_before_sow", int(w.colony.cargo_of(id).get("count", 0)) == 1
			and w.colony.storage_total(storage, BERRY) == 0 and str(worker.get("work_kind")) == "sow", str(w.work_report()[0]))
		var harvesting_id := str(ids[1])
		var harvesting_actor: Node = w.colonist_node(1)
		_set_live_plant(ripe, PlantTypesScript.BERRY_BUSH, 12.0, true)
		w.mark_farm_rect(ripe, ripe, false)
		w.fog.refresh_visible()
		w.set_work_priority(harvesting_id, WorkSettingsScript.JOB_FORAGING, 1)
		w._dispatch_pass()
		var harvesting_before := str(harvesting_actor.get("work_kind")) == "forage"
		w.set_sowing_paused(true)
		w._dispatch_pass()
		_check("paused_sow_releases_claim_and_preserves_exact_seed",
			w.colony.storage_total(storage, BERRY) == 0 and int(w.colony.cargo_of(id).get("count", 0)) == 1
			and str(worker.get("work_kind")).is_empty() and not str(w.work_claims()).contains("sow:")
			and w.plant_info(plot).species == PlantTypesScript.NONE, str(w.work_claims()))
		_check("an_already_assigned_harvest_is_not_canceled",
			harvesting_before and str(harvesting_actor.get("work_kind")) == "forage", str(w.work_claims()))
		w.mark_farm_rect(ripe, ripe, true)
		w.set_work_priority(harvesting_id, WorkSettingsScript.JOB_FORAGING, 0)
		var paused: Dictionary = w.work_settings.serialize()
		_check("paused_payload_adopts_and_legacy_resets_without_losing_marks",
			parser.deserialize(paused) and parser.sowing_paused and parser.farm_marks.size() == 2
			and parser.deserialize(legacy) and not parser.sowing_paused and parser.farm_marks.size() == 2, "")
		var bad: Dictionary = paused.duplicate(true)
		bad.berries.sowing_paused = "true"
		_check("malformed_pause_refuses_without_adoption",
			parser.deserialize(paused) and not parser.deserialize(bad)
			and parser.sowing_paused and parser.farm_marks.size() == 2, parser.last_error)
		var explicit_off: Dictionary = paused.duplicate(true)
		explicit_off.berries.sowing_paused = false
		_check("explicit_false_is_enabled_and_normalizes", parser.deserialize(explicit_off)
			and not parser.sowing_paused and not parser.serialize().berries.has("sowing_paused"), "")
		_check("real_save_for_cold_read", w.save_slot(SLOT), str(w.last_save_error()))

		w.teleport_colonist(0, ExplorationScript.tile_center_world(home))
		w.fog.refresh_visible()
		w.select_colonist(0)
		var ordered: Dictionary = w.command_selected_sow(manual)
		if bool(ordered.get("ok", false)):
			w._apply_sow_cycle(worker, manual)
		_check("manual_sowing_still_consumes_one_and_plants",
			bool(ordered.get("ok", false)) and w.plant_info(manual).species == PlantTypesScript.BERRY_BUSH
			and w.colony.cargo_of(id).is_empty(), str(ordered))
		_set_live_plant(ripe, PlantTypesScript.BERRY_BUSH, 12.0, true)
		w.mark_farm_rect(ripe, ripe, false)
		w.fog.refresh_visible()
		w._dispatch_pass()
		if str(worker.get("work_kind")) == "forage":
			w._apply_forage_cycle(worker, ripe)
		_check("mature_harvest_under_paused_policy_writes_actual_berries",
			w.ground_item_count(ripe, BERRY) > 0 and w.plant_info(plot).species == PlantTypesScript.NONE, "")
		# Remove the controlled harvest pile before testing actual emergency
		# rescue; this prevents it from being ordinary ground-food pickup.
		_clear_pile(ripe)
		var rescue := Vector2i(8, 9)
		_set_live_plant(rescue, PlantTypesScript.BERRY_BUSH, 16.0, true)
		w.fog.refresh_visible()
		var id1 := str(ids[1])
		var rescuer: Node = w.colonist_node(1)
		w.debug_set_food(id1, 10.0)
		w._dispatch_food()
		var rescue_order := str(rescuer.get("work_kind")) == "emergency_forage"
		if rescue_order:
			w.debug_move_colonist_keep_work(1, ExplorationScript.tile_center_world(rescue + Vector2i.RIGHT))
			w._apply_forage_cycle(rescuer, rescue)
			w._apply_eat_cycle(rescuer, rescue)
		_check("emergency_forage_then_real_eating_not_paused",
			rescue_order and float(w.colony.food_value(id1)) > 30.0, str(w.food_state(id1)))
		w.colony.add_storage(storage, BERRY, 1)
		w.set_sowing_paused(false)
		w._dispatch_pass()
		_check("resume_offers_automatic_sowing_again", str(worker.get("work_kind")) == "sow_fetch", str(w.work_report()[0]))
		for _step in 520:
			w._advance_simulation(0.25)
			if w.plant_info(plot).species == PlantTypesScript.BERRY_BUSH or w.plant_info(second).species == PlantTypesScript.BERRY_BUSH:
				break
		_check("resumed_automatic_sow_commits_new_plant",
			(w.plant_info(plot).species == PlantTypesScript.BERRY_BUSH or w.plant_info(second).species == PlantTypesScript.BERRY_BUSH)
				and w.colony.storage_total(storage, BERRY) == 0 and w.colony.cargo_of(id).is_empty(), "")
		_finish(REPORT, TAG)
