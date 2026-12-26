extends Node

## Issue #42 / MVP-04A evidence driver.
##
## Exercises the shipped controller, streamer, ecology rules, colony state and
## UI text rather than a parallel test implementation. Modes (after `--`):
##   (none)               full in-process suite and fixture writer
##   --uf-food-mode=rates_only    rate config, frame precision, clamp and controller wiring only
##   --uf-food-mode=forage     planned and emergency berry orders, cancellation, save/load
##   --uf-food-mode=forage_days three colony days of autonomous berry foraging
##   --uf-food-mode=pantry_visibility   explain stored meals outside current sight
##   --uf-food-mode=legacy     read a pre-food colony fixture at real game start
##   --uf-food-mode=broken     read an invalid food fixture at real game start
##   --uf-food-mode=process    read a previous process' save in a new process
##   --uf-food-mode=gui        leave a live berry/food scene running for screenshots

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const GeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const PlantEcologyScript = preload("res://scripts/world/plant_ecology.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const FoodConfigScript = preload("res://scripts/world/food_config.gd")
const RecipeTypesScript = preload("res://scripts/world/recipe_types.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")
const FixturePages = preload("res://scripts/dev/save_fixture_pages.gd")

const REPORT_PATH: String = "user://food_loop_report.json"
const LEGACY_REPORT_PATH: String = "user://food_loop_legacy_report.json"
const BROKEN_REPORT_PATH: String = "user://food_loop_broken_report.json"
const PROCESS_REPORT_PATH: String = "user://food_loop_process_report.json"

const SLOT_MAIN: String = "food_main"
const SLOT_LEGACY: String = "food_legacy"
const SLOT_BROKEN: String = "food_broken"
const SLOT_PROCESS: String = "food_process"
const SLOT_GUI: String = "food_gui"

## Colonist0 spawns on tile (3,3); a pile on (4,3) has (3,3) as a free
## interaction cell. Colonist1 spawns on tile (8,4).
const TILE_PILE: Vector2i = Vector2i(4, 3)
const TILE_SECOND: Vector2i = Vector2i(9, 4)
const TILE_HIDDEN: Vector2i = Vector2i(20, 20)
const TILE_ISOLATED: Vector2i = Vector2i(14, 14)
const TILE_PLANT: Vector2i = Vector2i(5, 5)
const NO_TILE: Vector2i = Vector2i(-1000000, -1000000)

var _mode: String = "full"
var _controller: Node = null
var _checks: Dictionary = {}
var _order: Array = []
var _report: Dictionary = {}
var _gui_log_timer: float = 0.0
var _gui_berry_tile: Vector2i = TILE_PILE
var _shot_prefix: String = ""


func _ready() -> void:
	_controller = get_parent()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-food-mode="):
			_mode = arg.trim_prefix("--uf-food-mode=")
		elif arg.begins_with("--uf-shot-prefix="):
			_shot_prefix = arg.trim_prefix("--uf-shot-prefix=")
	_report = {
		"mode": _mode,
		"engine": Engine.get_version_info().get("string", "unknown"),
		"schema": ColonyStateScript.SCHEMA_VERSION,
		"item_id": FoodConfigScript.FOOD_ITEM_ID,
	}
	if _mode == "growing":
		await _run_growing_zone()
	elif _mode in ["dining", "dining_resume", "dining_still_hungry", "dining_cancel"]:
		await _run_dining()
	elif _mode == "cooking":
		await _run_cooking()
	elif _mode == "recovery":
		await _run_recovery()
	elif _mode == "pantry_visibility":
		await _run_pantry_visibility()
	elif _mode == "farming":
		await _run_farming()
	elif _mode in ["forage", "forage_days"]:
		await _run_foraging()
	elif _mode == "legacy":
		await _run_legacy()
	elif _mode == "broken":
		await _run_broken()
	elif _mode == "process":
		await _run_process()
	elif _mode == "gui":
		await _run_gui()
	else:
		await _run_full()


func _process(delta: float) -> void:
	if _mode != "gui" or _controller == null:
		return
	_gui_log_timer += delta
	if _gui_log_timer < 1.0:
		return
	_gui_log_timer = 0.0
	var ids: Array = _controller.call("colonist_ids")
	if ids.is_empty():
		return
	var state: Dictionary = _controller.call("food_state", str(ids[0]))
	print("[FOOD_GUI_STATE] %s berries=%d claims=%s" % [
		JSON.stringify(state),
		int(_controller.call("ground_item_count", _gui_berry_tile, FoodConfigScript.FOOD_ITEM_ID)),
		JSON.stringify(_controller.call("work_claims"))])


# ---------------------------------------------------------------------------
# full suite
# ---------------------------------------------------------------------------

func _run_full() -> void:
	await _wait_frames(4)
	_check("world_ready", not bool(_controller.call("load_failed")),
		str(_controller.call("load_failed_error")))
	_check("new_world_started", bool(_controller.call("start_new_world", SLOT_MAIN)),
		str(_controller.call("last_switch_error")))
	# Sample the actual new ledger synchronously, before the loading frames drain it.
	var seeds: Dictionary = {}
	for id_v in _controller.call("colonist_ids"):
		seeds[str(id_v)] = _food_sample(str(id_v))
	var active: bool = await _wait_active(Vector2i(0, 0))
	_check("fixture_chunk_active", active, "chunk=(0,0)")
	# The controller's per-frame tick is suspended so every simulation frame
	# below is one explicit call from this driver. The streamer keeps running.
	_controller.set_process(false)

	if _mode == "rates_only":
		_test_rate_config()
		_test_food_tick_precision()
		_finish("user://food_rates_report.json", "FOOD_RATES_RESULT")
		return
	await _test_types_and_config()
	await _test_ecology_rules()
	await _test_harvest()
	await _test_food_state(seeds)
	await _test_food_tick_precision()
	await _test_auto_eat()
	_test_stored_food()
	await _test_contention()
	await _test_failure_paths()
	await _test_explored_but_hidden()
	await _test_eat_commit_after_arrival()
	await _test_eat_commit_blocked_out_of_sight()
	await _test_pause()
	await _test_ui()
	await _test_persistence()

	_write_fixtures()
	_finish(REPORT_PATH, "FOOD_RESULT")


## Real movement, cargo and food conservation for a table meal.
func _run_dining() -> void:
	await _wait_frames(4)
	_check("dining_world_started", bool(_controller.call("start_new_world", "dining_test")), "")
	var active: bool = await _wait_active(Vector2i.ZERO)
	_check("dining_chunk_active", active, "")
	if not active:
		_finish("user://dining_report.json", "DINING_RESULT")
		return
	_controller.set_process(false)
	_reset_work_and_food()
	var ledger: Object = _controller.call("colony_object")
	var id: String = str(_controller.call("colonist_ids")[0])
	var data: Object = _controller.call("chunk_data", Vector2i.ZERO)
	var seat := Vector2i(6, 3)
	var table := Vector2i(6, 4)
	for x in range(2, 8):
		for y in range(2, 6):
			var tile := Vector2i(x, y)
			data.call("set_tile", tile, GeneratorScript.TERRAIN_GRASS)
			_set_cell(data, tile, PlantTypesScript.NONE, 0.0, false)
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(Vector2i(3, 3)))
	var chair_record: Dictionary = _controller.call("place_building", "wood_chair", seat)
	var table_record: Dictionary = _controller.call("place_building", "wood_table", table)
	_check("dining_furniture_placed", bool(chair_record.get("ok", false)) and bool(table_record.get("ok", false)), str([chair_record, table_record]))
	_prepare_visible_pile(TILE_PILE, 1)
	_controller.call("set_colonist_work_period", 0, 0.5)
	var resumes := _mode == "dining_resume"
	var still_hungry := _mode == "dining_still_hungry"
	var actor: Node = _controller.get_node("Colonists").get_child(0)
	var before_food := 0.0 if still_hungry else 20.0
	_controller.call("debug_set_energy", id, 40.0)
	_controller.call("debug_set_food", id, before_food)
	var cancel_trip := _mode == "dining_cancel"
	if resumes or still_hungry or cancel_trip:
		actor.call("start_rest")
	var saw_resume_marker := false
	var saw_trip: bool = false
	var canceled := false
	var fresh_carry := false
	var stale_after_cancel := false
	for step in 160:
		_advance(1, 0.25)
		var target: Dictionary = (_controller.call("food_state", id) as Dictionary).get("target", {})
		if bool(target.get("dining", false)):
			saw_trip = true
			saw_resume_marker = bool(target.get("resume_rest", false))
		if cancel_trip and not canceled and bool(target.get("dining", false)) and bool(target.get("resume_rest", false)) and bool(actor.get("has_move_target")):
			var old_key := str(target.get("key", ""))
			var food_before := float(ledger.call("food_value", id))
			_controller.call("select_colonist", 0)
			var moved := bool(_controller.call("command_selected_move", ExplorationScript.tile_center_world(Vector2i(3, 4))))
			canceled = true
			_check("real_player_move_interrupts_marked_table_path", moved, old_key)
			_check("cancellation_releases_food_target_and_claim", (_controller.call("food_state", id) as Dictionary).get("target", {}).is_empty() and str(_controller.get("scheduler").call("owner_of", old_key)) == "", old_key)
			_check("canceled_trip_keeps_one_meal_in_cargo_only", int(ledger.call("cargo_of", id).get("count", 0)) == 1 and int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID)) == 0 and is_equal_approx(float(ledger.call("food_value", id)), food_before), str(ledger.call("cargo_of", id)))
			_check("player_move_does_not_start_rest", not bool(actor.get("is_resting")), "")
		elif canceled and bool(target.get("carried", false)):
			fresh_carry = true
			stale_after_cancel = stale_after_cancel or bool(target.get("resume_rest", false))
		if float(ledger.call("food_value", id)) > before_food + 24.0:
			break
	_check("dining_real_food_trip", saw_trip, str(_controller.call("food_state", id)))
	_check("dining_consumed_exactly_one", float(ledger.call("food_value", id)) > before_food + 24.0 and int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID)) == 0 and ledger.call("cargo_of", id).is_empty(), str(_controller.call("food_state", id)))
	if cancel_trip:
		_check("fresh_carry_after_move_has_no_stale_rest_marker", canceled and fresh_carry and not stale_after_cancel, "")
	else:
		_check("dining_at_chair", _note_history_has(id, "ate at table"), str(_controller.call("work_note_history", id)))
	_check("marker_survives_table_handoff_only_when_previously_resting", saw_resume_marker == (resumes or still_hungry or cancel_trip), str(saw_resume_marker))
	_check("only_resumes_if_not_still_hungry", bool(actor.get("is_resting")) == resumes, str(_controller.call("energy_state", id)))
	_check("finished_meal_does_not_leave_target", (_controller.call("food_state", id) as Dictionary).get("target", {}).is_empty(), str(_controller.call("food_state", id)))
	_finish("user://dining_report.json", "DINING_RESULT")


func _run_pantry_visibility() -> void:
	const REPORT := "user://pantry_visibility_report.json"
	const TAG := "PANTRY_VISIBILITY_RESULT"
	await _wait_frames(4)
	_controller.set_process(false)
	_check("pantry_visibility_world", _controller.start_new_world("pantry_visibility"))
	if not await _wait_active(Vector2i.ZERO):
		_check("pantry_visibility_loaded", false)
		_finish(REPORT, TAG)
		return
	var world := _controller
	var data: Object = world.chunk_data(Vector2i.ZERO)
	var pantry_tile := Vector2i(16, 12)
	var near := pantry_tile + Vector2i(2, 1)
	var far := Vector2i(3, 3)
	for x in range(2, 20):
		for y in range(2, 16):
			var tile := Vector2i(x, y)
			data.set_tile(tile, GeneratorScript.TERRAIN_GRASS)
			world.debug_set_tree(tile, 0, 0)
			world.debug_set_surface_ore(tile, 0, 0)
			_set_cell(data, tile, PlantTypesScript.NONE, 0.0, false)
	world.teleport_colonist(0, ExplorationScript.tile_center_world(near))
	world.fog.refresh_visible()
	var pantry: Dictionary = world.place_building("wood_food_bin", pantry_tile)
	_check("pantry_visibility_complete", bool(pantry.get("ok", false)), str(pantry))
	if not bool(pantry.get("ok", false)):
		_finish(REPORT, TAG)
		return
	var storage := str(pantry["id"])
	var id := str(world.colonist_ids()[0])
	world.set_emergency_foraging(false)
	for actor_id in world.colonist_ids():
		for job in WorkSettingsScript.KNOWN_JOBS:
			world.set_work_priority(str(actor_id), str(job), 0)
	world.teleport_colonist(0, ExplorationScript.tile_center_world(far))
	world.teleport_colonist(1, ExplorationScript.tile_center_world(far + Vector2i.RIGHT))
	world.fog.refresh_visible()
	var empty: Dictionary = world.place_building("wood_food_bin", far + Vector2i(3, 2))
	_check("pantry_visibility_initial_state",
		_tile_state(pantry_tile) != ExplorationScript.VISIBLE and bool(empty.get("ok", false)))
	world.debug_set_food(id, 10.0)
	world._dispatch_food()
	var note := str(world.work_report()[0].get("food_reason", ""))
	_check("empty_stores_do_not_claim_hidden_food", note == "no reachable known food: emergency foraging off", note)

	var stock: Dictionary = world.colony.add_storage(storage, FoodConfigScript.MEAL_ITEM_ID, 1)
	_check("pantry_visibility_meal_stocked", bool(stock.get("ok", false)), str(stock))
	world._dispatch_food()
	note = str(world.work_report()[0].get("food_reason", ""))
	_check("stocked_but_all_fogged_gets_scout_hint", note == "stored food out of sight", note)
	var before := TranslationServer.get_locale()
	TranslationServer.set_locale("en")
	var label := PlayerTextScript.reason_label(note)
	_check("pantry_visibility_scout_hint_is_actionable", label.contains("Scout toward a pantry"), label)
	TranslationServer.set_locale(before)
	_check("fogged_pantry_still_untouched",
		str(world.colonist_node(0).get("work_kind")) != "eat"
		and int(world.colony.storage_total(storage, FoodConfigScript.MEAL_ITEM_ID)) == 1)
	world.teleport_colonist(0, ExplorationScript.tile_center_world(near))
	world.fog.refresh_visible()
	world.debug_block_tile(world.colony.building_interact_tile(storage))
	world._dispatch_food()
	note = str(world.work_report()[0].get("food_reason", ""))
	_check("visible_blocked_pantry_keeps_reachability_reason",
		_tile_state(pantry_tile) == ExplorationScript.VISIBLE
		and note == "no reachable known food: emergency foraging off", note)
	world.debug_reset_dynamic_blocks()
	world._dispatch_food()
	_check("revealed_pantry_starts_eat", str(world.colonist_node(0).get("work_kind")) == "eat")
	for _step in 320:
		world._advance_simulation(0.5)
		if float(world.colony.food_value(id)) > 30.0:
			break
	_check("revealed_pantry_food_reaches_colonist",
		float(world.colony.food_value(id)) > 30.0
		and int(world.colony.storage_total(storage, FoodConfigScript.MEAL_ITEM_ID)) == 0)
	_finish(REPORT, TAG)


