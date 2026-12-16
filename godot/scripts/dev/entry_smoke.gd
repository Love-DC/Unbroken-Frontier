extends Node

## Issue #77 real-entry GUI smoke.
##
## The other GUI suites launch `res://scenes/dev/production_test.tscn`
## explicitly, so they prove the production UI but not that the game a player
## actually starts still reaches it. This node is registered as an autoload so
## the project boots through its own main scene (main menu -> colony world);
## with `--uf-entry-smoke` it walks that path once and quits.
##
## Without the flag it frees itself in `_ready()`, so normal play keeps exactly
## the same node tree it had before this file existed.
##
## Shape, not a framework: one menu click, one real Architect build, one real
## context-menu order, and the existing hauling job carrying the plank into a
## crate. The crate itself is placed through the controller's building API so
## the smoke stays short; everything it then asserts (build, order, fetch,
## recipe, haul) runs through the game's own jobs.

const Text = preload("res://scripts/ui/player_text.gd")
const ArchitectInput = preload("res://scripts/dev/architect_input.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const FoodConfigScript = preload("res://scripts/world/food_config.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")

const COLONY_SCENE: String = "res://scenes/game/colony_world.tscn"
const CARRIER: String = "Colonist0"
const SECOND: String = "Colonist1"
const SHOT_ZOOM: float = 5.0
## The pile is exactly the workshop bill, so the build cannot end with spare
## logs in a hauler's hands (a backlog would be deposited into the crate and pay
## for extra planks).
const CRATE_LOGS: int = 2
const WORK_PERIOD: float = 0.12
const FIRST_MEAL_JOB_ALLOWANCE_SECONDS: float = 3.0 * 3600.0
const FIRST_MEAL_WALL_HEADROOM: float = 1.25
const FIRST_MEAL_FIRST_SAMPLE_MS: int = 10000
const FIRST_MEAL_HEARTBEAT_MS: int = 60000

## Same origin table the dev GUI suite uses: world generation decides which
## tiles are buildable, so a fixed coordinate would depend on the seed.
const WORKSHOP_ORIGINS: Array[Vector2i] = [
	Vector2i(8, 6), Vector2i(10, 6), Vector2i(6, 8), Vector2i(4, 6),
	Vector2i(10, 10), Vector2i(6, 4), Vector2i(12, 10), Vector2i(4, 10)]

var _controller: Node = null
var _shot_prefix: String = ""
var _first_meal: bool = false
var _first_meal_keep_open: bool = false
var _report: Dictionary = {"checks": {}, "ok": false}


func _ready() -> void:
	var enabled: bool = false
	var load_existing: bool = false
	for arg in OS.get_cmdline_user_args():
		var text: String = str(arg)
		if text == "--uf-entry-smoke" or text == "--uf-entry-load-smoke":
			enabled = true
			load_existing = text == "--uf-entry-load-smoke"
		elif text == "--uf-real-first-meal":
			enabled = true
			_first_meal = true
		elif text == "--uf-first-meal-keep-open":
			_first_meal_keep_open = true
		elif text.begins_with("--uf-entry-shot-prefix="):
			_shot_prefix = text.trim_prefix("--uf-entry-shot-prefix=")
	if not enabled:
		queue_free()
		return
	if _first_meal and not _accept_first_meal_profile():
		_check("first_meal_window_and_isolated_profile_required", false)
		call_deferred("_finish")
		return
	if load_existing and not _first_meal:
		call_deferred("_run_load")
	else:
		call_deferred("_run")


func _run() -> void:
	await _wait_frames(5)
	print("[ENTRY_WINDOW] screen=%s window=%s viewport=%s" % [
		str(DisplayServer.screen_get_size()),
		str(DisplayServer.window_get_size()),
		str(get_viewport().get_visible_rect().size)])
	var menu: Node = get_tree().current_scene
	_check("entry_project_boots_into_the_main_menu",
		menu != null and menu.name == "MainMenu",
		str(menu.name) if menu != null else "no scene")
	if menu == null or menu.name != "MainMenu":
		await _finish()
		return
	var game_path: String = str(menu.call("get_game_scene_path"))
	_check("entry_menu_starts_the_colony_world", game_path == COLONY_SCENE, game_path)
	var button: Button = menu.get_node_or_null("%NewGameButton") as Button
	_check("entry_new_game_button_is_visible",
		button != null and button.is_visible_in_tree(), str(button))
	await _shot("01_main_menu")
	if button == null:
		await _finish()
		return
	# A real click on the real button, so the menu's own handler and the scene
	# loader are what change the scene.
	await _click_at(button.get_global_rect().get_center())
	var arrived: bool = await _wait_until(func() -> bool:
		var scene: Node = get_tree().current_scene
		return scene != null and scene.name == "ColonyWorld", 900)
	_check("entry_new_game_enters_the_colony_world", arrived,
		str(get_tree().current_scene.name) if get_tree().current_scene != null else "no scene")
	if not arrived:
		await _finish()
		return
	_controller = get_tree().current_scene
	var ready_ok: bool = await _wait_until(func() -> bool:
		return _controller.call("colony_object") != null, 600)
	_check("entry_colony_session_is_live", ready_ok, "colony_object")
	if not ready_ok:
		await _finish()
		return
	await _wait_frames(60)
	if _first_meal:
		await _observe_first_meal()
		return
	var colony: Object = _controller.call("colony_object")
	_check("entry_world_has_colonists",
		(_controller.call("colonist_ids") as Array).size() >= 1,
		"colonists=%d" % (_controller.call("colonist_ids") as Array).size())
	for index in 2:
		_controller.call("set_colonist_work_period", index, WORK_PERIOD)
	# A real new game puts everyone into one shared work identity, so both
	# colonists would answer the same order. The smoke edits the roster the way
	# the work panel does: park the helper on its own idle identity, so exactly
	# one worker drives the order and "one plank" is a fact, not a race.
	var idle: Dictionary = _controller.call("create_work_profile", "entry-smoke-idle")
	var parked: bool = false
	if bool(idle.get("ok", false)):
		parked = bool((_controller.call("assign_work_profile", [SECOND],
			str(idle.get("id", ""))) as Dictionary).get("ok", false))
	_check("entry_helper_parked_on_idle_identity", parked, JSON.stringify(idle))
	# A quiet colony: no felling or mining while the order is observed, so the
	# unit count belongs to this smoke and not to unrelated jobs.
	_set_priority(CARRIER, WorkSettingsScript.JOB_CHOPPING, 0)
	_set_priority(CARRIER, WorkSettingsScript.JOB_MINING, 0)
	_set_priority(CARRIER, WorkSettingsScript.JOB_RESEARCH, 0)
	var units_before: int = int((_totals())["total"]) + int(_plank_total())
	var planks_before: int = int(_plank_total())
	_check("entry_world_starts_without_planks", planks_before == 0,
		"planks=%d" % planks_before)
	await _shot("02_colony_world_from_menu")
	var hud: Object = _controller.get_node_or_null("HUD") as Object
	_check("entry_hud_is_present", hud != null, str(hud))
	if hud == null:
		await _finish()
		return
	var guide_key: String = str(hud.get("guide_key"))
	_check("entry_guide_uses_the_active_save_slot", guide_key == "default",
		"guide_key=%s session_slot=%s" % [guide_key, str(_controller.call("session_slot"))])
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	_check("entry_guide_dismissal_is_persisted_for_the_slot",
		bool(hud.call("guide_marked_seen")), "guide_key=%s" % guide_key)
	_check("entry_guide_is_hidden_after_dismissal",
		not bool(hud.call("guide_visible")))
	# 1) Build the workshop through the real Build button, Architect menu,
	#    keyboard row choice and a world click.
	var build_rect: Rect2 = hud.call("management_button_rect", "build")
	_check("entry_build_button_visible",
		build_rect.size.x > 0.0 and build_rect.size.y > 0.0, str(build_rect))
	await _click_at(build_rect.get_center())
	var status: Dictionary = _controller.call("architect_status")
	_check("entry_architect_opened_by_click", bool(status.get("active", false)), str(status))
	var type_index: int = await ArchitectInput.find_row(_controller, BuildingTypesScript.TYPE_WOOD_WORKSHOP, _press_key)
	_check("entry_workshop_row_is_in_the_menu", type_index >= 0, str(status))
	if type_index < 0:
		await _finish()
		return
	await ArchitectInput.choose(_controller, type_index, _press_key)
	status = _controller.call("architect_status")
	_check("entry_workshop_selected_by_key",
		str(status.get("type_id", "")) == BuildingTypesScript.TYPE_WOOD_WORKSHOP, str(status))
	var origin: Vector2i = _pick_workshop_origin()
	await _click_world_tile(origin)
	var workshop: String = ""
	for candidate_v in (_controller.call("building_ids") as Array):
		var candidate: String = str(candidate_v)
		if str((_controller.call("building_record", candidate) as Dictionary).get("type", "")) \
				== BuildingTypesScript.TYPE_WOOD_WORKSHOP:
			workshop = candidate
			break
	_check("entry_workshop_blueprint_placed", workshop != ""
			and str(_controller.call("building_state_of", workshop)) == "blueprint", workshop)
	await _focus(origin)
	await _shot("03_workshop_blueprint_placed")
	await _press_key(KEY_B)
	_check("entry_architect_closed_by_key",
		not bool((_controller.call("architect_status") as Dictionary).get("active", false)))
	if workshop == "":
		await _finish()
		return
	# 2) Existing hauling + construction finish the site.
	var bill: int = int(BuildingTypesScript.build_materials(
		BuildingTypesScript.TYPE_WOOD_WORKSHOP).get(ItemTypesScript.ID_WOOD_LOG, 0))
	var pile: Vector2i = _seed_tile_near(_origin_tile(workshop))
	_check("entry_material_pile_seeded",
		bool((await _seed(pile, bill)).get("ok", false)), "%s logs=%d" % [str(pile), bill])
	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_CONSTRUCTION, 1)
	var completed: bool = await _wait_until(func() -> bool:
		return bool(_controller.call("is_building_complete", workshop)), 7200)
	_check("entry_workshop_completed_by_real_work", completed,
		"state=%s" % str(_controller.call("building_state_of", workshop)))
	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 0)
	# A hauler may finish the build with a load already in its hands. Empty them
	# before the order starts, otherwise that backlog would be deposited into the
	# crate and pay for extra planks nobody ordered.
	var hands_free: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) == 0, 1800)
	_check("entry_worker_hands_free_before_the_order", hands_free,
		"carried=%d" % int(_controller.call("carried_count_of", CARRIER)))
	await _focus(origin)
	await _shot("04_workshop_completed")
	# 3) A crate for the output. This one is a fixture so the smoke stays short;
	#    the haul that puts the plank into it is the real job.
	var storage: String = _place_crate_near(_origin_tile(workshop))
	_check("entry_output_crate_placed", storage != "", storage)
	if storage == "":
		await _finish()
		return
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, CRATE_LOGS)
	# 4) Order on through the workshop's own right-click context menu.
	await _click_world_tile(_origin_tile(workshop), MOUSE_BUTTON_RIGHT)
	await _wait_frames(2)
	var actions: Array = hud.call("context_menu_actions")
	var toggle_index: int = -1
	for i in actions.size():
		if str((actions[i] as Dictionary).get("id", "")) == "production_1":
			toggle_index = i
			break
	_check("entry_production_action_offered", toggle_index >= 0, JSON.stringify(actions))
	if toggle_index < 0:
		await _finish()
		return
	await _shot("05_production_context_menu")
	await _click_at((hud.call("context_menu_row_rect", toggle_index) as Rect2).get_center())
	_check("entry_order_started_by_context_menu",
		bool(colony.call("production_enabled", workshop)))
	_controller.call("select_colonist", 0)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	# 5) Fetch, craft, observe the plank on the ground.
	var carried: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) == 1, 5400)
	_check("entry_worker_fetched_log_for_the_order", carried,
		"carried=%d" % int(_controller.call("carried_count_of", CARRIER)))
	await _focus(_interact_tile(workshop))
	await _shot("06_worker_carrying_log")
	# There is enough for a second plank. The finite order must stop on its own.
	var produced: bool = await _wait_until(func() -> bool:
		return int(_ground_planks()) >= 1, 5400)
	_check("entry_plank_produced_by_the_workshop", produced,
		"ground_planks=%d" % int(_ground_planks()))
	# The item layer repaints on its own timer; wait until the plank is actually
	# drawn so the screenshot and this check describe the same frame as the data.
	var painted: bool = false
	var item_layer: Object = _controller.get_node_or_null("ItemLayer") as Object
	for attempt in 90:
		await get_tree().process_frame
		if item_layer == null:
			break
		for tile_v in (item_layer.call("drawn_tiles") as Array):
			if (item_layer.call("items_at", tile_v) as Array).has(ItemTypesScript.ID_WOOD_PLANK):
				painted = true
				break
		if painted:
			break
	_check("entry_plank_is_drawn_on_the_map", painted,
		str(item_layer.call("drawn_count")) if item_layer != null else "no layer")
	var hud_sites: String = str(hud.call("_sites_text"))
	_check("entry_production_visible_in_the_hud",
		hud_sites.contains(tr("PRODUCTION")) and hud_sites.contains(
			"%s  #%s  " % [Text.building_name(BuildingTypesScript.TYPE_WOOD_WORKSHOP),
				workshop.trim_prefix("building:")]),
		hud_sites.replace("\n", " | "))
	# The HUD repaints on its own timer; force one repaint so the screenshot and
	# the numbers above describe the same frame.
	if hud.has_method("refresh_now"):
		hud.call("refresh_now")
	await _wait_frames(4)
	await _focus(origin)
	await _shot("07_plank_on_the_ground")
	# 6) The existing hauling job carries it into the crate.
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 0)
	_check("entry_batch_stopped_with_spare_log",
		not bool(colony.call("production_enabled", workshop))
		and int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)) == 1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
	var stored: bool = await _wait_until(func() -> bool:
		return int(colony.call("storage_total", storage,
			ItemTypesScript.ID_WOOD_PLANK)) >= 1, 7200)
	_check("entry_plank_enters_existing_storage", stored,
		"stored=%d" % int(colony.call("storage_total", storage,
			ItemTypesScript.ID_WOOD_PLANK)))
	if hud.has_method("refresh_now"):
		hud.call("refresh_now")
	await _wait_frames(4)
	await _focus(_interact_tile(storage))
	await _shot("08_plank_in_storage")
	var totals: Dictionary = _totals()
	# The pile paid the workshop bill and the crate was seeded by the fixture;
	# one log became one plank, so the unit count is unchanged.
	var expected_units: int = units_before + bill - bill + CRATE_LOGS
	_check("entry_units_conserved",
		int(totals["total"]) + int(_plank_total()) == expected_units,
		"%s planks=%d expected=%d" % [JSON.stringify(totals), int(_plank_total()),
			expected_units])
	_check("entry_exactly_one_plank", int(_plank_total()) == planks_before + 1,
		"planks=%d before=%d" % [int(_plank_total()), planks_before])
	var save_result: Dictionary = _controller.call("player_save") as Dictionary
	_check("entry_save_commits_the_colony", bool(save_result.get("ok", false)),
		JSON.stringify(save_result))
	await _finish()