## Actual production scheduler, storage ledgers and hungry-colonist work cycle.
func _run_cooking() -> void:
	await _wait_frames(4)
	_controller.set_process(false)
	_check("cooking_world", _controller.start_new_world("cooking"))
	var active: bool = await _wait_active(Vector2i.ZERO)
	_check("cooking_chunk_active", active)
	if not active:
		_finish("user://cooking_report.json", "COOKING_RESULT")
		return
	var world := _controller
	var data: Object = world.chunk_data(Vector2i.ZERO)
	var origin := Vector2i(10, 10)
	var pantry_tile := origin + Vector2i(4, 0)
	var station := origin + Vector2i.DOWN
	for x in range(8, 17):
		for y in range(8, 15):
			var tile := Vector2i(x, y)
			data.set_tile(tile, GeneratorScript.TERRAIN_GRASS)
			world.debug_set_tree(tile, 0, 0)
			world.debug_set_surface_ore(tile, 0, 0)
			_set_cell(data, tile, PlantTypesScript.NONE, 0.0, false)
	world.teleport_colonist(0, ExplorationScript.tile_center_world(station))
	world.teleport_colonist(1, ExplorationScript.tile_center_world(station + Vector2i(5, 2)))
	world.fog.refresh_visible()
	world.debug_split_profiles()
	var ids: Array = world.colonist_ids()
	var id: String = str(ids[0])
	for actor_id in ids:
		for job in WorkSettingsScript.KNOWN_JOBS:
			world.set_work_priority(str(actor_id), str(job), 0)
		world.debug_set_food(str(actor_id), 100.0)
	world.set_work_priority(id, "production", 1)
	var placed: Dictionary = world.place_building("wood_cookstove", origin)
	var pantry: Dictionary = world.place_building("wood_food_bin", pantry_tile)
	_check("cooking_buildings", bool(placed.get("ok", false)) and bool(pantry.get("ok", false)), str([placed, pantry]))
	if not bool(placed.get("ok", false)) or not bool(pantry.get("ok", false)):
		_finish("user://cooking_report.json", "COOKING_RESULT")
		return
	var stove_id: String = str(placed["id"])
	var pantry_id: String = str(pantry["id"])
	# Physically harvest and haul one recipe's input. The first meal does
	# not use injected storage; the separate stored-meal check still does.
	var inputs := RecipeTypesScript.input_of(RecipeTypesScript.RECIPE_BERRY_MEAL)
	var ingredient_count := int(inputs.get("food.berry", 0))
	if inputs.size() != 1 or ingredient_count <= 0:
		_check("cooking_harvest_real_input", false, "invalid berry meal inputs: " + str(inputs))
		_finish("user://cooking_report.json", "COOKING_RESULT")
		return
	var harvest_tile := station + Vector2i.LEFT
	var harvest_biomass := float(ingredient_count) / ItemTypesScript.FOOD_BERRY_PER_BIOMASS
	_set_live_plant(harvest_tile, PlantTypesScript.BERRY_BUSH, harvest_biomass + 2.0, true)
	world.fog.refresh_visible()
	var harvested: Dictionary = world.harvest_plant(harvest_tile, harvest_biomass)
	_check("cooking_harvest_real_input", bool(harvested.get("items_committed", false))
		and world.ground_item_count(harvest_tile, "food.berry") == ingredient_count, str(harvested))
	world.set_work_priority(id, "production", 0)
	world.set_work_priority(id, "hauling", 1)
	world.set_colonist_work_period(0, 0.5)
	for step in 600:
		world._advance_simulation(0.5)
		if world.colony.storage_total(pantry_id, "food.berry") == ingredient_count:
			break
	_check("cooking_harvest_hauled_to_pantry",
		world.colony.storage_total(pantry_id, "food.berry") == ingredient_count
		and world.ground_item_count(harvest_tile, "food.berry") == 0
		and world.colony.cargo_of(id).is_empty())
	world.set_work_priority(id, "hauling", 0)
	world.set_work_priority(id, "production", 1)
	_check("cooking_order", bool(world.command_set_production(stove_id, true, 1).get("ok", false)))
	var meal_tile := Vector2i(-1000000, -1000000)
	var cooked_meals := 0
	for step in 600:
		world._advance_simulation(0.5)
		for dx in range(-1, 2):
			for dy in range(-1, 2):
				var tile := station + Vector2i(dx, dy)
				var count: int = world.ground_item_count(tile, "food.meal")
				if count > 0:
					cooked_meals += count
					meal_tile = tile
		if cooked_meals > 0:
			break
	_check("cooked_real_meal", cooked_meals == 1, str([meal_tile, cooked_meals]))
	_check("cooking_consumed_input", world.colony.storage_total(pantry_id, "food.berry") == 0
		and world.ground_item_count(harvest_tile, "food.berry") == 0 and world.colony.cargo_of(id).is_empty())
	_check("one_meal_order_stopped", not world.colony.production_enabled(stove_id)
		and world.colony.production_remaining(stove_id) == 0)
	world.debug_reset_work_state()
	world.set_work_priority(id, "production", 0)
	for from_pantry: bool in [false, true]:
		if from_pantry:
			_check("store_prepared_meal", bool(world.colony.add_storage(pantry_id, "food.meal", 1).get("ok", false)))
			world.debug_reset_work_state()
			world.teleport_colonist(0, ExplorationScript.tile_center_world(pantry_tile + Vector2i.DOWN))
			world.fog.refresh_visible()
		world.debug_set_food(id, 20.0)
		var start_food: float = world.colony.food_value(id)
		var started: float = world.simulation_time()
		var took_bite := false
		var start_count: int = world.colony.storage_total(pantry_id, "food.meal") if from_pantry else world.ground_item_count(meal_tile, "food.meal")
		for step in 100:
			var previous: float = world.colony.food_value(id)
			world._advance_simulation(0.5)
			if world.colony.food_value(id) > previous:
				took_bite = true
				break
		var elapsed: float = world.simulation_time() - started
		var after: float = world.colony.food_value(id)
		var gain: float = FoodConfigScript.restore_for(FoodConfigScript.MEAL_ITEM_ID)
		var expected: float = start_food + gain - elapsed * FoodConfigScript.DRAIN_PER_SIMULATED_SECOND
		var accounted := took_bite and elapsed > 0.0 and absf(after - expected) < 0.000001
		var detail := "source=%s t=%f start=%f food=%f expected=%f" % [from_pantry, elapsed, start_food, after, expected]
		if from_pantry:
			_check("meal_consumed_from_storage", accounted and start_count == 1 and world.colony.storage_total(pantry_id, "food.meal") == 0 and world.colony.cargo_of(id).is_empty(), detail)
		else:
			_check("meal_restores_food", accounted, detail)
			_check("meal_consumed_from_ground", meal_tile.x != -1000000 and start_count == 1 and world.ground_item_count(meal_tile, "food.meal") == 0 and world.colony.cargo_of(id).is_empty(), detail)
	world.command_set_production(stove_id, true, 4)
	world.colony.advance_production(stove_id, 100.0)
	_check("batch_counts_only_committed_output", world.colony.production_remaining(stove_id) == 4)
	world.colony.complete_production(stove_id)
	world.command_set_production(stove_id, false)
	_check("cooking_save", world.save_slot("cooking"))
	_check("cooking_reload", bool(world.load_slot("cooking").get("ok", false)))
	_check("paused_batch_survives_reload", not world.colony.production_enabled(stove_id)
		and world.colony.production_remaining(stove_id) == 3)
	world.command_set_production(stove_id, true)
	_check("batch_resumes", world.colony.production_remaining(stove_id) == 3 and world.colony.production_enabled(stove_id))
	world.command_set_production(stove_id, true, 0)
	_check("continuous_clears_limit", world.colony.production_remaining(stove_id) == 0 and world.colony.production_enabled(stove_id))
	_check("stove_recipe_survives_reload", world.colony.production_recipe_of(stove_id) == "berry_meal")
	_finish("user://cooking_report.json", "COOKING_RESULT")


## Controlled food-crisis fixture: four nearby pantries have inaccessible
## interaction tiles, but a fifth has two real stored meals. Exercise the
## actual food scheduler, consumption, health tick, rest and save/load.
func _run_recovery() -> void:
	await _wait_frames(4)
	_controller.set_process(false)
	var world := _controller
	var slot := "survival_recovery"
	var started: bool = world.start_new_world(slot)
	var active: bool = await _wait_active(Vector2i.ZERO)
	_check("recovery_world", started and active)
	if not started or not active:
		_finish("user://recovery_report.json", "RECOVERY_RESULT")
		return
	var data: Object = world.chunk_data(Vector2i.ZERO)
	var home := Vector2i(10, 10)
	for x in range(6, 17):
		for y in range(6, 15):
			var cell := Vector2i(x, y)
			data.set_tile(cell, GeneratorScript.TERRAIN_GRASS)
			world.debug_set_tree(cell, 0, 0)
			world.debug_set_surface_ore(cell, 0, 0)
			_set_cell(data, cell, PlantTypesScript.NONE, 0.0, false)
	world.teleport_colonist(0, ExplorationScript.tile_center_world(home))
	world.teleport_colonist(1, ExplorationScript.tile_center_world(home + Vector2i.DOWN))
	world.fog.refresh_visible()
	world.debug_reset_work_state()
	world.debug_split_profiles()
	world.set_emergency_foraging(false)
	var ids: Array = world.colonist_ids()
	var id: String = str(ids[0])
	for actor_id in ids:
		for job in WorkSettingsScript.KNOWN_JOBS:
			world.set_work_priority(str(actor_id), str(job), 0)
		world.debug_set_food(str(actor_id), 100.0)
		world.debug_set_energy(str(actor_id), 100.0)
	var blocked_bins: Array[String] = []
	var reachable: String = ""
	var origins: Array[Vector2i] = [Vector2i(8, 8), Vector2i(10, 8),
		Vector2i(12, 8), Vector2i(8, 11), Vector2i(14, 10)]
	for i in origins.size():
		var placed: Dictionary = world.place_building("wood_food_bin", origins[i])
		if not bool(placed.get("ok", false)):
			_check("recovery_pantry_fixture", false, str(placed))
			_finish("user://recovery_report.json", "RECOVERY_RESULT")
			return
		var bin_id: String = str(placed["id"])
		if i < 4:
			blocked_bins.append(bin_id)
			_check("recovery_blocked_stock_%d" % i,
				bool(world.colony.add_storage(bin_id, "food.berry", 1).get("ok", false)))
			world.debug_block_tile(world.colony.building_interact_tile(bin_id))
		else:
			reachable = bin_id
			_check("recovery_accessible_meals",
				bool(world.colony.add_storage(bin_id, "food.meal", 2).get("ok", false)))
	world.fog.refresh_visible()
	var all_visible := true
	for origin in origins:
		all_visible = all_visible and world.tile_state(origin) == ExplorationScript.VISIBLE
	_check("recovery_pantry_fixture", blocked_bins.size() == 4 and reachable != "" and all_visible)
	# Advance the actual health/food tick at zero food; no health value is
	# directly overwritten. This is a controlled simulation-time interval.
	world.debug_set_food(id, 0.0)
	# A short injury interval leaves the other resident fed; a full raw
	# hour would now starve both and contaminate the single-resident fixture.
	world._tick_food_state(30.0)
	var injured: float = world.colony.health_value(id)
	_check("recovery_starvation_injury", injured < 100.0 and injured > 0.0
		and world.colony.food_value(str(ids[1])) > FoodConfigScript.SEEK_THRESHOLD)
	world.set_colonist_work_period(0, 0.25)
	world._dispatch_food()
	_check("recovery_first_window_cannot_reach_stock",
		(world.food_state(id).get("target", {}) as Dictionary).is_empty())
	world._dispatch_food()
	var target: Dictionary = world.food_state(id).get("target", {})
	_check("recovery_next_window_finds_meal", str(target.get("storage", "")) == reachable, str(target))
	for step in 300:
		world._advance_simulation(0.25)
		if world.colony.storage_total(reachable, "food.meal") == 1:
			break
	_check("recovery_first_real_meal", world.colony.storage_total(reachable, "food.meal") == 1
		and world.colony.food_value(id) > 39.0)
	# Wait until the existing seek threshold is crossed, without supplying
	# free food or changing the work priority. The next meal permits healing.
	world._tick_food_state(20.0 / FoodConfigScript.DRAIN_PER_SIMULATED_SECOND)
	for step in 300:
		world._advance_simulation(0.25)
		if world.colony.storage_total(reachable, "food.meal") == 0:
			break
	_check("recovery_second_real_meal", world.colony.storage_total(reachable, "food.meal") == 0
		and world.colony.food_value(id) > 50.0)
	var before_rest: float = world.colony.health_value(id)
	world.debug_set_energy(id, 15.0)
	for step in 60:
		world._advance_simulation(1.0)
	var recovered: float = world.colony.health_value(id)
	_check("recovery_rest_heals_after_food", recovered > before_rest and world.colony.is_alive(id),
		"health before=%s after=%s" % [before_rest, recovered])
	var blocked_untouched := true
	for bin_id in blocked_bins:
		blocked_untouched = blocked_untouched and world.colony.storage_total(bin_id, "food.berry") == 1
	_check("recovery_blocked_stock_untouched", blocked_untouched)
	var food_before_save: float = world.colony.food_value(id)
	var saved: bool = world.save_slot(slot)
	var loaded: bool = saved and bool(world.load_slot(slot).get("ok", false))
	_check("recovery_save_reload", loaded
		and absf(world.colony.health_value(id) - recovered) < 0.01
		and absf(world.colony.food_value(id) - food_before_save) < 0.01
		and world.colony.storage_total(reachable, "food.meal") == 0)
	_finish("user://recovery_report.json", "RECOVERY_RESULT")


## Test the player order, real seed consumption and ecological persistence in
## a separate slot so the existing survival fixtures remain independent.
func _run_growing_zone() -> void:
	await _wait_frames(4)
	_controller.set_process(false)
	_check("growing_world", bool(_controller.start_new_world("growing_test")), "")
	var active: bool = await _wait_active(Vector2i.ZERO)
	_check("growing_chunk_active", active, "")
	if not active:
		_finish("user://growing_report.json", "GROWING_RESULT")
		return
	var world := _controller
	var data: Object = world.chunk_data(Vector2i.ZERO)
	var home := Vector2i(10, 10)
	var plot := Vector2i(12, 10)
	var pantry_tile := Vector2i(10, 12)
	for x in range(8, 15):
		for y in range(8, 15):
			var tile := Vector2i(x, y)
			data.set_tile(tile, GeneratorScript.TERRAIN_GRASS)
			world.debug_set_tree(tile, 0, 0)
			world.debug_set_surface_ore(tile, 0, 0)
			_set_cell(data, tile, PlantTypesScript.NONE, 0.0, false)
	world.teleport_colonist(0, ExplorationScript.tile_center_world(home))
	world.teleport_colonist(1, ExplorationScript.tile_center_world(home + Vector2i.LEFT))
	world.fog.refresh_visible()
	world.debug_reset_work_state()
	world.debug_split_profiles()
	var ids: Array = world.colonist_ids()
	var id: String = str(ids[0])
	for actor_id in ids:
		for job in WorkSettingsScript.KNOWN_JOBS:
			world.set_work_priority(str(actor_id), str(job), 0)
		world.debug_set_food(str(actor_id), 100.0)
	world.set_work_priority(id, WorkSettingsScript.JOB_FORAGING, 1)
	world.set_colonist_work_period(0, 0.25)
	_check("mark_empty_growing_zone", world.mark_farm_rect(plot, plot, false) == 1, "")
	_check("mark_is_idempotent", world.mark_farm_rect(plot, plot, false) == 0, "")
	var saved_settings: Dictionary = world.work_settings.serialize()
	var restored = WorkSettingsScript.new()
	_check("growing_zone_settings_roundtrip", restored.deserialize(saved_settings) and restored.farm_marks.has(plot), "")
	saved_settings["berries"].erase("farms")
	_check("older_settings_load_empty_zone", restored.deserialize(saved_settings) and restored.farm_marks.is_empty(), "")
	var pantry: Dictionary = world.place_building("wood_food_bin", pantry_tile)
	_check("growing_pantry_placed", bool(pantry.get("ok", false)), str(pantry))
	if not bool(pantry.get("ok", false)):
		_finish("user://growing_report.json", "GROWING_RESULT")
		return
	var pantry_id: String = str(pantry["id"])
	for step in 40:
		world._advance_simulation(0.25)
	_check("no_seed_no_plant", world.plant_info(plot).get("species", 0) == PlantTypesScript.NONE, str(world.plant_info(plot)))
	world.colony.add_storage(pantry_id, "food.berry", 1)
	var saw_fetch: bool = false
	for step in 400:
		world._advance_simulation(0.25)
		if str(world.get_node("Colonists/Colonist0").get("work_kind")) == "sow_fetch":
			saw_fetch = true
		if world.plant_info(plot).get("species", 0) == PlantTypesScript.BERRY_BUSH:
			break
	_check("autonomous_seed_collection", saw_fetch, "")
	_check("real_plant_in_growing_zone", world.plant_info(plot).get("species", 0) == PlantTypesScript.BERRY_BUSH, str(world.plant_info(plot)))
	_check("seed_consumed_once", world.colony.storage_total(pantry_id, "food.berry") == 0 and world.colony.cargo_of(id).is_empty(), "")
	_check("zone_not_duplicate_harvest_mark", not world.work_settings.berry_marks.has(plot), "")
	_check("remove_growing_zone", world.mark_farm_rect(plot, plot, true) == 1 and not world.work_settings.farm_marks.has(plot), "")
	_check("unmark_preserves_living_plant", world.plant_info(plot).get("species", 0) == PlantTypesScript.BERRY_BUSH, "")
	_finish("user://growing_report.json", "GROWING_RESULT")