## Do not start on a player's normal save directory or accept debug-speed shortcuts.
func _accept_first_meal_profile() -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	for arg in OS.get_cmdline_user_args():
		if arg not in ["--uf-real-first-meal", "--uf-first-meal-keep-open"] \
				and not arg.begins_with("--uf-entry-shot-prefix="):
			return false
	var root := OS.get_environment("UF_REAL_FIRST_MEAL_ROOT").replace("\\", "/").simplify_path()
	if not root.is_absolute_path() or not root.get_file().begins_with("uf-real-first-meal-"):
		return false
	var profile_var := "APPDATA" if OS.get_name() == "Windows" else "XDG_DATA_HOME"
	var profile := OS.get_environment(profile_var).replace("\\", "/").simplify_path()
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path()
	return profile == root and actual.begins_with(root + "/") \
		and not FileAccess.file_exists("user://saves/default/world.json")


## No injected food, hunger, workers, priorities or clock advancement.
## Use the live speed button and read the existing food report without dispatching jobs.
func _observe_first_meal() -> void:
	var hud := _controller.get_node_or_null("HUD")
	if hud != null and bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	# Revealing the time panel queues a container layout. A visible control can
	# still have its old hit rectangle until the layout has rendered.
	await _wait_frames(3)
	await RenderingServer.frame_post_draw
	var speed_rect := Rect2()
	if hud != null:
		speed_rect = hud.call("time_control_button_rect", "3x")
	var initial: Array = _controller.call("food_report")
	var normal := initial.size() == 2
	var food_last := {}
	for row in initial:
		var id := str(row.get("id", ""))
		var amount := float(row.get("food", 0.0))
		normal = normal and not id.is_empty() and amount > 99.0 and amount <= 100.0
		food_last[id] = amount
	_check("first_meal_normal_new_colony", normal and food_last.size() == 2, JSON.stringify(initial))
	var visible := speed_rect.has_area() and get_viewport().get_visible_rect().has_point(speed_rect.get_center())
	_check("first_meal_player_speed_control", visible, str(speed_rect))
	if not normal or not visible or food_last.size() != 2:
		await _finish()
		return
	await _shot("first_meal_before_speed")
	await _click_at(speed_rect.get_center())
	var speed: float = float(_controller.call("player_simulation_speed"))
	var preset_ok := is_equal_approx(speed, 3.0)
	_check("first_meal_player_speed_applied", preset_ok, str(speed))
	await _shot("first_meal_after_speed")
	if not preset_ok:
		await _finish()
		return

	var start: float = float(_controller.call("simulation_time"))
	var started_ms := Time.get_ticks_msec()
	# Normal hunger drains in simulation seconds, and the real player preset
	# advances three simulation seconds per wall second at healthy frame rates.
	# Budget enough time to reach the actual seek threshold, then finish a job.
	var seek_seconds := ((FoodConfigScript.INITIAL_FOOD - FoodConfigScript.SEEK_THRESHOLD)
		/ FoodConfigScript.DRAIN_PER_SIMULATED_SECOND)
	var sim_limit := seek_seconds + FIRST_MEAL_JOB_ALLOWANCE_SECONDS
	var budget_ms := ceili(sim_limit / speed * FIRST_MEAL_WALL_HEADROOM * 1000.0)
	var until_real := started_ms + budget_ms
	var next_sample := started_ms + FIRST_MEAL_FIRST_SAMPLE_MS
	var elapsed := 0.0
	print("[FIRST_MEAL_BUDGET] seek_sim_seconds=%.1f sim_limit_seconds=%.1f wall_limit_seconds=%.1f speed=%.1f" % [
		seek_seconds, sim_limit, float(budget_ms) / 1000.0, speed])
	var sought := {}
	var meals := {}
	var saw_forage := false
	var latest := initial
	while Time.get_ticks_msec() < until_real and meals.size() < food_last.size():
		await get_tree().create_timer(0.25).timeout
		elapsed = float(_controller.call("simulation_time")) - start
		latest = _controller.call("food_report")
		for row in latest:
			var id := str(row.get("id", ""))
			if not food_last.has(id):
				continue
			var amount := float(row.get("food", 0.0))
			if bool(row.get("seeking", false)):
				sought[id] = true
			if str(row.get("work_kind", "")) == "emergency_forage":
				saw_forage = true
			if sought.has(id) and amount > float(food_last[id]) + 10.0 and not meals.has(id):
				meals[id] = {"elapsed_sim_seconds": elapsed, "food_after": amount}
			food_last[id] = amount
		var now := Time.get_ticks_msec()
		if now >= next_sample:
			print("[FIRST_MEAL_PROGRESS] wall_seconds=%.1f sim_seconds=%.1f colonists=%s" % [
				float(now - started_ms) / 1000.0, elapsed, JSON.stringify(latest)])
			next_sample = now + FIRST_MEAL_HEARTBEAT_MS
		if elapsed >= sim_limit:
			break
	var colony: Object = _controller.call("colony_object")
	var alive := colony != null
	if colony != null:
		for id in food_last:
			alive = alive and bool(colony.call("is_alive", id))
	_check("first_meal_both_colonists_seek", sought.size() == 2, JSON.stringify(sought))
	_check("first_meal_both_colonists_eat_without_orders", meals.size() == 2 and alive,
		JSON.stringify({"meals": meals, "emergency_foraging_observed": saw_forage, "last": latest,
			"elapsed_sim_seconds": elapsed, "elapsed_wall_seconds": float(Time.get_ticks_msec() - started_ms) / 1000.0,
			"seek_sim_seconds": seek_seconds}))
	await _shot("first_meal_result")
	if _first_meal_keep_open and _all_checks_ok():
		# Stop the clock using the same player-facing control without reloading
		# or tampering with inventory. The operator keeps this exact colony.
		var pause_button := hud.find_child("PauseButton", true, false) as Button
		var paused := bool(_controller.call("is_simulation_paused"))
		if not paused and pause_button != null and pause_button.is_visible_in_tree():
			await _click_at(pause_button.get_global_rect().get_center())
		_check("first_meal_continuation_is_paused", bool(_controller.call("is_simulation_paused")))
		if _all_checks_ok():
			var count := _passed_count()
			RegressionResultScript.finish(count, count, 0, true)
			print("[FIRST_MEAL_CONTINUE] paused=true same_colony=true")
			queue_free()
			return
	await _finish()


## Second-process acceptance: the same default menu path must discover and
## restore the save made by _run(), including the workshop and its stored plank.
func _run_load() -> void:
	await _wait_frames(5)
	var menu: Node = get_tree().current_scene
	_check("entry_load_boots_into_the_main_menu",
		menu != null and menu.name == "MainMenu",
		str(menu.name) if menu != null else "no scene")
	if menu == null or menu.name != "MainMenu":
		await _finish()
		return
	var button: Button = menu.get_node_or_null("%NewGameButton") as Button
	_check("entry_load_menu_button_is_visible",
		button != null and button.is_visible_in_tree(), str(button))
	if button == null:
		await _finish()
		return
	await _click_at(button.get_global_rect().get_center())
	var arrived: bool = await _wait_until(func() -> bool:
		var scene: Node = get_tree().current_scene
		return scene != null and scene.name == "ColonyWorld", 900)
	_check("entry_load_enters_the_colony_world", arrived,
		str(get_tree().current_scene.name) if get_tree().current_scene != null else "no scene")
	if not arrived:
		await _finish()
		return
	_controller = get_tree().current_scene
	await _wait_frames(60)
	var loaded: Variant = _controller.get("session_autoload_result")
	var autoload_ok: bool = loaded is Dictionary and bool((loaded as Dictionary).get("ok", false))
	_check("entry_load_autoloads_the_saved_slot", autoload_ok,
		JSON.stringify(loaded) if loaded is Dictionary else str(loaded))
	if not autoload_ok:
		await _finish()
		return
	var hud: Object = _controller.get_node_or_null("HUD") as Object
	_check("entry_load_hud_is_present", hud != null, str(hud))
	if hud != null:
		_check("entry_load_guide_uses_the_restored_save_slot",
			str(hud.get("guide_key")) == "default",
			"guide_key=%s" % str(hud.get("guide_key")))
		_check("entry_load_keeps_dismissed_guide_hidden",
			not bool(hud.call("guide_visible")) and bool(hud.call("guide_marked_seen")),
			"visible=%s seen=%s" % [
				str(bool(hud.call("guide_visible"))),
				str(bool(hud.call("guide_marked_seen")))])
	var workshop_found: bool = false
	var workshop_complete: bool = false
	var storage_found: bool = false
	for id_v in (_controller.call("building_ids") as Array):
		var id: String = str(id_v)
		var record: Dictionary = _controller.call("building_record", id) as Dictionary
		var type_id: String = str(record.get("type", ""))
		if type_id == BuildingTypesScript.TYPE_WOOD_WORKSHOP:
			workshop_found = true
			workshop_complete = bool(_controller.call("is_building_complete", id))
		elif type_id == BuildingTypesScript.TYPE_WOOD_STORAGE:
			storage_found = true
	_check("entry_load_restores_completed_workshop",
		workshop_found and workshop_complete,
		"found=%s complete=%s" % [str(workshop_found), str(workshop_complete)])
	_check("entry_load_restores_wood_storage", storage_found, str(_controller.call("building_ids")))
	var colony: Object = _controller.call("colony_object")
	var stored_planks: int = int(colony.call("storage_total_all", ItemTypesScript.ID_WOOD_PLANK))
	_check("entry_load_restores_produced_plank_in_storage", stored_planks == 1,
		"stored_planks=%d" % stored_planks)
	var restored_time: float = float((loaded as Dictionary).get("world_time", 0.0))
	_check("entry_load_restores_world_time", restored_time > 0.0,
		"world_time=%.6f" % restored_time)
	await _shot("09_saved_colony_after_new_process_load")
	await _finish()