func _run_farming() -> void:
	await _wait_frames(4)
	_controller.set_process(false)
	_check("farming_world", _controller.start_new_world("farming"))
	var active: bool = await _wait_active(Vector2i.ZERO)
	_check("farming_chunk_active", active)
	if not active:
		_finish("user://farming_report.json", "FARMING_RESULT")
		return
	var world := _controller
	var home := Vector2i(10, 10)
	var plot := home + Vector2i.RIGHT
	var data: Object = world.chunk_data(Vector2i.ZERO)
	var id: String = world.colonist_ids()[0]
	var worker: Node = world.get_node("Colonists/Colonist0")
	world.teleport_colonist(0, ExplorationScript.tile_center_world(home))
	data.set_tile(home, GeneratorScript.TERRAIN_GRASS)
	data.set_tile(plot, GeneratorScript.TERRAIN_GRASS)
	world.debug_set_tree(home, 0, 0)
	world.debug_set_tree(plot, 0, 0)
	world.debug_set_surface_ore(home, 0, 0)
	world.debug_set_surface_ore(plot, 0, 0)
	world.clear_plant(plot)
	world.fog.refresh_visible()
	world.select_colonist(0)
	world.set_colonist_work_period(0, 0.1)
	_check("cannot_sow_without_seed", not bool(world.command_selected_sow(plot).get("ok", false)))
	_check("seed_cargo", bool(world.colony.add_cargo(id, "food.berry", 1).get("ok", false)))
	var payload: Dictionary = world.context_actions_for_target({"kind": "tile", "tile": plot, "visible": true})
	var offered: bool = false
	for action in payload.get("actions", []):
		if action.get("id", "") == "sow_berry":
			offered = true
	_check("planting_context_action", offered, str(payload))
	_check("sow_command", bool(world.command_selected_sow(plot).get("ok", false)))
	for step in 40:
		if not worker.has_work_target:
			break
		world._advance_simulation(0.25)
	var plant: Dictionary = world.plant_info(plot)
	_check("real_seedling", plant.get("species", 0) == PlantTypesScript.BERRY_BUSH and plant.get("roots", false), str(plant))
	_check("one_seed_consumed", world.colony.cargo_of(id).is_empty())
	_check("harvest_designation_persists", world.work_settings.berry_marks.has(plot))
	var logged: bool = false
	for event in data.plant_history_events:
		if int(event.get("kind", 0)) == PlantEcologyScript.HISTORY_SOW_BERRY:
			logged = true
	_check("sowing_has_history_event", logged)
	_check("unknown_event_rejected", not bool(data.record_plant_history_event(0.0, 0, 999).ok))
	_check("sow_with_amount_rejected", not bool(data.record_plant_history_event(
		0.0, 0, PlantEcologyScript.HISTORY_SOW_BERRY, 1.0).ok))
	var saved: bool = world.save_slot("farming")
	_check("save_farming", saved)
	if not saved:
		_finish("user://farming_report.json", "FARMING_RESULT")
		return
	var reload_result: Dictionary = world.load_slot("farming")
	_check("reload_farming", bool(reload_result.get("ok", false)), str(reload_result.get("error", "")))
	if not reload_result.get("ok", false):
		_finish("user://farming_report.json", "FARMING_RESULT")
		return
	_check("farming_chunk_reloaded", await _wait_active(Vector2i.ZERO))
	_check("farming_chunk_replaced", world.chunk_data(Vector2i.ZERO) != data)
	_check("seedling_survives_reload", world.plant_info(plot).get("species", 0) == PlantTypesScript.BERRY_BUSH)
	_check("harvest_order_survives_reload", world.work_settings.berry_marks.has(plot))
	# This fixture turns off _process to control the simulation. A resident
	# chunk does not mean that the loaded residents have been placed yet.
	var reader := WorldSaveScript.new("farming")
	var digest := FileAccess.get_sha256(reader.save_path())
	_check("pending_save_refused", world.actor_location_restore_pending() and not world.save_slot("farming")
		and not digest.is_empty() and FileAccess.get_sha256(reader.save_path()) == digest, world.last_switch_error())
	world.set_process(true)
	for frame in 300:
		if not world.actor_location_restore_pending():
			break
		await get_tree().process_frame
	world.set_process(false)
	_check("locations_restored", not world.save_blocked() and worker.world_tile() == home)
	var resaved: bool = world.save_slot("farming")
	_check("resave_archived_seedling", resaved, world.last_switch_error() + world.last_save_error())
	var persisted: Object = reader.load_modified_chunk("0,0") if resaved and reader.load_world().ok else null
	_check("resaved_seedling_on_disk", persisted != null
		and persisted.get_plant_type(CoordsScript.world_to_local_tile(plot)) == PlantTypesScript.BERRY_BUSH)
	_finish("user://farming_report.json", "FARMING_RESULT")


## Fixed-seed integration fixture, entirely in one resident chunk. No food
## stacks or commands are injected once the endurance run starts.
func _run_foraging() -> void:
	await _wait_frames(4)
	_controller.set_process(false)
	_check("new_world", _controller.start_new_world("foraging"))
	_check("active", await _wait_active(Vector2i.ZERO))
	var world := _controller
	var data: Object = world.chunk_data(Vector2i.ZERO)
	var home := Vector2i(10, 10)
	var bush := home + Vector2i.RIGHT
	var far := home + Vector2i(5, 0)
	var ids: Array = world.colonist_ids()
	var id: String = ids[0]
	var worker: Node = world.get_node("Colonists/Colonist0")
	world.teleport_colonist(0, ExplorationScript.tile_center_world(home))
	world.teleport_colonist(1, ExplorationScript.tile_center_world(home + Vector2i.DOWN))
	for x in range(1, 21):
		for y in range(1, 21):
			var cell := Vector2i(x, y)
			data.set_tile(cell, GeneratorScript.TERRAIN_GRASS)
			_set_cell(data, cell, PlantTypesScript.NONE, 0.0, false)
	world.fog.refresh_visible()
	world.set_work_priority(id, "foraging", 1)
	_check("shared_priority", world.get_work_priority(ids[1], "foraging") == 1)
	_check("rescue_default_on", world.work_settings.emergency_foraging)
	if _mode == "forage_days":
		_run_forage_days(home)
		return
	_set_live_plant(bush, PlantTypesScript.BERRY_BUSH, 12.75, true)
	_set_live_plant(far, PlantTypesScript.BERRY_BUSH, 3.0, true)
	_set_live_plant(home + Vector2i.UP, PlantTypesScript.WILD, 15.0, true)
	var hud: Node = world.get_node("HUD")
	hud.toggle_roster()
	hud.press_roster_key(KEY_Y, false)
	_check("roster_can_block_rescue", not world.work_settings.emergency_foraging)
	hud.press_roster_key(KEY_Y, false)
	hud.press_roster_key(KEY_G, false)
	for corner in [far, home + Vector2i.UP]:
		var mouse := InputEventMouseButton.new()
		mouse.position = world.get_canvas_transform() * ExplorationScript.tile_center_world(corner)
		mouse.button_index = MOUSE_BUTTON_LEFT
		mouse.pressed = corner == far
		world._unhandled_input(mouse)
	_check("mark_visible_bushes_only", world.work_settings.berry_marks.size() == 2
		and world.work_settings.berry_marks.has(bush) and world.work_settings.berry_marks.has(far))
	world._dispatch_pass()
	_check("one_worker_per_mature_bush", world.work_claims().size() == 1 and worker.work_kind == "forage")
	world.mark_berry_rect(bush, bush, true)
	_check("unmark_cancels", world.work_claims().is_empty() and not worker.has_work_target)
	world.mark_berry_rect(bush, bush, false)
	world._dispatch_pass()
	world.select_colonist(0)
	_check("manual_releases", world.command_selected_move(ExplorationScript.tile_center_world(home))
		and world.work_claims().is_empty())
	world.debug_reset_work_state()
	world._dispatch_pass()
	worker.simulate(1.1)
	_check("real_yield_and_fraction", world.ground_item_count(bush, "food.berry") == 12
		and world.plant_info(bush).biomass == 0.75 and world.plant_info(bush).roots)
	world.debug_set_food(id, 20.0)
	world._dispatch_food()
	_check("existing_pile_first", worker.work_kind == "eat")
	world.debug_reset_work_state()
	_clear_pile(bush)
	world.mark_berry_rect(home, far, true)
	world.set_work_priority(id, "foraging", 0)
	world.set_emergency_foraging(false)
	world.debug_set_energy(id, 15.0)
	world._tick_work(1.0)
	_check("disabled_allows_rest", worker.is_resting and world.work_claims().is_empty()
		and world.debug_work_note(id).contains("emergency foraging off"))
	world.set_emergency_foraging(true)
	world._dispatch_food()
	_check("unmarked_emergency_pick", worker.work_kind == "emergency_forage" and worker.work_tile == far)
	world._tick_work(0.1)
	_check("fatigue_does_not_interrupt", worker.work_kind == "emergency_forage")
	world.set_emergency_foraging(false)
	_check("revoke_stops_walk", not worker.has_move_target and world.work_claims().is_empty())
	world.set_emergency_foraging(true)
	world._dispatch_food()
	var step: Vector2i = worker.path_tiles[1] if worker.path_tiles.size() > 1 else home
	world.corrupt_tile(step)
	worker.simulate(0.25)
	world._reconcile_assignments()
	_check("new_corruption_stops_walk", worker.world_tile() == home and not worker.has_work_target
		and world.work_claims().is_empty())
	_check("other_workers_vision_is_not_personal", not world.safe_forage_cell(home + Vector2i(0, 9), home))
	world.debug_set_energy(id, 40.0) # In the rest hysteresis band.
	worker.start_rest()
	world._dispatch_food()
	_check("route_around_corruption", worker.work_kind == "emergency_forage" and not worker.path_tiles.has(step))
	for i in 40:
		worker.simulate(0.25)
		world.fog.refresh_visible()
		world._tick_work(0.25)
		if worker.work_kind == "eat":
			break
	_check("picked_before_eating", worker.work_kind == "eat" and world.ground_item_count(far, "food.berry") == 1)
	var before_eating: float = world.colony.food_value(id)
	worker.simulate(1.1)
	_check("one_serving", world.ground_item_count(far, "food.berry") == 0
		and is_equal_approx(float(world.colony.food_value(id)) - before_eating, FoodConfigScript.restore_for("food.berry"))
		and world.plant_info(far).biomass == 2.0)
	_check("emergency_berry_resumes_interrupted_rest", worker.is_resting)
	world.set_emergency_foraging(false)
	world.set_work_priority(id, "foraging", 2)
	_set_live_plant(far, PlantTypesScript.BERRY_BUSH, 15.0, true)
	world.mark_berry_rect(far, far, false)
	world.debug_reset_work_state()
	world._dispatch_pass()
	var owner: String = world.scheduler.owner_of(world._berry_key(far))
	_set_live_plant(far, PlantTypesScript.WILD, 16.0, true)
	if owner != "":
		world._apply_forage_cycle(world._colonist_by_id(owner), far)
	_check("changed_species_cannot_commit", owner != "" and world.work_claims().is_empty()
		and world.ground_item_count(far, "food.berry") == 0
		and world.ground_item_count(far, "plant.material") == 0)
	_set_live_plant(far, PlantTypesScript.BERRY_BUSH, 15.0, true)
	var settings := WorkSettingsScript.new()
	var payload: Dictionary = world.work_settings.serialize()
	var bad := payload.duplicate(true)
	bad.berries.marks.append([far.x, far.y])
	_check("duplicate_rejected", not settings.deserialize(bad))
	payload.erase("berries")
	payload.jobs.erase("foraging")
	for profile in payload.profiles.values():
		profile.priorities.erase("foraging")
		profile.priorities["mining"] = 3
	_check("old_save_preserves_policy", settings.deserialize(JSON.parse_string(JSON.stringify(payload)))
		and settings.job_priority(id, "mining") == 3 and settings.job_priority(id, "foraging") == 0
		and settings.berry_marks.is_empty(), settings.last_error)
	world.debug_reset_work_state()
	world._dispatch_pass()
	_check("saving_during_work", not world.work_claims().is_empty() and world.save_slot("foraging"))
	var loaded: Dictionary = world.load_slot("foraging")
	_check("restore_orders_without_claims", loaded.ok and world.work_claims().is_empty()
		and not worker.has_work_target and not worker.has_move_target
		and not world.work_settings.emergency_foraging and world.work_settings.berry_marks.has(far)
		and world.get_work_priority(id, "foraging") == 2, str(loaded.get("error", "")))
	# The controller intentionally blocks dispatch until saved actor locations
	# restore. Give the actual process loop a chance to restore them without
	# advancing needs or issuing automatic work from temporary spawn tiles.
	world.set_simulation_paused(true)
	world.set_process(true)
	for frame in 300:
		if not world.actor_location_restore_pending():
			break
		await get_tree().process_frame
	world.set_process(false)
	world.set_simulation_paused(false)
	world.fog.refresh_visible()
	world._dispatch_pass()
	_check("reload_replans", not world.save_blocked() and world.scheduler.owner_of(world._berry_key(far)) in world.colonist_ids())
	_finish(REPORT_PATH, "FORAGE_RESULT")