# --------------------------------------------------------------------- steps

func _pick_workshop_origin() -> Vector2i:
	var colony: Object = _controller.call("colony_object")
	for origin in WORKSHOP_ORIGINS:
		var gate: Dictionary = colony.call("can_place",
			BuildingTypesScript.TYPE_WOOD_WORKSHOP, origin)
		if bool(gate.get("ok", false)):
			return origin
	return WORKSHOP_ORIGINS[0]


func _place_crate_near(origin: Vector2i) -> String:
	for offset in [Vector2i(2, 0), Vector2i(3, 0), Vector2i(-3, 0), Vector2i(-2, 0),
			Vector2i(2, 1), Vector2i(-3, 1), Vector2i(2, -1), Vector2i(3, 1)]:
		var tile: Vector2i = origin + offset
		if not bool(_controller.call("is_tile_walkable", tile + Vector2i(0, 1))):
			continue
		var placed: Dictionary = _controller.call("place_building",
			BuildingTypesScript.TYPE_WOOD_STORAGE, tile)
		if bool(placed.get("ok", false)):
			return str(placed.get("id", ""))
	return ""


# ------------------------------------------------------------------- helpers

func _finish() -> void:
	await _wait_frames(60)
	var total: int = (_report["checks"] as Dictionary).size()
	var passed: int = _passed_count()
	_report["ok"] = _all_checks_ok()
	var code: int = RegressionResultScript.finish(total, passed, total - passed,
		bool(_report["ok"]))
	get_tree().quit(code)


func _check(name: String, ok: bool, detail: String = "") -> void:
	(_report["checks"] as Dictionary)[name] = {"ok": ok, "detail": detail}
	if ok:
		print("[PASS] %s %s" % [name, detail])
	else:
		print("[FAIL] %s %s" % [name, detail])


func _passed_count() -> int:
	var passed: int = 0
	for key in (_report["checks"] as Dictionary).keys():
		if bool(((_report["checks"] as Dictionary)[key] as Dictionary).get("ok", false)):
			passed += 1
	return passed


func _all_checks_ok() -> bool:
	for key in (_report["checks"] as Dictionary).keys():
		if not bool(((_report["checks"] as Dictionary)[key] as Dictionary).get("ok", false)):
			return false
	return true


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 600) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false


func _set_priority(colonist_id: String, job: String, value: int) -> void:
	_controller.call("set_work_priority", colonist_id, job, value)


func _interact_tile(building_id: String) -> Vector2i:
	return _controller.call("colony_object").call("building_interact_tile", building_id)


func _origin_tile(building_id: String) -> Vector2i:
	var record: Dictionary = _controller.call("building_record", building_id)
	return Vector2i(int(record.get("x", 0)), int(record.get("y", 0)))


func _seed(tile: Vector2i, count: int) -> Dictionary:
	var result: Dictionary = {}
	for attempt in 60:
		result = _controller.call("debug_add_ground_items", tile,
			ItemTypesScript.ID_WOOD_LOG, count) as Dictionary
		if bool(result.get("ok", false)):
			return result
		await get_tree().process_frame
	return result