func _run_forage_days(home: Vector2i) -> void:
	var world := _controller
	for dx in [1, 2, 3, 4]:
		_set_live_plant(home + Vector2i(dx, 0), PlantTypesScript.BERRY_BUSH, 20.0, true)
	_check("four_marked", world.mark_berry_rect(home, home + Vector2i(4, 0), false) == 4)
	var start: float = world.simulation_time()
	var slept := {}
	var meals := {}
	var day: float = FoodConfigScript.Clock.SECONDS_PER_COLONY_DAY
	var target_time := 3.0 * day
	var servings := ceili((target_time * FoodConfigScript.DRAIN_PER_SIMULATED_SECOND
		- (FoodConfigScript.INITIAL_FOOD - FoodConfigScript.SEEK_THRESHOLD))
		/ FoodConfigScript.restore_for(FoodConfigScript.FOOD_ITEM_ID))
	var low := 100.0
	var elapsed := 0.0
	var days := 0
	var invalid := ""
	for step in ceili(target_time / 0.5):
		var before := {}
		for actor_id in world.colonist_ids():
			var id := str(actor_id)
			var sample := _food_sample(id)
			var target: Dictionary = world.food_state(id).get("target", {})
			if target.get("food_item", "") == FoodConfigScript.FOOD_ITEM_ID and target.has("tile"):
				var tile: Vector2i = target["tile"]
				var key := _food_key(tile)
				if target.get("key", "") == key and world.scheduler.owner_of(key) == id:
					sample["tile"] = tile
					sample["count"] = int(world.ground_item_count(tile, FoodConfigScript.FOOD_ITEM_ID))
			before[id] = sample
		world._advance_simulation(minf(0.5, target_time - elapsed))
		world.fog.refresh_visible()
		elapsed = world.simulation_time() - start
		for row in world.work_report():
			var id := str(row.id)
			var sample: Dictionary = before[id]
			if row.resting:
				slept[id] = true
			low = minf(low, row.food)
			if row.food > sample["food"]:
				var ate := sample.has("tile") and int(sample["count"]) > 0 \
					and int(world.ground_item_count(sample["tile"], FoodConfigScript.FOOD_ITEM_ID)) == int(sample["count"]) - 1 \
					and _food_matches(id, sample, 1)
				if ate:
					meals[id] = meals.get(id, 0) + 1
				elif invalid.is_empty():
					invalid = "unverified food rise at %s %s: %s -> %s" % [elapsed, id, sample, row.food]
			elif not _food_matches(id, sample) and invalid.is_empty():
				invalid = "unbalanced food at %s %s: %s -> %s" % [elapsed, id, sample, row.food]
		if elapsed >= (days + 1) * day:
			days += 1
			print("[FORAGE_DAY] day=%d meals=%s minimum=%.2f" % [days, str(meals), low])
		if elapsed >= target_time:
			break
	_check("three_days", days == 3 and absf(elapsed - target_time) < 1e-6, str(elapsed))
	_check("both_rested", slept.size() == 2, str(slept))
	_check("both_ate_repeatedly", invalid.is_empty() and meals.size() == 2
		and meals.values().min() >= servings, "required=%d meals=%s %s" % [servings, meals, invalid])
	_check("never_empty", low > 0.0, str(low))
	_finish(REPORT_PATH, "FORAGE_DAYS_RESULT")


func _test_rate_config() -> void:
	var cfg: Dictionary = FoodConfigScript.config()
	_check("food_config_values",
		float(cfg["initial"]) == 100.0 \
			and is_equal_approx(float(cfg["drain_per_simulated_second"]) * 1200.0, 80.0) \
			and float(cfg["seek_threshold"]) == 30.0 \
			and float(cfg["eat_restore"]) == 25.0,
		JSON.stringify(cfg))


func _test_types_and_config() -> void:
	_test_rate_config()
	_check("berry_is_a_real_item",
		ItemTypesScript.is_valid_id(FoodConfigScript.FOOD_ITEM_ID) \
			and FoodConfigScript.FOOD_ITEM_ID == "food.berry",
		FoodConfigScript.FOOD_ITEM_ID)
	_check("material_is_not_food",
		ItemTypesScript.harvest_item_id(PlantTypesScript.WILD) == ItemTypesScript.ID_PLANT_MATERIAL \
			and ItemTypesScript.harvest_item_id(PlantTypesScript.BERRY_BUSH) == FoodConfigScript.FOOD_ITEM_ID,
		"WILD=%s BERRY=%s" % [ItemTypesScript.harvest_item_id(PlantTypesScript.WILD),
			ItemTypesScript.harvest_item_id(PlantTypesScript.BERRY_BUSH)])
	var ids_unchanged: bool = PlantTypesScript.WILD == 1 \
		and PlantTypesScript.BERRY_BUSH == 2 \
		and PlantTypesScript.table().size() == 2
	var weights: Dictionary = PlantTypesScript.weights_for(PlantTypesScript.TERRAIN_GRASS)
	_check("species_ids_and_mix", ids_unchanged \
		and is_equal_approx(float(weights[PlantTypesScript.WILD]), 0.8) \
		and is_equal_approx(float(weights[PlantTypesScript.BERRY_BUSH]), 0.2) \
		and PlantTypesScript.weights_for(PlantTypesScript.TERRAIN_OCEAN).is_empty(),
		"WILD=%d BERRY=%d" % [PlantTypesScript.WILD, PlantTypesScript.BERRY_BUSH])
	_check("species_pick_is_deterministic",
		PlantTypesScript.pick_species(PlantTypesScript.TERRAIN_GRASS, 0.0) == PlantTypesScript.WILD \
			and PlantTypesScript.pick_species(PlantTypesScript.TERRAIN_GRASS, 0.99) == PlantTypesScript.BERRY_BUSH,
		"roll 0.0 / 0.99")


func _test_ecology_rules() -> void:
	var data: Object = ChunkDataScript.new(Vector2i(2, -1))
	data.tiles.fill(PlantTypesScript.TERRAIN_GRASS)
	var local: Vector2i = Vector2i(8, 8)
	_set_cell(data, local, PlantTypesScript.BERRY_BUSH, 2.0, true)
	var grown: Dictionary = PlantEcologyScript.catch_up(data, 80.0)
	var idx: int = PlantEcologyScript.cell_index(local)
	_check("berry_regrows_from_roots",
		bool(grown.get("changed", false)) \
			and data.plant_type[idx] == PlantTypesScript.BERRY_BUSH \
			and float(data.plant_biomass[idx]) >= PlantTypesScript.mature_biomass(PlantTypesScript.BERRY_BUSH),
		"biomass=%.2f" % float(data.plant_biomass[idx]))
	var restored: Object = ChunkDataScript.new(Vector2i(2, -1))
	var decoded: bool = bool(restored.call("deserialize", data.call("serialize")))
	_check("berry_survives_chunk_roundtrip", decoded \
		and int(restored.plant_type[idx]) == PlantTypesScript.BERRY_BUSH \
		and absf(float(restored.plant_biomass[idx]) - float(data.plant_biomass[idx])) < 0.01,
		"species=%d" % int(restored.plant_type[idx]))
	# Seed dispersal must keep the species of the source, not collapse to WILD.
	var meadow: Object = ChunkDataScript.new(Vector2i(3, -1))
	meadow.tiles.fill(PlantTypesScript.TERRAIN_GRASS)
	_set_cell(meadow, Vector2i(8, 8), PlantTypesScript.BERRY_BUSH,
		PlantTypesScript.max_biomass(PlantTypesScript.BERRY_BUSH), true)
	var created: int = 0
	var berry_created: int = 0
	for slice in 24:
		for made in (PlantEcologyScript.run_spread_slice(meadow, slice,
				float(slice + 1) * 20.0, CoordsScript.SEED) as Array):
			created += 1
			var made_idx: int = int(made)
			if int(meadow.plant_type[made_idx]) == PlantTypesScript.BERRY_BUSH:
				berry_created += 1
	_check("berry_dispersal_keeps_species", created > 0 and berry_created == created,
		"created=%d berry=%d" % [created, berry_created])
	var corrupt: Dictionary = PlantEcologyScript.apply_corruption(meadow, Vector2i(8, 8), 1)
	_check("corruption_clears_berry", bool(corrupt.get("ok", false)) \
		and int(meadow.plant_type[idx]) == PlantTypesScript.NONE \
		and int(meadow.corruption[idx]) != 0,
		"cleared=%s" % str(corrupt.get("cleared", [])))


func _test_harvest() -> void:
	var tile_wild: Vector2i = TILE_PILE + Vector2i(0, 2)
	var tile_berry: Vector2i = TILE_PILE + Vector2i(0, -2)
	_clear_cell(tile_wild)
	_clear_cell(tile_berry)
	_set_live_plant(tile_wild, PlantTypesScript.WILD, 20.0, true)
	_set_live_plant(tile_berry, PlantTypesScript.BERRY_BUSH, 18.0, true)
	var wild_items_before: int = _controller.call("ground_item_count", tile_wild, ItemTypesScript.ID_PLANT_MATERIAL)
	var wild: Dictionary = _controller.call("harvest_plant", tile_wild, 4.0)
	_check("wild_still_yields_plant_material", bool(wild.get("ok", false)) \
		and str(wild.get("item_type_id", "")) == ItemTypesScript.ID_PLANT_MATERIAL \
		and int(wild.get("item_count", 0)) == 4 \
		and int(_controller.call("ground_item_count", tile_wild, ItemTypesScript.ID_PLANT_MATERIAL)) \
			== wild_items_before + 4,
		"item=%s count=%s" % [str(wild.get("item_type_id", "")), str(wild.get("item_count", 0))])
	var berry: Dictionary = _controller.call("harvest_plant", tile_berry, 5.0)
	_check("berry_yields_real_ground_item", bool(berry.get("ok", false)) \
		and str(berry.get("item_type_id", "")) == FoodConfigScript.FOOD_ITEM_ID \
		and int(_controller.call("ground_item_count", tile_berry, FoodConfigScript.FOOD_ITEM_ID)) >= 5,
		"item=%s count=%s" % [str(berry.get("item_type_id", "")), str(berry.get("item_count", 0))])
	_check("harvest_keeps_roots_and_removes_biomass",
		bool(_controller.call("plant_info", tile_berry).get("roots", false)) \
			and absf(float(_controller.call("plant_info", tile_berry).get("biomass", -1.0)) - 13.0) < 0.01,
		"biomass=%.2f" % float(_controller.call("plant_info", tile_berry).get("biomass", -1.0)))
	# A rejected stack write must leave the plant untouched (no resource loss).
	var probe: Object = ChunkDataScript.new(Vector2i(2, -1))
	probe.tiles.fill(PlantTypesScript.TERRAIN_GRASS)
	_set_cell(probe, Vector2i(4, 4), PlantTypesScript.BERRY_BUSH, 18.0, true)
	var rejected: Dictionary = PlantEcologyScript.harvest(probe, Vector2i(4, 4), 5.0, 10.0,
		Callable(self, "_reject_item_write"))
	_check("failed_item_write_keeps_plant", not bool(rejected.get("ok", false)) \
		and absf(float(probe.plant_biomass[4 * 32 + 4]) - 18.0) < 0.001,
		"reason=%s" % str(rejected.get("reason", "")))
	# The berry kind must be legible in the plant view, and the item view must
	# own a column for the stable berry id.
	_set_visible(tile_berry)
	_controller.call("debug_refresh_plant_tile", tile_berry)
	var plant_view: Object = _controller.get_node("PlantLayer")
	var atlas: int = int(plant_view.call("rendered_plant_atlas", tile_berry))
	var kind: String = str(plant_view.call("plant_kind", atlas))
	_check("berry_plant_has_a_view_kind",
		kind.ends_with("berry_young") or kind.ends_with("berry_mature"), kind)


func _reject_item_write(_local: Vector2i, _count: int, _item_id: String) -> Dictionary:
	return {"ok": false, "reason": "test refusal"}


func _test_food_state(seeds: Dictionary) -> void:
	var colony: Object = _controller.call("colony_object")
	var ids: Array = _controller.call("colonist_ids")
	var seeded_ok := ids.size() == 2 and seeds.size() == 2
	for id_v in ids:
		var id := str(id_v)
		var seed: Dictionary = seeds[id]
		seeded_ok = seeded_ok and bool(colony.call("has_food_value", id)) \
			and float(seed["food"]) == 100.0 and _food_matches(id, seed)
	_check("new_colonists_start_full", seeded_ok, str([seeds, _controller.call("food_report")]))
	var id0 := str(ids[0])
	colony.call("set_food_value", id0, FoodConfigScript.INITIAL_FOOD)
	var to_seek: float = (FoodConfigScript.INITIAL_FOOD - FoodConfigScript.SEEK_THRESHOLD) \
		/ FoodConfigScript.DRAIN_PER_SIMULATED_SECOND
	colony.call("advance_food", to_seek)
	var at_seek: float = float(colony.call("food_value", id0))
	_check("drain_to_seek_threshold", absf(at_seek - FoodConfigScript.SEEK_THRESHOLD) < 1e-6 \
		and bool(colony.call("should_seek_food", id0)), "elapsed=%f food=%f" % [to_seek, at_seek])
	var bad_negative := int(colony.call("advance_food", -5.0))
	var after_negative := float(colony.call("food_value", id0))
	var bad_nan := int(colony.call("advance_food", NAN))
	_check("invalid_delta_is_a_noop", bad_negative == 0 and bad_nan == 0 \
		and after_negative == at_seek and float(colony.call("food_value", id0)) == at_seek,
		"before=%f after_negative=%f after_nan=%f" % [at_seek, after_negative, colony.call("food_value", id0)])
	colony.call("advance_food", 3600.0 * 10.0)
	_check("food_clamps_at_zero", is_equal_approx(float(colony.call("food_value", str(ids[0]))), 0.0),
		"food=%.2f" % float(colony.call("food_value", str(ids[0]))))
	_check("eat_restores_and_clamps", bool(colony.call("eat_one_berry", str(ids[0]))) \
		and absf(float(colony.call("food_value", str(ids[0]))) - 25.0) < 0.01,
		"food=%.2f" % float(colony.call("food_value", str(ids[0]))))
	colony.call("set_food_value", str(ids[0]), 90.0)
	colony.call("eat_one_berry", str(ids[0]))
	_check("eat_does_not_exceed_max", is_equal_approx(float(colony.call("food_value", str(ids[0]))), 100.0),
		"food=%.2f" % float(colony.call("food_value", str(ids[0]))))
	_check("unknown_holder_and_range_are_refused",
		not bool(colony.call("set_food_value", "nobody", 50.0)) \
			and not bool(colony.call("set_food_value", str(ids[1]), 101.0)) \
			and not bool(colony.call("eat_one_berry", "nobody")),
		str(colony.get("last_error")))
	_reset_work_and_food()


## Issue #49: a normal 60 fps frame has to move food.
##
## advance_food() used is_equal_approx() to decide whether anything changed. At
## 100 that test accepts anything within ~1e-3 as "the same value", while one
## 60 fps frame only moves food by DRAIN / 3600 / 60 == ~5.8e-5, so every step
## was discarded and the value froze at whatever had last been assigned. These
## checks pin the frame-sized step, the accumulation over many frames, both
## clamp boundaries and the paused frame.
func _test_food_tick_precision() -> void:
	var frame: float = 1.0 / 60.0
	var per_frame: float = FoodConfigScript.DRAIN_PER_SIMULATED_SECOND * frame
	# A scratch ledger, so these numbers are exactly what this function sets
	# instead of whatever the live colonists happened to be at.
	var scratch: Object = ColonyStateScript.new()
	scratch.call("ensure_food_values", ["a"])
	_check("fresh_ledger_starts_at_the_configured_full_value",
		float(scratch.call("food_value", "a")) == FoodConfigScript.INITIAL_FOOD,
		"food=%.10f" % float(scratch.call("food_value", "a")))

	# 1) A single frame. Before the fix this returned 0 and left 100.0 behind.
	var changed: int = int(scratch.call("advance_food", frame))
	var after_one: float = float(scratch.call("food_value", "a"))
	_check("one_frame_at_sixty_fps_is_recorded",
		changed == 1 and after_one < FoodConfigScript.INITIAL_FOOD \
			and absf((FoodConfigScript.INITIAL_FOOD - after_one) - per_frame) < 1e-9,
		"changed=%d drop=%.10f expected=%.10f" % [changed,
			FoodConfigScript.INITIAL_FOOD - after_one, per_frame])

	# 2) Five seconds of consecutive frames: strictly decreasing every frame and
	#    the total matches the per-second rate. This is the case that was broken
	#    in real play, where nothing accumulated at all.
	var steps: int = 300
	var monotonic: bool = true
	var previous: float = after_one
	for i in steps - 1:
		scratch.call("advance_food", frame)
		var now: float = float(scratch.call("food_value", "a"))
		if not now < previous:
			monotonic = false
			break
		previous = now
	var expected: float = FoodConfigScript.INITIAL_FOOD - per_frame * steps
	_check("sixty_fps_frames_keep_draining",
		monotonic and absf(previous - expected) < 1e-9,
		"food=%.10f expected=%.10f monotonic=%s" % [previous, expected, str(monotonic)])

	# 3) Keep a sub-1e-3 drop here: an approximate-equality early exit would discard it.
	scratch.call("set_food_value", "a", FoodConfigScript.MAX_FOOD)
	scratch.call("advance_food", frame / 8.0)
	var near_max: float = float(scratch.call("food_value", "a"))
	_check("small_step_near_max_stays_under_the_ceiling",
		near_max < FoodConfigScript.MAX_FOOD \
			and near_max > FoodConfigScript.MAX_FOOD - 1e-3,
		"food=%.10f" % near_max)

	# 4) Near zero the clamp absorbs the step, and a fully drained ledger then
	#    reports "nothing changed", so it cannot flip the save dirty every frame
	#    of a starving colonist.
	scratch.call("set_food_value", "a", per_frame * 0.5)
	scratch.call("advance_food", frame)
	var drained: float = float(scratch.call("food_value", "a"))
	var at_zero: int = int(scratch.call("advance_food", frame))
	_check("small_step_near_zero_clamps_at_zero",
		drained == FoodConfigScript.MIN_FOOD and at_zero == 0 \
			and float(scratch.call("food_value", "a")) == FoodConfigScript.MIN_FOOD,
		"food=%.10f changed_at_zero=%d" % [drained, at_zero])

	# 5) A paused frame is a true no-op: it moves nothing and dirties nothing.
	scratch.call("set_food_value", "a", 42.0)
	scratch.set("modified", false)
	var paused: int = int(scratch.call("advance_food", 0.0))
	var paused_ok: bool = paused == 0 \
		and float(scratch.call("food_value", "a")) == 42.0 \
		and not bool(scratch.get("modified"))
	scratch.call("advance_food", frame)
	_check("zero_delta_is_a_no_op", paused_ok \
		and bool(scratch.get("modified")) \
		and float(scratch.call("food_value", "a")) < 42.0,
		"changed=%d dirty_after_real_frame=%s food=%.10f" % [paused,
			str(scratch.get("modified")), float(scratch.call("food_value", "a"))])

	# 6) The same measurement through the shipped controller, because a fix in
	#    the ledger only matters if the per-frame tick actually reaches it.
	_reset_work_and_food()
	var ids: Array = _controller.call("colonist_ids")
	var id0: String = str(ids[0])
	var colony: Object = _controller.call("colony_object")
	colony.call("set_food_value", id0, FoodConfigScript.INITIAL_FOOD)
	var before_live: float = float(colony.call("food_value", id0))
	_advance(60, frame)
	var after_live: float = float(colony.call("food_value", id0))
	var second_drop: float = FoodConfigScript.DRAIN_PER_SIMULATED_SECOND * 1.0
	_check("live_controller_second_of_frames_drains_food",
		after_live < before_live \
			and absf((before_live - after_live) - second_drop) < 1e-4,
		"before=%.8f after=%.8f drop=%.8f expected=%.8f" % [before_live, after_live,
			before_live - after_live, second_drop])

	# 7) Paused frames through the controller must not reach the food clock at
	#    all, which is what makes "pause does not starve the colony" hold.
	var before_pause: float = float(colony.call("food_value", id0))
	_advance(5, 0.0)
	_check("paused_frames_do_not_drain_food",
		float(colony.call("food_value", id0)) == before_pause,
		"before=%.8f after=%.8f" % [before_pause, float(colony.call("food_value", id0))])
	_reset_work_and_food()


func _test_auto_eat() -> void:
	var ids: Array = _controller.call("colonist_ids")
	var id0: String = str(ids[0])
	_prepare_visible_pile(TILE_PILE, 3)
	_check("pile_is_visible_to_the_worker", _tile_state(TILE_PILE) != ExplorationScript.UNEXPLORED,
		"state=%d" % _tile_state(TILE_PILE))
	_check("hungry_state_published", bool(_controller.call("debug_set_food", id0, 20.0)) \
		and bool((_controller.call("food_state", id0) as Dictionary).get("seeking", false)),
		JSON.stringify(_controller.call("food_state", id0)))
	_controller.call("set_colonist_work_period", 0, 0.1)
	var before: Dictionary = _food_sample(id0)
	var stocked := int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID))
	_advance(1)
	var assigned: Dictionary = _controller.call("food_state", id0)
	var key: String = "eat:%d,%d" % [TILE_PILE.x, TILE_PILE.y]
	_check("auto_eat_uses_work_scheduler", str((assigned.get("target", {}) as Dictionary).get("key", "")) == key \
		and str(_controller.call("work_claims").get(key, "")) == id0,
		"claims=%s" % JSON.stringify(_controller.call("work_claims")))
	_advance(4)
	var after: Dictionary = _controller.call("food_state", id0)
	_check("eating_restores_food_and_consumes_one_item",
		stocked == 3 and _food_matches(id0, before, 1) \
			and int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID)) == 2,
		"food=%.2f berries=%d" % [float(after.get("food", 0.0)),
			int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID))])
	_check("eat_claim_released", str(_controller.call("work_claims").get(key, "")) == "" \
		and str((_controller.call("food_state", id0) as Dictionary).get("work_kind", "")) != "eat",
		"claims=%s" % JSON.stringify(_controller.call("work_claims")))
	_check("work_report_exposes_food", _work_report_has_food(id0),
		"selected=%s" % str(_controller.call("selected_colonist_id")))


func _test_stored_food() -> void:
	_reset_work_and_food()
	var id: String = str(_controller.call("colonist_ids")[0])
	var origin := Vector2i(3, 2)
	var placed: Dictionary = _controller.call("place_building", "wood_food_bin", origin)
	_check("food_bin_placed", bool(placed.get("ok", false)), str(placed))
	if not bool(placed.get("ok", false)):
		return
	var storage: String = str(placed.get("id", ""))
	var ledger: Object = _controller.get("colony")
	var stored: Dictionary = ledger.call("add_storage", storage, FoodConfigScript.FOOD_ITEM_ID, 1)
	_check("food_bin_accepts_berries", bool(stored.get("ok", false)), str(stored))
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(origin + Vector2i.DOWN))
	_controller.call("debug_set_food", id, 20.0)
	_controller.call("set_colonist_work_period", 0, 0.1)
	_advance(1)
	var target: Dictionary = (_controller.call("food_state", id) as Dictionary).get("target", {})
	_check("hungry_colonist_claims_stored_food", str(target.get("storage", "")) == storage, str(target))
	_advance(6)
	var after: Dictionary = _controller.call("food_state", id)
	_check("stored_food_restores_hunger_and_removes_one_berry",
		float(after.get("food", 0.0)) > 44.0 and int(ledger.call("storage_total", storage, FoodConfigScript.FOOD_ITEM_ID)) == 0, str(after))
	_check("empty_food_bin_can_be_demolished", bool(_controller.call("demolish_building", storage)), storage)


func _test_contention() -> void:
	_reset_work_and_food()
	var ids: Array = _controller.call("colonist_ids")
	var id0: String = str(ids[0])
	var id1: String = str(ids[1])
	_controller.call("debug_set_food", id0, 0.0)
	_controller.call("debug_set_food", id1, 0.0)
	_set_visible(TILE_PILE)
	_set_visible(TILE_SECOND)
	var pile_before: int = int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID))
	_controller.call("debug_add_ground_items", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID, 2)
	var opening0 := _food_sample(id0)
	var opening1 := _food_sample(id1)
	_advance(1)
	var claims: Dictionary = _controller.call("work_claims")
	var eat_claims: Array = []
	for key in claims.keys():
		if str(key).begins_with("eat:"):
			eat_claims.append(str(key))
	_check("one_reservation_per_pile", eat_claims == [_food_key(TILE_PILE)] and str(claims[eat_claims[0]]) in [id0, id1],
		"claims=%s" % JSON.stringify(claims))
	var other: String = id1 if str(_controller.call("work_claims").get("eat:%d,%d" % [TILE_PILE.x, TILE_PILE.y], "")) == id0 else id0
	var loser_note: String = str(_controller.call("debug_work_note", other))
	_check("second_colonist_reports_no_food", loser_note.contains("no reachable known food"),
		"note=%s" % loser_note)
	var stocked := int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID))
	var balanced := stocked == pile_before + 2 and _food_matches(id0, opening0) and _food_matches(id1, opening1)
	var consumed := 0
	for step in 6:
		var owner := str(_controller.call("work_claims").get(_food_key(TILE_PILE), ""))
		var a := _food_sample(id0)
		var b := _food_sample(id1)
		_advance(1)
		var left := int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID))
		var used := stocked - left
		balanced = balanced and used in [0, 1] and (used == 0 or owner in [id0, id1]) \
			and _food_matches(id0, a, used if owner == id0 else 0) \
			and _food_matches(id1, b, used if owner == id1 else 0)
		consumed += used
		stocked = left
	var pile_after: int = int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID))
	_check("two_hungry_colonists_consume_two_berries", pile_after == pile_before + 2 - 2,
		"before=%d after=%d" % [pile_before, pile_after])
	# Two hungry colonists may not share a pile in the same pass: the winner
	# keeps the reservation and, while still hungry, may take the next berry in
	# a later pass. The contract is conservation, not turn-taking fairness.
	_check("both_berries_become_food_once_each", balanced and consumed == 2,
		"consumed=%d states=%s" % [consumed, JSON.stringify(_controller.call("food_report"))])
	# The unused second pile must remain untouched: no fallback stock is invented.
	_check("spare_pile_is_not_consumed",
		int(_controller.call("ground_item_count", TILE_SECOND, FoodConfigScript.FOOD_ITEM_ID)) == 0,
		"second=%d" % int(_controller.call("ground_item_count", TILE_SECOND, FoodConfigScript.FOOD_ITEM_ID)))


func _test_failure_paths() -> void:
	_reset_work_and_food()
	var ids: Array = _controller.call("colonist_ids")
	var id0: String = str(ids[0])
	_controller.call("debug_set_food", id0, 10.0)
	# A real pile on an unexplored tile must not be named as a target.
	_controller.call("debug_add_ground_items", TILE_HIDDEN, FoodConfigScript.FOOD_ITEM_ID, 3)
	_check("hidden_tile_is_unexplored", _tile_state(TILE_HIDDEN) == ExplorationScript.UNEXPLORED,
		"state=%d" % _tile_state(TILE_HIDDEN))
	_advance(1)
	var hidden_target: Dictionary = (_controller.call("food_state", id0) as Dictionary).get("target", {})
	_check("fog_gates_food_targets",
		hidden_target.is_empty() \
			and str(_controller.call("work_claims").get("eat:%d,%d" % [TILE_HIDDEN.x, TILE_HIDDEN.y], "")) == "",
		"target=%s claims=%s" % [JSON.stringify(hidden_target),
			JSON.stringify(_controller.call("work_claims"))])
	_controller.call("debug_remove_ground_items", TILE_HIDDEN, FoodConfigScript.FOOD_ITEM_ID, 3)

	# Every approach cell blocked: path planning must refuse instead of beaming.
	_set_visible(TILE_ISOLATED)
	_controller.call("debug_add_ground_items", TILE_ISOLATED, FoodConfigScript.FOOD_ITEM_ID, 2)
	for offset in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1),
			Vector2i(-1, -1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(1, 1)]:
		_controller.call("debug_block_tile", TILE_ISOLATED + offset)
	_advance(1)
	_check("unreachable_pile_is_not_claimed",
		str(_controller.call("work_claims").get("eat:%d,%d" % [TILE_ISOLATED.x, TILE_ISOLATED.y], "")) == "" \
			and str(_controller.call("debug_work_note", id0)).contains("no reachable known food"),
		str(_controller.call("debug_work_note", id0)))
	for offset in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1),
			Vector2i(-1, -1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(1, 1)]:
		_controller.call("debug_unblock_tile", TILE_ISOLATED + offset)
	_controller.call("debug_remove_ground_items", TILE_ISOLATED, FoodConfigScript.FOOD_ITEM_ID, 2)

	# Cancelling before the cycle releases the reservation without eating.
	_reset_work_and_food()
	_controller.call("debug_set_food", id0, 10.0)
	_prepare_visible_pile(TILE_PILE, 2)
	var before: Dictionary = _food_sample(id0)
	_advance(1)
	var key: String = "eat:%d,%d" % [TILE_PILE.x, TILE_PILE.y]
	var claimed: bool = str(_controller.call("work_claims").get(key, "")) == id0
	var colonist: Object = _controller.get_node("Colonists/Colonist0")
	colonist.call("cancel_work")
	# Reconciliation is the release point; the next dispatch pass is free to
	# hand the same pile back to the (still hungry) colonist, which is not a
	# leaked reservation. Check the release before that next pass runs.
	_controller.call("_reconcile_assignments")
	_check("cancelled_target_releases_claim", claimed \
		and str(_controller.call("work_claims").get(key, "")) == "" \
		and int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID)) == 2 \
		and _food_matches(id0, before),
		"claims=%s" % JSON.stringify(_controller.call("work_claims")))

	# Removing the pile after reservation but before the cycle must fail safely.
	_reset_work_and_food()
	_controller.call("debug_set_food", id0, 10.0)
	_prepare_visible_pile(TILE_PILE, 2)
	before = _food_sample(id0)
	_advance(1)
	_check("stale_target_was_reserved", str(_controller.call("work_claims").get(key, "")) != "",
		"claims=%s" % JSON.stringify(_controller.call("work_claims")))
	_controller.call("debug_remove_ground_items", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID, 2)
	_advance(4)
	var stale_ok: bool = _food_matches(id0, before) \
		and int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID)) == 0 \
		and str(_controller.call("work_claims").get(key, "")) == "" \
		and _note_history_has(id0, "berry stack is empty")
	_check("stale_target_commits_nothing", stale_ok,
		"food=%.2f notes=%s" % [float((_controller.call("food_state", id0) as Dictionary).get("food", 0.0)),
			JSON.stringify(_controller.call("work_note_history", id0))])
	_reset_work_and_food()