## A standable tile close to the site, for the test's material pile: a fixed
## offset would sometimes land in a cliff or inside the footprint.
func _seed_tile_near(origin: Vector2i) -> Vector2i:
	for radius in range(1, 5):
		for offset in [Vector2i(0, radius), Vector2i(radius, 0), Vector2i(-radius, 0),
				Vector2i(0, -radius), Vector2i(radius, radius), Vector2i(-radius, radius),
				Vector2i(radius, -radius), Vector2i(-radius, -radius)]:
			var tile: Vector2i = origin + offset
			if bool(_controller.call("is_tile_walkable", tile)):
				return tile
	return origin


func _ground_planks() -> int:
	return int(_ground_total(ItemTypesScript.ID_WOOD_PLANK))


func _plank_total() -> int:
	var colony: Object = _controller.call("colony_object")
	return int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)) \
		+ int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_PLANK)) \
		+ int(colony.call("storage_total_all", ItemTypesScript.ID_WOOD_PLANK))


func _totals() -> Dictionary:
	var colony: Object = _controller.call("colony_object")
	var ground: int = _ground_total(ItemTypesScript.ID_WOOD_LOG)
	var carried: int = int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_LOG))
	var stored: int = int(colony.call("storage_total_all", ItemTypesScript.ID_WOOD_LOG))
	var delivered: int = 0
	for id_v in (_controller.call("building_ids") as Array):
		var building_id: String = str(id_v)
		var row: Dictionary = colony.call("delivered_of", building_id) as Dictionary
		if str(_controller.call("building_state_of", building_id)) == "blueprint":
			delivered += int(row.get(ItemTypesScript.ID_WOOD_LOG, 0))
	return {"ground": ground, "carried": carried, "stored": stored,
		"delivered": delivered, "total": ground + carried + stored + delivered}