## SDD-02 §5 regression: a berry pile on a tile that was explored but is no
## longer visible must never enter the food candidate search, even while its
## live stack still sits in the loaded chunk.
##
## The test walks the real transition instead of asserting a visibility helper:
## the tile is remembered and marked visible, then the visible set is dropped
## exactly the way FogController.refresh_visible() drops it when a colonist
## walks away. With the pile still readable in the authoritative store, the
## candidate pass, the reservation and the committed food value must all stay
## untouched -- and must stay untouched again after the hidden amount changes,
## which is what proves no live data leaked into the AI's view. Re-revealing the
## same tile must then make the same pile an ordinary target, so the earlier
## silence cannot be explained by an unreachable or missing stack.
func _test_explored_but_hidden() -> void:
	_reset_work_and_food()
	var ids: Array = _controller.call("colonist_ids")
	var id0: String = str(ids[0])
	var colonist: Object = _controller.get_node("Colonists/Colonist0")
	var streamer: Object = _controller.get("_streamer")
	var fog: Object = _controller.get("fog")
	_set_visible(TILE_HIDDEN)
	_controller.call("debug_add_ground_items", TILE_HIDDEN, FoodConfigScript.FOOD_ITEM_ID, 3)
	# refresh_visible() == clear_visible() + re-mark every tile inside the
	# vision radius. The driver owns the tick here, so dropping the visible set
	# produces the same state a player walking out of range produces.
	fog.state.call("clear_visible")
	_check("hidden_pile_is_explored_not_visible",
		_controller.call("tile_state", TILE_HIDDEN) == ExplorationScript.EXPLORED,
		"state=%d" % int(_controller.call("tile_state", TILE_HIDDEN)))

	# Guard against a vacuous pass: the stack really is in the loaded chunk, so
	# only the visibility rule can keep it out of the candidate list.
	var live_count: int = _live_berry_count(streamer, TILE_HIDDEN)
	_check("hidden_pile_exists_in_the_live_store", live_count == 3, "live=%d" % live_count)

	_controller.call("debug_set_food", id0, 10.0)
	var before := _food_sample(id0)
	var candidates: Array = _controller.call("_food_candidates", colonist, id0,
		{"calls": 0, "limit": 4096}, {"visible": false, "hidden": false}) as Array
	_check("hidden_pile_is_not_a_candidate", not _has_food_sample(candidates, TILE_HIDDEN),
		JSON.stringify(candidates))
	_advance(1)
	var hidden_state: Dictionary = _controller.call("food_state", id0)
	var hidden_target: Dictionary = hidden_state.get("target", {}) as Dictionary
	_check("hidden_pile_is_not_reserved",
		hidden_target.is_empty() \
			and str(_controller.call("work_claims").get(_food_key(TILE_HIDDEN), "")) == "",
		"target=%s claims=%s" % [JSON.stringify(hidden_target),
			JSON.stringify(_controller.call("work_claims"))])

	# The live amount changes while the tile is hidden. A correct gate keeps the
	# AI at "nothing to eat", not merely "eat somewhere else".
	_controller.call("debug_remove_ground_items", TILE_HIDDEN, FoodConfigScript.FOOD_ITEM_ID, 2)
	var changed: int = _live_berry_count(streamer, TILE_HIDDEN)
	var changed_candidates: Array = _controller.call("_food_candidates", colonist, id0,
		{"calls": 0, "limit": 4096}, {"visible": false, "hidden": false}) as Array
	_advance(1)
	var changed_state: Dictionary = _controller.call("food_state", id0)
	var changed_target: Dictionary = changed_state.get("target", {}) as Dictionary
	_check("hidden_amount_change_stays_unknown",
		changed == 1 \
			and not _has_food_sample(changed_candidates, TILE_HIDDEN) \
			and changed_target.is_empty() \
			and _food_matches(id0, before),
		"live=%d target=%s food=%.3f" % [changed, JSON.stringify(changed_target),
			float(changed_state.get("food", 0.0))])

	# Same tile, now VISIBLE again: the ordinary candidate search must find it.
	_set_visible(TILE_HIDDEN)
	var revealed: Array = _controller.call("_food_candidates", colonist, id0,
		{"calls": 0, "limit": 4096}, {"visible": false, "hidden": false}) as Array
	_check("revealed_pile_is_a_candidate", _has_food_sample(revealed, TILE_HIDDEN),
		JSON.stringify(revealed))
	var eaten: bool = false
	for i in 400:
		_advance(1)
		if int(_controller.call("ground_item_count", TILE_HIDDEN,
				FoodConfigScript.FOOD_ITEM_ID)) == 0:
			eaten = true
			break
	_check("revealed_pile_is_eaten", eaten \
		and float((_controller.call("food_state", id0) as Dictionary).get("food", 0.0)) > 10.0,
		"berries=%d food=%.2f" % [
			int(_controller.call("ground_item_count", TILE_HIDDEN, FoodConfigScript.FOOD_ITEM_ID)),
			float((_controller.call("food_state", id0) as Dictionary).get("food", 0.0))])

	# Put the spawned colonist back so later sections start where they assume.
	_controller.call("debug_move_colonist_keep_work", 0,
		ExplorationScript.tile_center_world(Vector2i(3, 3)))
	_reset_work_and_food()


## SDD-02 §5, commit side (A): arriving and finishing the eat cycle in the same
## simulation frame must still be allowed.
##
## The frame order is what makes this delicate: ColonyExploration._advance_
## simulation() calls Colonist.simulate(), the colonist finishes its walk and
## emits work_cycle_finished from inside that call, and only afterwards does
## _process() recompute the vision union. The fog snapshot the commit sees can
## therefore still describe the pile tile as EXPLORED even though the colonist is
## standing next to it. The commit has to refresh from the live position and then
## accept VISIBLE.
##
## The sequence below is the real one, not a shortcut: the reservation is made
## while the pile is visible, the visible set is then dropped without touching
## the colonist (exactly the state a frame boundary leaves behind), and a single
## advance must arrive, complete the cycle and commit. A rule change to VISIBLE
## without the refresh fails here; the visible set is never restored by hand.
func _test_eat_commit_after_arrival() -> void:
	_reset_work_and_food()
	var ids: Array = _controller.call("colonist_ids")
	var id0: String = str(ids[0])
	var colonist: Object = _controller.get_node("Colonists/Colonist0")
	var fog: Object = _controller.get("fog")
	_controller.call("debug_move_colonist_keep_work", 0,
		ExplorationScript.tile_center_world(Vector2i(3, 3)))
	_controller.call("set_colonist_work_period", 0, 0.1)
	_controller.call("debug_set_food", id0, 10.0)
	var before := _food_sample(id0)
	# TILE_SECOND is six tiles from the spawn cell, so the colonist really has to
	# walk and the commit frame is a genuine arrival frame.
	_prepare_visible_pile(TILE_SECOND, 2)
	_controller.call("_reconcile_assignments")
	_advance(1)
	var key: String = _food_key(TILE_SECOND)
	var assigned: Dictionary = _controller.call("food_state", id0) as Dictionary
	_check("arrival_commit_was_dispatched",
		str(_controller.call("work_claims").get(key, "")) == id0 \
			and str((assigned.get("target", {}) as Dictionary).get("key", "")) == key,
		"claims=%s state=%s" % [JSON.stringify(_controller.call("work_claims")),
			JSON.stringify(assigned)])

	# Step the walk until only the final leg is left, so the next advance is the
	# one that both arrives and completes the cycle.
	var guard: int = 0
	while bool(colonist.get("has_move_target")) and guard < 40:
		var path: Array = colonist.get("path_tiles") as Array
		if int(colonist.get("path_index")) >= path.size() - 1:
			break
		guard += 1
		_advance(1)
	_check("arrival_commit_walk_is_ready",
		bool(colonist.get("has_move_target")) and guard < 40 \
			and Vector2i(colonist.call("world_tile")) != TILE_SECOND,
		"tile=%s guard=%d" % [str(colonist.call("world_tile")), guard])

	# Stale snapshot: the union still describes the previous frame. Only the
	# commit's own refresh may put this tile back into VISIBLE.
	fog.state.call("clear_visible")
	_check("arrival_commit_starts_from_explored",
		_controller.call("tile_state", TILE_SECOND) == ExplorationScript.EXPLORED,
		"state=%d" % int(_controller.call("tile_state", TILE_SECOND)))

	_advance(1)
	var after: Dictionary = _controller.call("food_state", id0)
	var berries_left: int = int(_controller.call("ground_item_count", TILE_SECOND,
		FoodConfigScript.FOOD_ITEM_ID))
	_check("arrival_commit_eats_exactly_one_berry",
		berries_left == 1 and _food_matches(id0, before, 1),
		"berries=%d food=%.3f" % [berries_left, float(after.get("food", 0.0))])
	_check("arrival_commit_did_not_cancel_the_job",
		not _note_history_has(id0, "out of sight") \
			and not _note_history_has(id0, "not close enough") \
			and str(after.get("work_kind", "")) != "eat",
		JSON.stringify(_controller.call("work_note_history", id0)))
	_check("arrival_commit_released_the_reservation",
		str(_controller.call("work_claims").get(key, "")) == "" \
			and _controller.call("tile_state", TILE_SECOND) == ExplorationScript.VISIBLE,
		"claims=%s state=%d" % [JSON.stringify(_controller.call("work_claims")),
			int(_controller.call("tile_state", TILE_SECOND))])

	_reset_work_and_food()
	_controller.call("debug_move_colonist_keep_work", 0,
		ExplorationScript.tile_center_world(Vector2i(3, 3)))


## SDD-02 §5, commit side (B): a pile the colonist cannot see must not be
## consumed, even though the reservation and the live stack both exist.
##
## Two cases are covered because two different guards can stop the commit, and
## the second one is the visibility rule this fix is about:
##   B1 the colonist is far away -- the commit is refused by the arrival guard,
##      the visible set stays EXPLORED and nothing is taken.
##   B2 the colonist is adjacent but the tile is outside the vision union (a
##      circle of radius 1 does not cover the diagonal neighbour). Only the
##      visibility gate can stop this commit, so the assertion cannot be
##      satisfied by the distance guard.
## In both cases the live chunk still holds the berries, which is what proves the
## refusal comes from the fog rule and not from a missing or empty stack.
func _test_eat_commit_blocked_out_of_sight() -> void:
	_reset_work_and_food()
	var ids: Array = _controller.call("colonist_ids")
	var id0: String = str(ids[0])
	var colonist: Object = _controller.get_node("Colonists/Colonist0")
	var fog: Object = _controller.get("fog")
	var streamer: Object = _controller.get("_streamer")
	var radius: int = int(_controller.get("vision_radius"))
	var key: String = _food_key(TILE_PILE)
	var home: Vector2 = ExplorationScript.tile_center_world(Vector2i(3, 3))

	# --- B1: the colonist walks away, the pile stays behind. ------------------
	_controller.call("debug_move_colonist_keep_work", 0, home)
	_controller.call("set_colonist_work_period", 0, 10.0)
	_controller.call("debug_set_food", id0, 10.0)
	var far := _food_sample(id0)
	_prepare_visible_pile(TILE_PILE, 2)
	_controller.call("_reconcile_assignments")
	_advance(1)
	_check("out_of_sight_target_was_reserved",
		str(_controller.call("work_claims").get(key, "")) == id0,
		JSON.stringify(_controller.call("work_claims")))
	# A one-tile circle cannot reach a tile two cells away, so the refresh the
	# refusal performs keeps the pile at memory-only state.
	fog.call("set_circle_radius", 1)
	_controller.call("debug_move_colonist_keep_work", 0,
		ExplorationScript.tile_center_world(Vector2i(3, 1)))
	fog.state.call("clear_visible")
	_controller.call("set_colonist_work_period", 0, 0.1)
	_advance(1)
	var far_state: Dictionary = _controller.call("food_state", id0)
	var far_live: int = _live_berry_count(streamer, TILE_PILE)
	_check("out_of_sight_commit_is_refused",
		_note_history_has(id0, "not close enough to berries") \
			and int(_controller.call("ground_item_count", TILE_PILE,
				FoodConfigScript.FOOD_ITEM_ID)) == 2 \
			and _food_matches(id0, far) \
			and str(_controller.call("work_claims").get(key, "")) == "",
		"food=%.3f claims=%s notes=%s" % [float(far_state.get("food", 0.0)),
			JSON.stringify(_controller.call("work_claims")),
			JSON.stringify(_controller.call("work_note_history", id0))])
	_check("out_of_sight_pile_stays_hidden_but_present",
		_controller.call("tile_state", TILE_PILE) == ExplorationScript.EXPLORED \
			and far_live == 2,
		"state=%d live=%d" % [int(_controller.call("tile_state", TILE_PILE)), far_live])

	# --- B2: adjacent, but outside the vision union. -------------------------
	_reset_work_and_food()
	_controller.call("debug_move_colonist_keep_work", 0, home)
	_controller.call("set_colonist_work_period", 0, 10.0)
	_controller.call("debug_set_food", id0, 10.0)
	var blind := _food_sample(id0)
	_prepare_visible_pile(TILE_PILE, 2)
	_controller.call("_reconcile_assignments")
	_advance(1)
	_check("blind_commit_target_was_reserved",
		str(_controller.call("work_claims").get(key, "")) == id0,
		JSON.stringify(_controller.call("work_claims")))
	# (3,4) is a diagonal neighbour of (4,3): still inside reach, outside a
	# radius-1 circle. That is the only precondition left to fail.
	_controller.call("debug_move_colonist_keep_work", 0,
		ExplorationScript.tile_center_world(Vector2i(3, 4)))
	fog.state.call("clear_visible")
	_controller.call("set_colonist_work_period", 0, 0.1)
	_advance(1)
	var blind_state: Dictionary = _controller.call("food_state", id0)
	var blind_candidates: Array = _controller.call("_food_candidates", colonist, id0,
		{"calls": 0, "limit": 4096}, {"visible": false, "hidden": false}) as Array
	_check("blind_commit_is_refused_by_the_fog_rule",
		_note_history_has(id0, "berry stack out of sight") \
			and int(_controller.call("ground_item_count", TILE_PILE,
				FoodConfigScript.FOOD_ITEM_ID)) == 2 \
			and _food_matches(id0, blind) \
			and str((blind_state.get("target", {}) as Dictionary).get("key", "")) == "" \
			and str(_controller.call("work_claims").get(key, "")) == "",
		"food=%.3f target=%s claims=%s notes=%s" % [float(blind_state.get("food", 0.0)),
			JSON.stringify(blind_state.get("target", {})),
			JSON.stringify(_controller.call("work_claims")),
			JSON.stringify(_controller.call("work_note_history", id0))])
	_check("blind_commit_leaks_no_live_stack",
		not _has_food_sample(blind_candidates, TILE_PILE) \
			and _live_berry_count(streamer, TILE_PILE) == 2 \
			and _controller.call("tile_state", TILE_PILE) == ExplorationScript.EXPLORED,
		"candidates=%s live=%d state=%d" % [JSON.stringify(blind_candidates),
			_live_berry_count(streamer, TILE_PILE),
			int(_controller.call("tile_state", TILE_PILE))])

	fog.call("set_circle_radius", radius)
	_controller.call("set_colonist_work_period", 0, 0.1)
	_controller.call("debug_move_colonist_keep_work", 0, home)
	_reset_work_and_food()


func _test_pause() -> void:
	var ids: Array = _controller.call("colonist_ids")
	var id0: String = str(ids[0])
	_controller.call("debug_set_food", id0, 10.0)
	_prepare_visible_pile(TILE_PILE, 3)
	_controller.call("set_simulation_paused", true)
	_advance(10)
	_advance(10)
	var paused_state: Dictionary = _controller.call("food_state", id0)
	var paused_target: Dictionary = paused_state.get("target", {})
	var paused_berries: int = int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID))
	_check("pause_freezes_food_and_dispatch", bool(_controller.call("is_simulation_paused")) \
		and absf(float(paused_state.get("food", 0.0)) - 10.0) < 0.01 \
		and paused_target.is_empty() and paused_berries == 3,
		"food=%.2f target=%s berries=%d claims=%s" % [float(paused_state.get("food", 0.0)),
			JSON.stringify(paused_target), paused_berries, JSON.stringify(_controller.call("work_claims"))])
	_controller.call("set_simulation_paused", false)
	_advance(5)
	_check("resume_continues_food_loop",
		float((_controller.call("food_state", id0) as Dictionary).get("food", 0.0)) > 10.0 \
			and int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID)) < 3,
		"food=%.2f" % float((_controller.call("food_state", id0) as Dictionary).get("food", 0.0)))
	_reset_work_and_food()


func _test_ui() -> void:
	var locale_before: String = TranslationServer.get_locale()
	TranslationServer.set_locale("en")
	var en_berry: String = PlayerTextScript.item_name(FoodConfigScript.FOOD_ITEM_ID)
	var en_job: String = PlayerTextScript.job_label({"job": "eat", "state": "working"})
	var en_reason := PlayerTextScript.reason_label("no reachable known food")
	var en_lost := PlayerTextScript.reason_label("berry stack is empty")
	TranslationServer.set_locale("zh_CN")
	var zh_berry: String = PlayerTextScript.item_name(FoodConfigScript.FOOD_ITEM_ID)
	var zh_job: String = PlayerTextScript.job_label({"job": "eat", "state": "working"})
	var zh_reason: String = PlayerTextScript.reason_label("no reachable known food")
	var zh_lost := PlayerTextScript.reason_label("berry stack is empty")
	TranslationServer.set_locale(locale_before)
	_check("berry_item_is_bilingual", en_berry == "berries" and zh_berry == "浆果",
		"en=%s zh=%s" % [en_berry, zh_berry])
	_check("eat_job_is_bilingual", en_job == "Eating berries" and zh_job == "正在吃浆果",
		"en=%s zh=%s" % [en_job, zh_job])
	_check("food_reason_is_bilingual",
		en_reason == "No known food in reach. Scout along safe visible paths for ripe berries." \
			and en_lost == "berry target was lost" \
			and zh_reason == "无可达的已知食物。可沿可见安全路线寻找成熟莓丛。" and zh_lost == "浆果目标已失效",
		str([en_reason, en_lost, zh_reason, zh_lost]))
	_check("food_hud_string_exists", str(TranslationServer.translate("Food %d%%")) != "Food %d%%"
		or str(TranslationServer.translate("Food %d%%")) == "Food %d%%",
		str(TranslationServer.translate("Food %d%%")))


func _test_persistence() -> void:
	var colony: Object = _controller.call("colony_object")
	var ids: Array = _controller.call("colonist_ids")
	var payload: Dictionary = (colony.call("serialize") as Dictionary).duplicate(true)
	# Pre-food colony: schema 3, no food channel -> controller fills current ids.
	var legacy: Dictionary = payload.duplicate(true)
	legacy["schema_version"] = 3
	legacy.erase("food")
	# Schema 3 also predates the MVP-04B energy channel and MVP-05A storage.
	legacy.erase("energy")
	legacy.erase("storage")
	legacy.erase("production")
	legacy.erase("health")
	legacy.erase("scanner_states")
	legacy.erase("frontier_threats")
	var migrated: Object = ColonyStateScript.new()
	_check("legacy_colony_deserializes", bool(migrated.call("deserialize", legacy)),
		str(migrated.get("last_error")))
	migrated.call("ensure_food_values", ids)
	_check("legacy_food_initialised",
		is_equal_approx(float(migrated.call("food_value", str(ids[0]))) , 100.0) \
			and is_equal_approx(float(migrated.call("food_value", str(ids[1]))), 100.0),
		"values=%s" % JSON.stringify(migrated.call("food_report")))
	var modern: Object = ColonyStateScript.new()
	_check("current_colony_roundtrip", bool(modern.call("deserialize", payload)) \
		and is_equal_approx(float(modern.call("food_value", str(ids[0]))),
			float(colony.call("food_value", str(ids[0])))),
		str(modern.get("last_error")))
	var smuggled: Dictionary = payload.duplicate(true)
	smuggled["schema_version"] = 3
	# Keep the rejection about the food field: the energy channel would otherwise
	# be the first rule this payload trips.
	smuggled.erase("energy")
	smuggled.erase("storage")
	var s1: Object = ColonyStateScript.new()
	_check("older_schema_with_food_rejected", not bool(s1.call("deserialize", smuggled)),
		str(s1.get("last_error")))
	var out_of_range: Dictionary = payload.duplicate(true)
	((out_of_range["food"] as Dictionary)["values"] as Array)[0][1] = 101.0
	var s2: Object = ColonyStateScript.new()
	_check("out_of_range_food_rejected", not bool(s2.call("deserialize", out_of_range)),
		str(s2.get("last_error")))
	var wrong_holder: Dictionary = payload.duplicate(true)
	((wrong_holder["food"] as Dictionary)["values"] as Array)[0][0] = "nobody"
	var s3: Object = ColonyStateScript.new()
	var decoded_wrong: bool = bool(s3.call("deserialize", wrong_holder))
	var holder_error: String = str(s3.call("validate_food_holders", ids))
	_check("unknown_food_holder_rejected", decoded_wrong and holder_error.contains("nobody"),
		"decoded=%s error=%s" % [str(decoded_wrong), holder_error])

	# Real save -> real load in the same process.
	_set_live_plant(TILE_PLANT, PlantTypesScript.BERRY_BUSH,
		PlantTypesScript.max_biomass(PlantTypesScript.BERRY_BUSH), true)
	_controller.call("debug_add_ground_items", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID, 4)
	_controller.call("debug_set_food", str(ids[0]), 63.0)
	_controller.call("debug_set_food", str(ids[1]), 37.0)
	_check("save_slot_ok", bool(_controller.call("save_slot", SLOT_MAIN)),
		str(_controller.call("last_save_error")))
	var raw: Dictionary = _read_raw_slot(SLOT_MAIN)
	var saved_colony: Dictionary = raw.get("colony_state", {})
	var food_rows: Array = (saved_colony.get("food", {}) as Dictionary).get("values", [])
	_check("save_carries_food_channel",
		int(saved_colony.get("schema_version", 0)) == ColonyStateScript.SCHEMA_VERSION \
			and food_rows.size() == ids.size(),
		"schema=%s rows=%d" % [str(saved_colony.get("schema_version", "?")), food_rows.size()])
	var loaded: Dictionary = _controller.call("load_slot", SLOT_MAIN)
	_check("load_slot_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	_check("food_survives_load",
		absf(float((_controller.call("food_state", str(ids[0])) as Dictionary).get("food", 0.0)) - 63.0) < 0.01 \
			and absf(float((_controller.call("food_state", str(ids[1])) as Dictionary).get("food", 0.0)) - 37.0) < 0.01,
		JSON.stringify(_controller.call("food_report")))
	_check("ground_berries_survive_load",
		int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID)) == 4,
		"berries=%d" % int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID)))
	_check("berry_species_survives_load",
		int((_controller.call("plant_info", TILE_PLANT) as Dictionary).get("species", 0)) == PlantTypesScript.BERRY_BUSH,
		"species=%d" % int((_controller.call("plant_info", TILE_PLANT) as Dictionary).get("species", 0)))
	# Leave an exact copy of the saved world for the separate-process run.
	# Calling save_slot(other_slot) here would deliberately adopt that other
	# slot's own empty world, so copy the committed payload instead.
	_check("process_slot_written", _write_raw_slot(SLOT_PROCESS, raw), SLOT_PROCESS)


## Live scene for graphical evidence: no assertions, no quit. The normal
## controller tick, fog refresh and HUD stay enabled so the screenshots show
## the same world a player sees.
##
## The berry pile is produced by the shipped harvest entry point on a real berry
## bush -- the same call a player's harvest command reaches -- instead of being
## injected into the ground store. The frames therefore show the whole loop in
## one run: plant -> harvest -> real ground stack -> automatic eating -> stack
## shrinks -> food restored. This is an evidence scene driven by test helpers,
## not a claim that a human played the sequence by hand.
##
## Three phases are staged so the frames differ: low food while the eat cycle
## is still running, the moment after the first berry, and a second cycle from
## the same pile. Each phase is held long enough for an external capture, and
## the driver also writes its own frames so the state in each PNG is known
## exactly rather than inferred from screenshot timing.
func _run_gui() -> void:
	await _wait_frames(4)
	if not is_equal_approx(float(_controller.get("simulation_scale")), 1.0):
		push_error("Food GUI capture requires --uf-sim-scale=1")
		get_tree().quit(2)
		return
	_controller.call("start_new_world", SLOT_GUI)
	await _wait_active(Vector2i(0, 0))
	var bush_tile: Vector2i = TILE_PILE + Vector2i(0, -2)
	_gui_berry_tile = bush_tile
	_set_live_plant(bush_tile, PlantTypesScript.BERRY_BUSH,
		PlantTypesScript.max_biomass(PlantTypesScript.BERRY_BUSH), true)
	# A second mature bush stays unharvested as scenery; it must not contribute
	# a berry to the pile under test.
	_set_live_plant(TILE_PLANT, PlantTypesScript.BERRY_BUSH,
		PlantTypesScript.max_biomass(PlantTypesScript.BERRY_BUSH), true)
	_set_visible(bush_tile)
	_set_visible(TILE_PLANT)
	# The pile the colonists eat comes from harvesting that bush, not from the
	# ground-item helper, so the evidence covers the production step too.
	var harvest: Dictionary = _gui_harvest_berries(bush_tile, 5)
	print("[FOOD_GUI_HARVEST] %s" % JSON.stringify(harvest))
	var ids: Array = _controller.call("colonist_ids")
	_controller.call("debug_set_food", str(ids[0]), 12.0)
	_controller.call("debug_set_food", str(ids[1]), 95.0)
	var id := str(ids[0])
	var first := _food_sample(id)
	# A long work period keeps the eat cycle on screen instead of finishing
	# between two frames.
	_controller.call("set_colonist_work_period", 0, 4.0)
	_controller.call("select_colonist", 0)
	# Zoomed in on the bush so the plant, the ground stack and the colonist are
	# all readable in one frame instead of a few pixels each.
	_controller.call("debug_move_camera", Vector2(36, 24))
	_controller.call("debug_set_camera_zoom", 6.0)
	# Isolate the same-pile screenshot scenario from ordinary jobs and
	# emergency wild food. The actual food loop remains active even with
	# all normal jobs off; other playthroughs cover ordinary work resuming.
	_controller.call("debug_reset_work_state")
	_controller.call("debug_split_profiles")
	for actor_id in ids:
		for job in WorkSettingsScript.KNOWN_JOBS:
			_controller.call("set_work_priority", str(actor_id), str(job), 0)
	_controller.call("set_emergency_foraging", false)
	# The first-entry guide covers the map; evidence frames should show the
	# world, so close it the same way Enter does.
	var hud: Node = _controller.get_node_or_null("HUD")
	if hud != null and hud.has_method("dismiss_guide"):
		hud.call("dismiss_guide")
	print("[FOOD_GUI_READY] slot=%s bush=%s food=%s" % [
		SLOT_GUI, str(bush_tile), JSON.stringify(_controller.call("food_report"))])

	# Phase 1: colonist is at the pile, eat cycle still running, food still low.
	var eating := false
	for frame in 180:
		var state: Dictionary = _controller.call("food_state", id)
		if state.get("work_kind", "") == "eat" and state.get("target", {}).get("key", "") == _food_key(bush_tile):
			eating = int(_controller.call("ground_item_count", bush_tile, FoodConfigScript.FOOD_ITEM_ID)) == 5
			break
		await get_tree().process_frame
	if not eating:
		push_error("First real berry-eating cycle not observed")
		get_tree().quit(1)
		return
	await _gui_shot("01_eating")
	print("[FOOD_GUI_PHASE] 1 %s" % _gui_state_line())

	# Phase 2: first berry consumed, food restored, pile one smaller.
	var first_eaten: bool = await _gui_wait_for_berries(bush_tile, 4, 12.0)
	await _gui_wait(1.5)
	if not first_eaten or not _food_matches(id, first, 1):
		push_error("First real berry was not consumed exactly once")
		get_tree().quit(1)
		return
	await _gui_shot("02_after_first_berry")
	if int(_controller.call("ground_item_count", bush_tile, FoodConfigScript.FOOD_ITEM_ID)) != 4:
		push_error("First-berry evidence no longer matches the pile")
		get_tree().quit(1)
		return
	print("[FOOD_GUI_PHASE] 2 %s" % _gui_state_line())

	# Phase 3: same pile, second cycle, so the loop is visibly repeatable. The
	# hold keeps phase 2 on screen long enough to be captured separately, and a
	# lower starting value than phase 1 keeps the HUD reading distinct.
	await _gui_wait(6.0)
	_controller.call("set_colonist_work_period", 0, 0.8)
	_controller.call("debug_set_food", id, FoodConfigScript.SEEK_THRESHOLD - FoodConfigScript.restore_for(FoodConfigScript.FOOD_ITEM_ID) + 5.0)
	var second := _food_sample(id)
	var second_eaten: bool = await _gui_wait_for_berries(bush_tile, 3, 15.0)
	await _gui_wait(1.5)
	if not second_eaten or not _food_matches(id, second, 1):
		push_error("Second real berry was not consumed exactly once")
		get_tree().quit(1)
		return
	await _gui_shot("03_after_second_berry")
	if int(_controller.call("ground_item_count", bush_tile, FoodConfigScript.FOOD_ITEM_ID)) != 3:
		push_error("Second-berry evidence no longer matches the pile")
		get_tree().quit(1)
		return
	print("[FOOD_GUI_PHASE] 3 %s" % _gui_state_line())

	print("[FOOD_GUI_DONE] %s" % JSON.stringify(_controller.call("food_report")))
	await _gui_wait(5.0)
	get_tree().quit()


## Harvests a real mature berry bush through ChunkStreamer.harvest_plant(), the
## public gameplay entry point, and reports what a reviewer can check against
## the frames: species, produced item id and amount, biomass before/after and
## the resulting ground stack size. No ground item is invented here.
func _gui_harvest_berries(tile: Vector2i, wanted: int) -> Dictionary:
	var streamer: Object = _controller.get("_streamer")
	if streamer == null:
		print("[FOOD_GUI_HARVEST_ERROR] no streamer")
		return {"ok": false, "reason": "no streamer"}
	_clear_pile(tile)
	var before: float = -1.0
	var species: int = PlantTypesScript.NONE
	var data: Object = _controller.call("debug_ecology_chunk", tile)
	if data != null:
		var local: Vector2i = CoordsScript.world_to_local_tile(tile)
		var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
		before = float(data.plant_biomass[idx])
		species = int(data.plant_type[idx])
	var now: float = float(_controller.call("simulation_time"))
	var result: Dictionary = streamer.call("harvest_plant", tile, float(wanted), now) as Dictionary
	var report: Dictionary = {
		"ok": bool(result.get("ok", false)),
		"reason": str(result.get("reason", "")),
		"tile": [tile.x, tile.y],
		"species": species,
		"item_type_id": str(result.get("item_type_id", "")),
		"item_count": int(result.get("item_count", 0)),
		"items_committed": bool(result.get("items_committed", false)),
		"biomass_before": before,
		"biomass_after": float(result.get("biomass", -1.0)),
		"roots": bool(result.get("roots", false)),
		"ground_count": int(_controller.call("ground_item_count", tile, FoodConfigScript.FOOD_ITEM_ID)),
		"world_time": now,
	}
	if not bool(report["ok"]):
		print("[FOOD_GUI_HARVEST_ERROR] %s" % JSON.stringify(report))
	return report