func _ground_total(item: String) -> int:
	var streamer: Object = _controller.get_node_or_null("ChunkStreamer") as Object
	if streamer == null or not streamer.has_method("active_ground_stacks"):
		return 0
	var total: int = 0
	for stack_v in (streamer.call("active_ground_stacks", 4096) as Array):
		var stack: Dictionary = stack_v as Dictionary
		if str(stack.get("item_type_id", "")) == item:
			total += int(stack.get("count", 0))
	return total


func _world_to_screen(tile: Vector2i) -> Vector2:
	var world: Vector2 = ExplorationScript.tile_center_world(tile)
	return get_viewport().get_canvas_transform() * world


func _click_at(point: Vector2) -> void:
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	get_viewport().push_input(motion, true)
	await get_tree().process_frame
	for pressed in [true, false]:
		var event: InputEventMouseButton = InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = bool(pressed)
		if pressed:
			event.button_mask = MOUSE_BUTTON_MASK_LEFT
		get_viewport().push_input(event, true)
		await get_tree().process_frame


func _click_world_tile(tile: Vector2i, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var point: Vector2 = _world_to_screen(tile)
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	get_viewport().push_input(motion, true)
	await get_tree().process_frame
	for pressed in [true, false]:
		var event: InputEventMouseButton = InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = button
		event.pressed = bool(pressed)
		if pressed:
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT \
				else MOUSE_BUTTON_MASK_RIGHT
		get_viewport().push_input(event, true)
		await get_tree().process_frame


func _press_key(keycode: int) -> void:
	var down: InputEventKey = InputEventKey.new()
	down.keycode = keycode
	down.physical_keycode = keycode
	down.pressed = true
	Input.parse_input_event(down)
	await get_tree().process_frame
	var up: InputEventKey = InputEventKey.new()
	up.keycode = keycode
	up.physical_keycode = keycode
	up.pressed = false
	Input.parse_input_event(up)
	await get_tree().process_frame


func _focus(tile: Vector2i) -> void:
	_controller.call("clear_architect_cursor")
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(tile))
	_controller.call("debug_set_camera_zoom", SHOT_ZOOM)


func _shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	var err: int = img.save_png(path)
	_check("entry_shot_%s" % tag, err == OK, path)