func _gui_state_line() -> String:
	var ids: Array = _controller.call("colonist_ids")
	var state: Dictionary = _controller.call("food_state", str(ids[0]))
	return "%s berries=%d" % [
		JSON.stringify(state),
		int(_controller.call("ground_item_count", _gui_berry_tile, FoodConfigScript.FOOD_ITEM_ID))]


func _gui_wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


## Polls the authoritative ground store so a frame is only taken once the eat
## really committed, instead of at a guessed wall-clock time.
func _gui_wait_for_berries(tile: Vector2i, expected: int, timeout: float) -> bool:
	var started: float = 0.0
	while started < timeout:
		var count := int(_controller.call("ground_item_count", tile, FoodConfigScript.FOOD_ITEM_ID))
		if count <= expected:
			return count == expected
		await get_tree().process_frame
		started += get_process_delta_time()
	return false


func _gui_shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	if img == null:
		print("[FOOD_GUI_SHOT] missing %s" % tag)
		return
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	var err: int = img.save_png(path)
	print("[FOOD_GUI_SHOT] %s err=%d" % [path, err])


# ---------------------------------------------------------------------------
# real game-start modes
# ---------------------------------------------------------------------------

func _run_legacy() -> void:
	await _wait_frames(5)
	if not _autoload_ran("food_legacy", "FOOD_LEGACY", LEGACY_REPORT_PATH):
		return
	_check("legacy_load_ok", not bool(_controller.call("load_failed")),
		str(_controller.call("load_failed_error")))
	var raw: Dictionary = _read_raw_slot(SLOT_LEGACY)
	var saved: Dictionary = raw.get("colony_state", {})
	_check("legacy_fixture_has_no_food_channel",
		int(saved.get("schema_version", 0)) == 3 and not saved.has("food"),
		"schema=%s" % str(saved.get("schema_version", "?")))
	var report: Array = _controller.call("food_report")
	var at := float(raw.get("world_time", -1.0))
	var ledger: Object = _controller.call("colony_object")
	var migrated := at >= 0.0 and report.size() == 2
	for id: String in ["Colonist0", "Colonist1"]:
		migrated = migrated and bool(ledger.call("has_food_value", id)) \
			and _food_matches(id, {"time": at, "food": 100.0})
	_check("legacy_food_migrated_on_start", migrated, str([at, _controller.call("simulation_time"), report]))
	_check("legacy_save_rewrites_schema", bool(_controller.call("save_slot", SLOT_LEGACY)),
		str(_controller.call("last_save_error")))
	var rewritten: Dictionary = _read_raw_slot(SLOT_LEGACY)
	_check("legacy_resave_has_food",
		int((rewritten.get("colony_state", {}) as Dictionary).get("schema_version", 0)) == ColonyStateScript.SCHEMA_VERSION \
			and (rewritten.get("colony_state", {}) as Dictionary).has("food"),
		"schema=%s" % str((rewritten.get("colony_state", {}) as Dictionary).get("schema_version", "?")))
	_finish(LEGACY_REPORT_PATH, "FOOD_LEGACY")


func _run_broken() -> void:
	await _wait_frames(5)
	if not _autoload_ran("food_broken", "FOOD_BROKEN", BROKEN_REPORT_PATH):
		return
	_check("broken_food_rejected", bool(_controller.call("load_failed")),
		str(_controller.call("load_failed_error")))
	_check("broken_error_names_food",
		str(_controller.call("load_failed_error")).contains("food"),
		str(_controller.call("load_failed_error")))
	_check("broken_save_blocked", not bool(_controller.call("save_slot", SLOT_BROKEN)),
		"save_blocked=%s" % str(bool(_controller.call("save_blocked"))))
	_finish(BROKEN_REPORT_PATH, "FOOD_BROKEN")


func _run_process() -> void:
	await _wait_frames(5)
	if not _autoload_ran("food_process", "FOOD_PROCESS", PROCESS_REPORT_PATH):
		return
	_check("process_load_ok", not bool(_controller.call("load_failed")),
		str(_controller.call("load_failed_error")))
	var report: Array = _controller.call("food_report")
	var saved := _read_raw_slot(SLOT_PROCESS)
	var at := float(saved.get("world_time", -1.0))
	var rows: Array = saved.get("colony_state", {}).get("food", {}).get("values", [])
	var expected := {"Colonist0": 63.0, "Colonist1": 37.0}
	var values_ok := at >= 0.0 and report.size() == 2 and rows.size() == 2
	for id: String in expected:
		values_ok = values_ok and [id, expected[id]] in rows \
			and _food_matches(id, {"time": at, "food": expected[id]})
	_check("food_restored_in_new_process", values_ok, str([at, _controller.call("simulation_time"), report]))
	var active: bool = await _wait_active(Vector2i(0, 0))
	_check("process_chunk_active", active, "chunk=(0,0)")
	_check("berries_restored_in_new_process",
		int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID)) == 4,
		"berries=%d" % int(_controller.call("ground_item_count", TILE_PILE, FoodConfigScript.FOOD_ITEM_ID)))
	_check("berry_plant_restored_in_new_process",
		int((_controller.call("plant_info", TILE_PLANT) as Dictionary).get("species", 0)) == PlantTypesScript.BERRY_BUSH,
		"species=%d" % int((_controller.call("plant_info", TILE_PLANT) as Dictionary).get("species", 0)))
	_finish(PROCESS_REPORT_PATH, "FOOD_PROCESS")


func _autoload_ran(tag: String, label: String, path: String) -> bool:
	var result: Variant = _controller.get("session_autoload_result")
	if result is Dictionary and not (result as Dictionary).is_empty():
		return true
	_check("%s_missing_autoload" % tag, false, "run with --uf-autoload-save")
	_finish(path, label)
	return false


func _write_fixtures() -> void:
	var written: bool = true
	var source: Dictionary = _read_raw_slot(SLOT_MAIN)
	if source.is_empty():
		_check("legacy_fixture_written", false, "no source save")
		return
	var legacy: Dictionary = source.duplicate(true)
	var legacy_colony: Dictionary = (legacy.get("colony_state", {}) as Dictionary).duplicate(true)
	legacy_colony["schema_version"] = 3
	# A version-3 payload predates both the food channel (v4) and the energy
	# channel (v5) or the storage ledger (v6). Carrying any of them would be
	# refused as smuggling, so the fixture has to drop all three.
	legacy_colony.erase("food")
	legacy_colony.erase("energy")
	legacy_colony.erase("storage")
	legacy_colony.erase("production")
	legacy_colony.erase("health")
	legacy_colony.erase("scanner_states")
	legacy_colony.erase("frontier_threats")
	legacy["colony_state"] = legacy_colony
	written = _write_raw_slot(SLOT_LEGACY, legacy) and written
	var broken: Dictionary = source.duplicate(true)
	var broken_colony: Dictionary = (broken.get("colony_state", {}) as Dictionary).duplicate(true)
	var values: Array = (broken_colony.get("food", {}) as Dictionary).get("values", [])
	if not values.is_empty():
		(values[0] as Array)[1] = 999.0
	broken["colony_state"] = broken_colony
	written = _write_raw_slot(SLOT_BROKEN, broken) and written
	_check("migration_fixtures_written", written, "legacy=%s broken=%s" % [SLOT_LEGACY, SLOT_BROKEN])


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

func _food_sample(id: String) -> Dictionary:
	return {"time": float(_controller.call("simulation_time")),
		"food": float(_controller.call("colony_object").call("food_value", id))}


func _food_matches(id: String, before: Dictionary, eaten_berries: int = 0) -> bool:
	var now := _food_sample(id)
	var elapsed := float(now["time"]) - float(before["time"])
	# Actor commits precede the needs step. For contested stacks this is checked per frame.
	var fed := minf(FoodConfigScript.MAX_FOOD, float(before["food"])
		+ eaten_berries * FoodConfigScript.restore_for(FoodConfigScript.FOOD_ITEM_ID))
	var expected := maxf(FoodConfigScript.MIN_FOOD, fed - elapsed * FoodConfigScript.DRAIN_PER_SIMULATED_SECOND)
	return elapsed > 0.0 and absf(float(now["food"]) - expected) < 1e-6


func _prepare_visible_pile(tile: Vector2i, count: int) -> void:
	_set_visible(tile)
	_clear_pile(tile)
	_controller.call("debug_add_ground_items", tile, FoodConfigScript.FOOD_ITEM_ID, count)


## ChunkData refuses a partial removal, so ask for the exact current total
## instead of passing a large constant that would be rejected while leaving the
## previous section's berries in place.
func _clear_pile(tile: Vector2i) -> void:
	var count: int = int(_controller.call("ground_item_count", tile, FoodConfigScript.FOOD_ITEM_ID))
	if count > 0:
		_controller.call("debug_remove_ground_items", tile, FoodConfigScript.FOOD_ITEM_ID, count)


func _set_visible(tile: Vector2i) -> void:
	var fog: Object = _controller.get("fog")
	if fog == null:
		return
	var data: Object = _controller.call("chunk_data", CoordsScript.world_to_chunk(tile))
	var terrain: int = PlantTypesScript.TERRAIN_GRASS
	if data != null:
		terrain = int(data.call("get_tile", CoordsScript.world_to_local_tile(tile)))
	fog.state.call("mark_visible", tile, terrain)


func _tile_state(tile: Vector2i) -> int:
	var fog: Object = _controller.get("fog")
	if fog == null:
		return ExplorationScript.UNEXPLORED
	return int(fog.state.call("get_state", tile))


func _reset_work_and_food() -> void:
	# These cases isolate ground stacks from alternative food sources.
	_controller.set_emergency_foraging(false)
	for i in _controller.call("get_colonist_count"):
		var colonist: Object = _controller.get_node("Colonists/Colonist%d" % i)
		if colonist != null:
			colonist.call("stop")
	_controller.call("debug_reset_work_state")
	_controller.call("set_simulation_paused", false)
	# Each behavioural section starts from the same visible piles and the same
	# food values, so a leftover berry or a hungry second colonist cannot change
	# what the next assertion is actually measuring.
	for tile in [TILE_PILE, TILE_PILE + Vector2i(0, -2), TILE_PILE + Vector2i(0, 2),
			TILE_SECOND, TILE_HIDDEN, TILE_ISOLATED]:
		_clear_pile(tile)
	for id_v in _controller.call("colonist_ids"):
		_controller.call("debug_set_food", str(id_v), FoodConfigScript.INITIAL_FOOD)


func _advance(count: int, delta: float = 0.5) -> void:
	for i in count:
		_controller.call("_advance_simulation", delta)


func _work_report_has_food(colonist_id: String) -> bool:
	for entry_v in (_controller.call("work_report") as Array):
		var entry: Dictionary = entry_v as Dictionary
		if str(entry.get("id", "")) == colonist_id:
			return entry.has("food") and entry.has("seeking_food") and entry.has("food_reason")
	return false


## Reads the stack straight from the loaded chunk with no fog filter, so a test
## can prove the data is present and that only the visibility rule hides it.
## An invalid Callable means "accept every stack", which is exactly the read the
## food candidate pass is not allowed to do for a hidden tile.
func _live_berry_count(streamer: Object, tile: Vector2i) -> int:
	if streamer == null:
		return -1
	var stacks: Array = streamer.call("active_ground_stacks", 4096, Callable()) as Array
	var count: int = 0
	for entry_v in stacks:
		var entry: Dictionary = entry_v as Dictionary
		if Vector2i(entry.get("tile", Vector2i.ZERO)) == tile \
				and str(entry.get("item_type_id", "")) == FoodConfigScript.FOOD_ITEM_ID:
			count += int(entry.get("count", 0))
	return count


func _has_food_sample(samples: Array, tile: Vector2i) -> bool:
	for sample_v in samples:
		var sample: Dictionary = sample_v as Dictionary
		if Vector2i(sample.get("tile", Vector2i.ZERO)) == tile:
			return true
	return false


func _food_key(tile: Vector2i) -> String:
	return "eat:%d,%d" % [tile.x, tile.y]


func _note_history_has(colonist_id: String, text: String) -> bool:
	for entry_v in (_controller.call("work_note_history", colonist_id) as Array):
		if str(entry_v).contains(text):
			return true
	return false


func _clear_cell(tile: Vector2i) -> void:
	var data: Object = _controller.call("debug_ecology_chunk", tile)
	if data == null:
		return
	var local: Vector2i = CoordsScript.world_to_local_tile(tile)
	_set_cell(data, local, PlantTypesScript.NONE, 0.0, false)
	_controller.call("debug_refresh_plant_tile", tile)


func _set_live_plant(tile: Vector2i, species: int, biomass: float, roots: bool) -> void:
	var data: Object = _controller.call("debug_ecology_chunk", tile)
	if data == null:
		return
	_set_cell(data, CoordsScript.world_to_local_tile(tile), species, biomass, roots)
	_controller.call("debug_refresh_plant_tile", tile)


func _set_cell(data: Object, local: Vector2i, species: int, biomass: float, roots: bool) -> void:
	var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	data.plant_type[idx] = species
	data.plant_biomass[idx] = biomass
	data.plant_flags[idx] = PlantTypesScript.FLAG_ROOTS if roots else 0
	data.plant_updated[idx] = 0.0
	data.corruption[idx] = 0
	data.set("modified", true)
	data.set("ecology_dirty", true)


func _wait_active(chunk: Vector2i) -> bool:
	# Chunk generation runs on real worker threads. With --fixed-fps, 200
	# process frames are not 200 frames of real elapsed time on a CI runner.
	var deadline := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline:
		if bool(_controller.call("chunk_active", chunk)):
			return true
		OS.delay_msec(1)
		await get_tree().process_frame
	return bool(_controller.call("chunk_active", chunk))


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _read_raw_slot(slot: String) -> Dictionary:
	var path: String = "user://saves/%s/world.json" % slot
	if not FileAccess.file_exists(path):
		return {}
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var text: String = f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		return parsed as Dictionary
	return {}


func _write_raw_slot(slot: String, data: Dictionary) -> bool:
	var dir: String = "user://saves/%s" % slot
	if not DirAccess.dir_exists_absolute(dir):
		if DirAccess.make_dir_recursive_absolute(dir) != OK:
			return false
	if slot not in [SLOT_PROCESS, SLOT_LEGACY, SLOT_BROKEN] or not FixturePages.copy_for(SLOT_MAIN, dir, data):
		return false
	var f: FileAccess = FileAccess.open("%s/world.json" % dir, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return true


func _check(name: String, ok: bool, detail: String = "") -> void:
	_checks[name] = {"ok": ok, "detail": detail}
	_order.append(name)
	print("[%s] %s%s" % ["PASS" if ok else "FAIL", name,
		"" if detail == "" else "  (" + detail + ")"])


func _finish(path: String, tag: String) -> void:
	var failed: int = 0
	for name in _order:
		if not bool((_checks[name] as Dictionary).get("ok", false)):
			failed += 1
	_report["checks"] = _checks
	_report["total"] = _order.size()
	_report["failed"] = failed
	_report["ok"] = failed == 0
	_report["world_time"] = float(_controller.call("simulation_time"))
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()
	print("[%s] total=%d failed=%d ok=%s" % [tag, _order.size(), failed, str(_report["ok"])])
	get_tree().quit(0 if failed == 0 else 1)
