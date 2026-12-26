extends Node

## MVP-03 phase 3 driver: the player-facing HUD, its wording, and the guide.
##
## Modes (pass with `-- --uf-hud-mode=`):
##   full     in-scene suite: player scene wiring, no diagnostics, colonist card,
##            build sites, guide/help, wording table, screenshots
##   (default is full)
##
## Two things are asserted here that a screenshot cannot show: that the official
## entry scene binds the player HUD and not the developer panel, and that no
## developer marker appears anywhere in the text a player can read.

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const ResearchTreeScript = preload("res://scripts/world/research_tree.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")
const LocaleScript = preload("res://scripts/ui/player_locale.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")
const ActiveContentScript = preload("res://scripts/rules/active_content.gd")
const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")

const SLOT: String = "mvp03c_hud"
const PLAYER_SCENE: String = "res://scenes/game/colony_world.tscn"
const WALL_SITE: Vector2i = Vector2i(6, 6)
const GROUND_TILE: Vector2i = Vector2i(9, 9)
const CARRIER: String = "Colonist0"

## Deterministic behaviour probes use identical wall-frame deltas at each speed.
const PROBE_SLOT: String = "ux02b_speed_behavior"
const PROBE_FRAMES: int = 80
const PROBE_FRAME_DELTA: float = 0.05
const PROBE_WORK_PERIOD: float = 1.0
const PROBE_ORE: Vector2i = Vector2i(9, 4)
const PROBE_WORKER_TILE: Vector2i = Vector2i(8, 4)
const PROBE_PLANT: Vector2i = Vector2i(7, 5)
const PROBE_MOVE_COLONIST: int = 1
const PROBE_WORK_COLONIST: int = 0

var _controller: Node = null
var _hud: Object = null
var _mode: String = "full"
var _shot_prefix: String = ""
var _requested_window_size: Vector2i = Vector2i.ZERO
var _report: Dictionary = {"checks": {}, "ok": false}


func _ready() -> void:
	# This suite asserts the English wording table; a zh_CN host must not change
	# its expectations. Bilingual behaviour has its own driver.
	LocaleScript.set_locale(LocaleScript.EN, false)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-hud-mode="):
			_mode = str(arg.trim_prefix("--uf-hud-mode="))
		elif arg.begins_with("--uf-hud-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-hud-shot-prefix="))
		elif arg.begins_with("--uf-hud-window="):
			var parts: PackedStringArray = str(arg.trim_prefix("--uf-hud-window=")).split("x")
			if parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int():
				_requested_window_size = Vector2i(parts[0].to_int(), parts[1].to_int())
	_report["mode"] = _mode
	_controller = get_parent()
	call_deferred("_dispatch")


func _dispatch() -> void:
	if _mode == "speed_behavior":
		await _run_speed_behavior()
		return
	if DisplayServer.get_name() != "headless" and _requested_window_size != Vector2i.ZERO:
		DisplayServer.window_set_size(_requested_window_size)
		await _wait_frames(8)
		print("[HUD_WINDOW] screen=%s window=%s viewport=%s requested=%s" % [
			str(DisplayServer.screen_get_size()),
			str(DisplayServer.window_get_size()),
			str(get_viewport().get_visible_rect().size),
			str(_requested_window_size)])
	await _run_full()


func _run_full() -> void:
	if DisplayServer.get_name() != "headless" and _requested_window_size != Vector2i.ZERO:
		var actual_viewport: Vector2i = Vector2i(get_viewport().get_visible_rect().size)
		_check("gui_viewport_matches_requested_size", actual_viewport == _requested_window_size,
			"actual=%s requested=%s screen=%s window=%s" % [
				str(actual_viewport), str(_requested_window_size),
				str(DisplayServer.screen_get_size()), str(DisplayServer.window_get_size())])
	_run_scene_checks()
	_run_wording_checks()
	_run_copper_inspection_checks()
	_run_food_inspection_checks()
	await _run_hud_checks()
	await _run_storage_food_world_check()
	await _run_input_wait_world_check()

	_report["ok"] = _all_checks_ok()
	_print_summary("MVP03_HUD")
	get_tree().quit(0 if bool(_report["ok"]) else 2)


## The official entry must not carry the developer panel, and it must carry the
## player one. Instantiated without entering the tree: `_ready` never runs, so no
## second world is created.
func _run_scene_checks() -> void:
	var packed: PackedScene = load(PLAYER_SCENE) as PackedScene
	_check("player_scene_loads", packed != null, PLAYER_SCENE)
	if packed == null:
		return
	var node: Node = packed.instantiate()
	var hud: Node = node.get_node_or_null("HUD")
	var hud_path: String = ""
	var dev_panels: Array = []
	if hud != null and hud.get_script() != null:
		hud_path = str((hud.get_script() as Script).resource_path)
	for child in node.get_children():
		if child.get_script() != null:
			var path: String = str((child.get_script() as Script).resource_path)
			if path.ends_with("exploration_hud.gd"):
				dev_panels.append(child.name)
	_check("player_scene_binds_player_hud",
		hud_path.ends_with("player_hud.gd"), hud_path)
	_check("player_scene_has_no_dev_panel", dev_panels.is_empty(), str(dev_panels))
	_check("player_scene_keeps_colonists", node.get_node_or_null("Colonists/Colonist0") != null,
		"two colonists")
	# A new colony that does nothing until the player finds the priority keys is
	# not a working game, so the player scene ships a starting policy.
	var jobs: Array = node.get("new_game_jobs") as Array
	_check("player_scene_starts_the_colony_working",
		jobs.has("mining") and jobs.has("hauling") and jobs.has("construction"),
		str(jobs))
	node.free()


## The wording table, checked as data. Every one of these strings is something
## the controller really produces somewhere in the tree.
func _run_food_inspection_checks() -> void:
	LocaleScript.set_locale(LocaleScript.EN, false)
	var bin: Dictionary = {"kind": "building", "type": "wood_food_bin", "state": "complete", "visible": true, "storage": {"stored": 5, "capacity": 20, "free": 15, "items": {"food.berry": 3, "food.meal": 2}}}
	var bin_text: String = PlayerTextScript.inspection_lines(bin)
	_check("food_inspection_local_contents", bin_text.contains("5/20 stored  15 free") and bin_text.contains("3 berries") and bin_text.contains("2 meal"), bin_text)
	bin["storage"]["items"] = {}
	_check("food_inspection_empty_bin", PlayerTextScript.inspection_lines(bin).contains("Empty storage"), str(bin))
	var stove: Dictionary = {"kind": "building", "type": "wood_cookstove", "state": "complete", "visible": true, "production": {"status": "waiting for input", "input_item": "food.berry", "input_count": 1, "output_item": "food.meal", "output_count": 1}}
	var stove_text: String = PlayerTextScript.inspection_lines(stove)
	_check("food_inspection_recipe_and_wait", stove_text.contains("Recipe: 1 berries -> 1 meal") and stove_text.contains("waiting for berries"), stove_text)
	# Issue #114: only the waiting-for-input state names the material's stock
	# and the units one batch needs. Other states keep their own wording.
	stove["production"]["input_stored"] = 0
	stove["production"]["input_count"] = 2
	_check("input_wait_names_stock_and_batch",
		PlayerTextScript.production_state_text(stove["production"])
			== "waiting for berries: 0 in storage, 2 needed per batch",
		PlayerTextScript.production_state_text(stove["production"]))
	stove["production"]["input_stored"] = 3
	_check("input_wait_uses_live_storage_count",
		PlayerTextScript.production_state_text(stove["production"]).contains("3 in storage, 2 needed per batch"),
		PlayerTextScript.production_state_text(stove["production"]))
	# A workshop's raw log needs the same treatment: a partially filled crate
	# names the exact material and both quantities from the real report fields.
	var workshop_row: Dictionary = {
		"status": "waiting for input", "input_item": "wood.log",
		"input_stored": 2, "input_count": 4, "remaining": 3, "enabled": true,
	}
	_check("input_wait_covers_wood_and_partial_stock",
		PlayerTextScript.production_state_text(workshop_row)
			== "waiting for wood: 2 in storage, 4 needed per batch · 3 left",
		PlayerTextScript.production_state_text(workshop_row))
	# Paused, fetching and carrying keep their own meaning even with an empty
	# crate: none of them may be relabelled as waiting for input.
	for state_pair in [["order off", "order off"], ["fetching input", "fetching input"],
			["carrying input", "carrying input"], ["waiting for worker", "waiting for worker"]]:
		stove["production"]["status"] = str(state_pair[0])
		var state_text: String = PlayerTextScript.production_state_text(stove["production"])
		_check("input_detail_only_when_waiting_%s" % str(state_pair[0]).replace(" ", "_"),
			state_text == str(state_pair[1]), state_text)
	# Remaining count stays the suffix of whatever phase was derived.
	stove["production"]["status"] = "waiting for input"
	stove["production"]["remaining"] = 4
	stove["production"]["enabled"] = true
	_check("input_wait_keeps_remaining_count",
		PlayerTextScript.production_state_text(stove["production"])
			== "waiting for berries: 3 in storage, 2 needed per batch · 4 left",
		PlayerTextScript.production_state_text(stove["production"]))
	stove["production"]["enabled"] = false
	_check("input_wait_pause_keeps_batch_paused",
		PlayerTextScript.production_state_text(stove["production"])
			== "Batch paused · 4 left",
		PlayerTextScript.production_state_text(stove["production"]))
	stove["production"]["enabled"] = true
	stove["production"].erase("remaining")
	LocaleScript.set_locale(LocaleScript.ZH, false)
	_check("input_wait_localizes_chinese",
		PlayerTextScript.production_state_text(stove["production"])
			== "等待 浆果：库存 3，每批需 2",
		PlayerTextScript.production_state_text(stove["production"]))
	LocaleScript.set_locale(LocaleScript.EN, false)
	stove["production"]["status"] = "order off"
	_check("food_inspection_order_off", PlayerTextScript.inspection_lines(stove).contains("Production: order off"), str(stove))
	stove["visible"] = false
	_check("food_inspection_no_hidden_recipe", not PlayerTextScript.inspection_lines(stove).contains("Recipe:"), str(stove))

	# Issue #113: the colony-wide warehouse summary is itemized, reads zero for
	# a finished but empty warehouse, and disappears when no warehouse exists.
	_check("food_summary_no_warehouse", PlayerTextScript.stored_food_summary([]) == "",
		"empty snapshot has no line")
	var stocked_a: Dictionary = {"complete": true, "items": {"food.meal": 2, "food.berry": 3}}
	var stocked_b: Dictionary = {"complete": true, "items": {"food.meal": 1, "wood.log": 9}}
	var summary: String = PlayerTextScript.stored_food_summary([stocked_a, stocked_b])
	_check("food_summary_itemized_totals",
		summary.contains("3 meals") and summary.contains("3 berries")
			and not summary.contains("wood") and summary.contains("Food in storage:"),
		summary)
	var empty_bin: Dictionary = {"complete": true, "items": {}}
	_check("food_summary_empty_warehouse_is_zero",
		PlayerTextScript.stored_food_summary([empty_bin]).contains("0 meals   0 berries"),
		PlayerTextScript.stored_food_summary([empty_bin]))
	var blueprint: Dictionary = {"complete": false, "items": {"food.meal": 99, "food.berry": 99}}
	_check("food_summary_ignores_blueprints",
		PlayerTextScript.stored_food_summary([blueprint]) == "",
		"a blueprint is not a warehouse")
	_check("food_summary_ignores_ground_and_cargo",
		PlayerTextScript.stored_food_summary([
			{"complete": true, "items": {"food.meal": 1}},
			{"complete": false, "items": {"food.berry": 50}},
		]).contains("1 meals   0 berries"),
		"only finished storage ledgers count")
	LocaleScript.set_locale(LocaleScript.ZH, false)
	var held := {"complete": true, "items": {"food.berry": 3, "food.raw_meat": 5}, "reserved": {"food.berry": 2}}
	var chinese_summary: String = PlayerTextScript.stored_food_summary([stocked_a])
	var held_summary := PlayerTextScript.stored_food_summary([stocked_a, held])
	_check("food_summary_claims_and_raw_meat", held_summary.contains("6 浆果（已预留 2）")
		and not held_summary.contains("5"), held_summary)
	_check("food_summary_localizes_chinese",
		chinese_summary.contains("仓库内食物") and chinese_summary.contains("2 份餐食")
			and chinese_summary.contains("3 浆果"), chinese_summary)
	LocaleScript.set_locale(LocaleScript.EN, false)


func _run_wording_checks() -> void:
	# The HUD applies the saved/system language when it becomes ready, so this
	# English wording table has to be pinned right before it is read.
	LocaleScript.set_locale(LocaleScript.EN, false)
	_check("reason_blocked_is_plain",
		PlayerTextScript.reason_label("path failed: target_blocked: building")
			== "blocked - something is in the way",
		PlayerTextScript.reason_label("path failed: target_blocked: building"))
	_check("reason_out_of_sight_is_plain",
		PlayerTextScript.reason_label("ore is no longer visible") == "out of sight now",
		PlayerTextScript.reason_label("ore is no longer visible"))
	_check("reason_missing_materials_is_plain",
		PlayerTextScript.reason_label("build site is missing materials")
			== "there are no materials yet",
		PlayerTextScript.reason_label("build site is missing materials"))
	_check("reason_all_off_is_plain",
		PlayerTextScript.reason_label("all jobs off") == "every job is turned off",
		PlayerTextScript.reason_label("all jobs off"))
	# An unrecognised failure keeps its own words instead of being smoothed into
	# something comforting and wrong.
	_check("reason_unknown_passes_through",
		PlayerTextScript.reason_label("something nobody predicted")
			== "something nobody predicted",
		PlayerTextScript.reason_label("something nobody predicted"))
	var storage_full := {"state": "idle", "reason": "no storage capacity left"}
	_check("storage_full_reason_readable", PlayerTextScript.colonist_detail(storage_full) == "The destination storage is full. Free space or add storage.",
		PlayerTextScript.colonist_detail(storage_full))
	LocaleScript.set_locale(LocaleScript.ZH, false)
	_check("storage_full_reason_localized", PlayerTextScript.colonist_detail(storage_full) == "目标仓储已满。腾出空间或增设仓储。",
		PlayerTextScript.colonist_detail(storage_full))
	LocaleScript.set_locale(LocaleScript.EN, false)
	var empty_hands := {"state": "idle", "reason": "drop failed: colonist carries nothing"}
	_check("drop_empty_hands_readable", PlayerTextScript.colonist_detail(empty_hands) == "Nothing carried to drop.",
		PlayerTextScript.colonist_detail(empty_hands))
	LocaleScript.set_locale(LocaleScript.ZH, false)
	_check("drop_empty_hands_localized", PlayerTextScript.colonist_detail(empty_hands) == "没有携带可丢弃的物品。",
		PlayerTextScript.colonist_detail(empty_hands))
	LocaleScript.set_locale(LocaleScript.EN, false)
	_check("drop_other_error_stays_specific",
		PlayerTextScript.reason_label("drop failed: world unavailable") == "drop failed: world unavailable",
		PlayerTextScript.reason_label("drop failed: world unavailable"))
	_check("job_labels_are_sentences",
		PlayerTextScript.job_label({"job": "chop", "state": "working"}) == "Felling a tree"
		and PlayerTextScript.job_label({"job": "build", "state": "working",
			"building": "building:1", "building_type": "wood_wall"}) == "Building Wood Wall"
		and PlayerTextScript.job_label({"job": "mine", "state": "working"}) == "Mining ore",
		str(PlayerTextScript.job_label({"job": "build", "state": "working",
			"building": "building:1", "building_type": "wood_wall"})))
	_check("meal_travel_not_reported_as_eating",
		PlayerTextScript.job_label({"job": "eat", "state": "moving to work",
			"food_item": "food.meal"}) == "Going to get a meal", "live eat travel state")
	_check("berry_travel_not_reported_as_eating",
		PlayerTextScript.job_label({"job": "eat", "state": "moving to work",
			"food_item": "food.berry"}) == "Going to get berries", "ground or pantry berries")
	_check("dining_travel_and_eating_are_distinct",
		PlayerTextScript.job_label({"job": "eat", "state": "moving to work",
			"dining": true}) == "Going to eat at table"
		and PlayerTextScript.job_label({"job": "eat", "state": "working",
			"dining": true}) == "Eating at table", "same dining target, two stages")
	_check("dining_names_the_known_food",
		PlayerTextScript.job_label({"job": "eat", "state": "moving to work",
			"dining": true, "food_item": "food.meal"}) == "Going to eat at table: %s" % PlayerTextScript.item_name("food.meal")
		and PlayerTextScript.job_label({"job": "eat", "state": "working",
			"dining": true, "food_item": "food.berry"}) == "Eating at table: %s" % PlayerTextScript.item_name("food.berry"),
		"the current food is named without dropping the table or travel state")
	_check("dining_unknown_food_uses_generic_status",
		PlayerTextScript.job_label({"job": "eat", "state": "working",
			"dining": true, "food_item": "unregistered.food"}) == "Eating at table",
		"an unregistered id is never shown")
	TranslationServer.set_locale("zh_CN")
	_check("dining_known_food_has_localized_status",
		PlayerTextScript.job_label({"job": "eat", "state": "working",
			"dining": true, "food_item": "food.berry"}) == "正在餐桌用餐：%s" % PlayerTextScript.item_name("food.berry"),
		"the inspected food and table status are localized")
	TranslationServer.set_locale("en")
	_check("stationary_meal_and_berries_keep_eating_label",
		PlayerTextScript.job_label({"job": "eat", "state": "working",
			"food_item": "food.meal"}) == "Eating meal"
		and PlayerTextScript.job_label({"job": "eat", "state": "working",
			"food_item": "food.berry"}) == "Eating berries", "working eat state")
	_check("manual_move_job_label_is_walking",
		PlayerTextScript.job_label({"job": "", "state": "manual moving"}) == "Walking",
		PlayerTextScript.job_label({"job": "", "state": "manual moving"}))
	_check("manual_move_detail_is_explicit",
		PlayerTextScript.colonist_detail({"job": "", "state": "manual moving"}).contains("Manual move"),
		PlayerTextScript.colonist_detail({"job": "", "state": "manual moving"}))
	_check("idle_job_label_remains_idle",
		PlayerTextScript.job_label({"job": "", "state": "idle"}) == "Idle",
		PlayerTextScript.job_label({"job": "", "state": "idle"}))
	_check("site_status_is_plain",
		PlayerTextScript.site_status("paused") == "Paused"
		and PlayerTextScript.site_status("waiting for materials") == "Waiting for materials"
		and PlayerTextScript.site_status("building") == "Under construction", "paused/waiting/building")
	var build_guide: String = PlayerTextScript.guide_detail(4)
	_check("guide_is_short_and_concrete",
		PlayerTextScript.guide_lines().size() == PlayerTextScript.GUIDE_STEPS.size()
		and build_guide.contains("Click Build or press B")
		and build_guide.contains("food bin") and build_guide.contains("cookstove")
		and build_guide.contains("valid tile"), build_guide)
	_check("help_lists_the_jobs",
		"C" in "\n".join(PlayerTextScript.help_lines())
		and "F1" in "\n".join(PlayerTextScript.help_lines()), "construction and help")
	_check("diagnostic_markers_are_caught",
		not PlayerTextScript.is_player_facing("FPS: 60")
		and not PlayerTextScript.is_player_facing("Explored: 403")
		and not PlayerTextScript.is_player_facing("Path calls: 0/12")
		and PlayerTextScript.is_player_facing("Wood Wall   2/2 wood   25%   Paused"),
		"marker table")
	_check("ground_line_names_the_pile",
		PlayerTextScript.ground_line([
			{"item_type_id": "wood.log", "count": 3},
			{"item_type_id": "ore.iron", "count": 2},
		]) == "On the ground here: 3 wood, 2 iron ore",
		PlayerTextScript.ground_line([{"item_type_id": "wood.log", "count": 3}]))
	_check("ground_line_is_empty_for_nothing",
		PlayerTextScript.ground_line([{"item_type_id": "wood.log", "count": 0}]) == ""
		and PlayerTextScript.ground_line([]) == "",
		"no pile, no line")


func _architect_help_line() -> String:
	var matching := PlayerTextScript.help_lines().filter(
		func(line: String) -> bool: return line.contains(": Architect menu -"))
	return str(matching[0]) if matching.size() == 1 else ""


## Exercise the inspector card across the same content swaps used by new worlds.
func _run_copper_inspection_checks() -> void:
	const PRODUCTION := "Production uses include: "
	var copper := {"kind": "ore", "visible": true, "ore_id": SurfaceOreScript.ORE_COPPER, "remaining": 3}
	var iron := copper.merged({"ore_id": SurfaceOreScript.ORE_IRON}, true)
	var fogged := copper.merged({"visible": false}, true)
	var pile := {"kind": "item", "visible": true, "items": [{"item_type_id": ItemTypesScript.ID_COPPER_ORE, "count": 2}]}
	var original_content := ActiveContentScript.swap({})
	_check("copper_inspection_names_smelter_in_base_world",
		PlayerTextScript.inspection_lines(copper).contains(PRODUCTION + "Iron Smelter")
		and PlayerTextScript.inspection_lines(pile).contains(PRODUCTION + "Iron Smelter"),
		"visible copper consumed by the existing copper recipe")
	_check("ore_inspection_preserves_visibility_and_exhaustion",
		not PlayerTextScript.inspection_lines(fogged).contains(PRODUCTION)
		and not PlayerTextScript.inspection_lines(fogged).contains("Copper vein")
		and PlayerTextScript.inspection_lines(iron).contains(PRODUCTION + "Iron Smelter")
		and not PlayerTextScript.inspection_lines(copper.merged({"remaining": 0}, true)).contains(PRODUCTION),
		"no details behind fog or for exhausted veins")
	ActiveContentScript.swap({"recipes": [{"id": "fixture.copper_output", "name": "Ore press",
		"input": {"wood.log": 1}, "output": {"ore.copper": 1}, "seconds": 4.0}]})
	_check("copper_output_does_not_count_as_a_use",
		not PlayerTextScript.inspection_lines(copper).contains("Ore press"))
	ActiveContentScript.swap({"recipes": [{"id": "fixture.copper_input", "name": "Copper press",
		"input": {"ore.copper": 1}, "output": {"metal.iron": 1}, "seconds": 4.0}]})
	_check("copper_consumer_in_active_mod_appears_on_both_inspectors",
		PlayerTextScript.inspection_lines(copper).contains("Copper press")
		and PlayerTextScript.inspection_lines(pile).contains("Copper press"))
	ActiveContentScript.swap({})
	LocaleScript.set_locale(LocaleScript.ZH, false)
	var localized := PlayerTextScript.inspection_lines(copper)
	_check("copper_uses_refresh_after_world_change_and_localize",
		localized.contains("可用于生产：炼铁炉") and not localized.contains("Copper press"))
	LocaleScript.set_locale(LocaleScript.EN, false)
	ActiveContentScript.swap(original_content)


## Prove that real gameplay handlers follow the same InputMap bindings
## presented by the Options screen. Each mutation is restored before the suite
## continues, so this check cannot leak a temporary binding into later tests.
func _run_input_map_checks() -> void:
	var required_actions: Array[StringName] = [
		&"open_architect", &"demolish_building", &"start_research",
		&"focus_selected_colonist", &"toggle_selected_hauling",
		&"toggle_selected_construction", &"save_world", &"load_world",
		&"drop_carried_stack", &"toggle_colonist_roster",
		&"toggle_controls_help",
	]
	for digit in range(10):
		required_actions.append(StringName("digit_%d" % digit))
	var all_actions_exist: bool = true
	for action_name in required_actions:
		all_actions_exist = all_actions_exist and InputMap.has_action(action_name)
	_check("inputmap_registers_player_actions", all_actions_exist, str(required_actions))

	var default_b: InputEventKey = _input_test_key(KEY_B)
	_check("inputmap_default_build_key_is_B",
		default_b.is_action_pressed("open_architect"), "B resolves through InputMap")

	var original_build_events: Array = InputMap.action_get_events("open_architect")
	InputMap.action_erase_events("open_architect")
	InputMap.action_add_event("open_architect", _input_test_key(KEY_K, false))
	var remapped_build: InputEventKey = _input_test_key(KEY_K)
	_check("inputmap_remapped_build_key_matches",
		remapped_build.is_action_pressed("open_architect"), "K replaces B")
	_check("inputmap_old_build_key_stops_matching",
		not _input_test_key(KEY_B).is_action_pressed("open_architect"),
		"old default is no longer active after remapping")
	var remapped_architect_help := _architect_help_line()
	var remapped_architect_label: String = PlayerTextScript._shortcut("open_architect", "B")
	_check("inputmap_help_shows_remapped_build_key",
		remapped_architect_label == "K" and remapped_architect_help.begins_with("K: Architect menu -"),
		"label=%s line=%s" % [remapped_architect_label, remapped_architect_help])
	_check("inputmap_guide_shows_remapped_build_key",
		remapped_architect_label == "K" and PlayerTextScript.guide_detail(4).contains("K"),
		"label=%s guide=%s" % [remapped_architect_label, PlayerTextScript.guide_detail(4)])
	InputMap.action_erase_events("open_architect")
	var unbound_architect_help := _architect_help_line()
	var translated_unbound: String = PlayerTextScript._t("Unbound")
	_check("inputmap_help_marks_empty_binding_unbound",
		PlayerTextScript._shortcut("open_architect", "B") == translated_unbound
			and unbound_architect_help.begins_with("%s: Architect menu -" % translated_unbound),
		"expected=%s line=%s" % [translated_unbound, unbound_architect_help])
	InputMap.action_add_event("open_architect", _input_test_key(KEY_K, false))
	_controller.call("_unhandled_input", remapped_build)
	var architect: Object = _controller.get("architect") as Object
	_check("inputmap_remapped_build_key_opens_architect",
		architect != null and bool(architect.call("active")),
		"the real controller handler accepts K")
	var architect_status: String = str(architect.call("status_text")) if architect != null else ""
	_check("inputmap_architect_status_shows_remapped_close_key",
		architect_status.contains("K: close"), architect_status)
	var architect_hud_text: String = str(_hud.call("_architect_text"))
	_check("inputmap_architect_hud_shows_remapped_close_key",
		architect_hud_text.contains("K/Esc close") and architect_hud_text.contains("K: close"),
		architect_hud_text)
	if architect != null and bool(architect.call("active")):
		architect.call("choose_selected")
	var placing_hud_text: String = str(_hud.call("_architect_text"))
	_check("inputmap_placing_hud_shows_remapped_close_key",
		placing_hud_text.contains("K: close"), placing_hud_text)
	if architect != null:
		architect.call("close")
	InputMap.action_erase_events("open_architect")
	for event_v in original_build_events:
		InputMap.action_add_event("open_architect", event_v as InputEvent)

	var original_digit_events: Array = InputMap.action_get_events("digit_1")
	InputMap.action_erase_events("digit_1")
	InputMap.action_add_event("digit_1", _input_test_key(KEY_K, false))
	var remapped_digit: int = int(_controller.call("_architect_digit_index", _input_test_key(KEY_K)))
	_check("inputmap_remapped_digit_selects_architect_choice",
		remapped_digit == 0, "K resolves as architect choice 1")
	InputMap.action_erase_events("digit_1")
	for event_v in original_digit_events:
		InputMap.action_add_event("digit_1", event_v as InputEvent)

	var original_roster_events: Array = InputMap.action_get_events("toggle_colonist_roster")
	InputMap.action_erase_events("toggle_colonist_roster")
	InputMap.action_add_event("toggle_colonist_roster", _input_test_key(KEY_K, false))
	var remapped_roster: InputEventKey = _input_test_key(KEY_K)
	_hud.call("_input", remapped_roster)
	_check("inputmap_remapped_roster_key_opens_panel",
		bool(_hud.get("_roster_open")), "K opens the colonist roster")
	var remapped_roster_lines: Array = _hud.call("_roster_lines")
	_check("inputmap_roster_header_shows_remapped_key",
		not remapped_roster_lines.is_empty()
			and str(remapped_roster_lines[0]).contains("K: colonist roster"),
		str(remapped_roster_lines[0]) if not remapped_roster_lines.is_empty() else "no roster rows")
	_hud.call("_input", remapped_roster)
	_check("inputmap_remapped_roster_key_closes_panel",
		not bool(_hud.get("_roster_open")), "K closes the colonist roster")
	InputMap.action_erase_events("toggle_colonist_roster")
	for event_v in original_roster_events:
		InputMap.action_add_event("toggle_colonist_roster", event_v as InputEvent)


func _input_test_key(keycode: Key, pressed: bool = true) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = pressed
	return event


## The HUD itself, on the live world.
func _run_hud_checks() -> void:
	_hud = _controller.get_node_or_null("HUD")
	_check("scene_has_a_hud", _hud != null, "HUD node")
	if _hud == null:
		return
	# A fresh slot, so the first-entry guide has not been seen for this key.
	_clear_guide_memory()
	_check("hud_world_started", bool(_controller.call("start_new_world", SLOT)), "fresh world")
	await _wait_frames(20)

	# Player speed is separate from capture-only simulation_scale. Both affect
	# the one authoritative clock delta and never enter the save schema.
	_check("player_speed_starts_at_one",
		is_equal_approx(float(_controller.call("player_simulation_speed")), 1.0),
		"new world starts at 1x")
	_check("player_speed_accepts_two_and_three",
		bool(_controller.call("set_player_simulation_speed", 2.0))
			and bool(_controller.call("set_player_simulation_speed", 3.0))
			and is_equal_approx(float(_controller.call("player_simulation_speed")), 3.0),
		"supported player speed presets")
	var speed_before_invalid: float = float(_controller.call("player_simulation_speed"))
	_check("player_speed_rejects_unknown_preset",
		not bool(_controller.call("set_player_simulation_speed", 1.5))
			and is_equal_approx(float(_controller.call("player_simulation_speed")), speed_before_invalid),
		"invalid value does not mutate the selected speed")
	var original_capture_scale: float = float(_controller.get("simulation_scale"))
	_controller.set("simulation_scale", 2.0)
	_controller.call("set_player_simulation_speed", 3.0)
	_controller.call("_advance_simulation", 0.001)
	_check("player_speed_and_capture_scale_share_one_delta",
		is_equal_approx(float(_controller.call("simulation_delta")), 0.006)
			and is_equal_approx(float(_controller.get("simulation_scale")), 2.0),
		"0.001 × capture 2x × player 3x = 0.006 on one clock")
	_controller.set("simulation_scale", original_capture_scale)
	_controller.call("set_player_simulation_speed", 1.0)

	# Creating a new world resets only player clock controls, never the capture
	# multiplier used by automated acceptance.
	_controller.set("simulation_scale", 2.0)
	_controller.call("set_player_simulation_speed", 3.0)
	_controller.call("set_simulation_paused", true)
	var reset_world_ok: bool = bool(_controller.call("start_new_world", SLOT))
	_check("new_world_resets_player_time_controls_only",
		reset_world_ok and not bool(_controller.call("is_simulation_paused"))
			and is_equal_approx(float(_controller.call("player_simulation_speed")), 1.0)
			and is_equal_approx(float(_controller.get("simulation_scale")), 2.0),
		"pause off, player speed 1x, capture scale preserved")
	_controller.set("simulation_scale", original_capture_scale)
	_hud.set("guide_key", SLOT)
	_hud.call("bind", _controller)
	await _wait_frames(10)
	# Binding runs the HUD's startup language choice; a zh_CN host would
	# otherwise answer this English suite in Chinese.
	LocaleScript.set_locale(LocaleScript.EN, false)
	_hud.call("refresh_now")
	_run_input_map_checks()
	await _wait_frames(2)

	_check("hud_guide_appears_on_first_entry", bool(_hud.call("guide_visible")), "guide open")
	_check("hud_guide_text_is_player_text",
		str(_hud.call("guide_text")).contains("WELCOME TO THE FRONTIER")
		and str(_hud.call("guide_text")).contains("Step 1 of"),
		str(_hud.call("guide_text")).substr(0, 40))
	_check("hud_time_controls_hide_under_first_entry_guide",
		(_hud.call("time_control_button_rect", "pause") as Rect2).size == Vector2.ZERO,
		"time controls yield to the first-entry guide")
	_focus(Vector2i(6, 6))
	await _wait_frames(8)
	await _shot("01_first_entry_guide")

	_hud.call("dismiss_guide")
	await _wait_frames(4)
	_check("hud_guide_dismissed", not bool(_hud.call("guide_visible")), "closed")
	# Binding again with the same slot must not bring it back: that is what makes
	# it a first-entry guide rather than a nag screen.
	_hud.call("bind", _controller)
	await _wait_frames(4)
	_check("hud_guide_does_not_repeat", not bool(_hud.call("guide_visible")), "stays closed")

	_hud.call("refresh_now")
	_controller.call("select_colonist", 0)
	_hud.call("refresh_now")
	var build_rect: Rect2 = _hud.call("management_button_rect", "build")
	var work_rect: Rect2 = _hud.call("management_button_rect", "work")
	_check("hud_management_buttons_are_visible",
		build_rect.size.x > 0.0 and work_rect.size.x > 0.0,
		"Build and Colonists / Work entry points")
	_check("hud_colonist_strip_uses_live_colonists",
		int(_hud.call("colonist_strip_count")) >= 2
			and str(_hud.call("visible_text")).contains("Colonist0")
			and str(_hud.call("visible_text")).contains("Colonist1"),
		"dynamic rows come from the current work report")
	var summary := (_hud.get_node("ColonyLine") as Control).get_global_rect()
	var tools := (_hud.get_node("ManagementToolbar") as Control).get_global_rect()
	var people := (_hud.get_node("ColonistStripPanel") as Control).get_global_rect()
	_check("hud_summary_toolbar_strip_order",
		summary.end.y <= tools.position.y and tools.end.y <= people.position.y,
		"summary=%s toolbar=%s strip=%s" % [summary, tools, people])
	# Combat shares the Architect slot beneath the dynamic colonist strip.
	# Check actual settled rectangles in both supported player languages.
	for locale: String in [LocaleScript.EN, LocaleScript.ZH]:
		LocaleScript.set_locale(locale, false)
		_hud.call("refresh_now")
		await _wait_frames(4)
		_hud.call("refresh_now")
		await _wait_frames(2)
		var combat: Control = _hud.get_node("CombatToolbar") as Control
		var strip: Control = _hud.get_node("ColonistStripPanel") as Control
		var management: Control = _hud.get_node("ManagementToolbar") as Control
		var combat_rect: Rect2 = combat.get_global_rect()
		var strip_rect: Rect2 = strip.get_global_rect()
		_check("hud_combat_below_colonists_" + locale,
			combat.visible and strip.visible and combat_rect.size.y > 0.0
				and combat_rect.position.y >= strip_rect.end.y
				and not combat_rect.intersects(management.get_global_rect()),
			"combat=%s strip=%s" % [str(combat_rect), str(strip_rect)])
	LocaleScript.set_locale(LocaleScript.EN, false)
	_hud.call("refresh_now")
	await _wait_frames(4)
	# Real HUD entry and the controller's input boundary.
	var map_camera_before: Vector2 = _controller.call("camera_position")
	var map_zoom_before: float = _controller.call("camera_zoom")
	var map_speed_before: float = _controller.call("player_simulation_speed")
	_hud.call("_input", _input_test_key(KEY_M))
	_check("map_opens_from_player_hud", bool(_hud.call("world_map_open")), "M opens map")
	var map_wheel := InputEventMouseButton.new()
	map_wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	map_wheel.pressed = true
	_controller.call("_unhandled_input", map_wheel)
	_controller.call("_unhandled_input", _input_test_key(KEY_B))
	_check("map_blocks_world_zoom_and_build", is_equal_approx(float(_controller.call("camera_zoom")), map_zoom_before)
		and not bool((_controller.call("architect_status") as Dictionary).get("active", false)),
		"world input remains isolated")
	_hud.call("_input", _input_test_key(KEY_ESCAPE))
	_check("map_escape_restores_world_without_movement", not bool(_hud.call("world_map_open"))
		and (_controller.call("camera_position") as Vector2).is_equal_approx(map_camera_before)
		and is_equal_approx(float(_controller.call("player_simulation_speed")), map_speed_before),
		"close does not change camera or speed")
	# Exercise actual GUI dispatch: M is text in a focused identity name,
	# not the map shortcut. Cancel without changing the saved profile.
	if DisplayServer.get_name() != "headless":
		_hud.call("toggle_roster")
		_hud.call("_begin_rename")
		await _wait_frames(2)
		var rename_edit: LineEdit = _hud.get("_rename_edit") as LineEdit
		var rename_ready: bool = bool(_hud.call("is_renaming")) and rename_edit.has_focus()
		rename_edit.select_all()
		var letter_m: InputEventKey = _input_test_key(KEY_M)
		letter_m.unicode = 109
		get_viewport().push_input(letter_m, true)
		get_viewport().push_input(_input_test_key(KEY_M, false), true)
		await _wait_frames(2)
		_check("map_shortcut_preserves_identity_text_input", rename_ready
			and rename_edit.text == "m" and not bool(_hud.call("world_map_open")),
			"M remains text in the focused rename field")
		_hud.call("_cancel_rename")
		_hud.call("close_roster")
	var pause_rect: Rect2 = _hud.call("time_control_button_rect", "pause")
	var speed_one_rect: Rect2 = _hud.call("time_control_button_rect", "1x")
	var speed_two_rect: Rect2 = _hud.call("time_control_button_rect", "2x")
	var speed_three_rect: Rect2 = _hud.call("time_control_button_rect", "3x")
	_check("hud_time_controls_are_visible",
		pause_rect.size.x > 0.0 and speed_one_rect.size.x > 0.0
			and speed_two_rect.size.x > 0.0 and speed_three_rect.size.x > 0.0,
		"Pause and 1x/2x/3x controls are visible after the guide closes")
	await _shot("04_management_and_colonists")

	if DisplayServer.get_name() != "headless":
		# The game Pause is SimulationClock-only: the HUD remains interactive,
		# the SceneTree keeps processing, and every simulation consumer freezes.
		var time_panel: Control = _hud.get_node("TimeControls") as Control
		var time_rect: Rect2 = time_panel.get_global_rect()
		var view_rect: Rect2 = get_viewport().get_visible_rect()
		var hint_rect: Rect2 = (_hud.get_node("HintLine") as Control).get_global_rect()
		var ground_rect: Rect2 = (_hud.get_node("GroundLine") as Control).get_global_rect()
		_check("hud_time_controls_fit_viewport",
			time_rect.position.x >= -0.5 and time_rect.position.y >= -0.5
				and time_rect.end.x <= view_rect.size.x + 0.5
				and time_rect.end.y <= view_rect.size.y + 0.5,
			"panel=%s viewport=%s" % [str(time_rect), str(view_rect.size)])
		_check("hud_time_controls_do_not_overlap_status_lines",
			not time_rect.intersects(hint_rect) and not time_rect.intersects(ground_rect),
			"time controls stay above the hint and ground readouts")
		var zoom_before_time_controls: float = float(_controller.call("camera_zoom"))
		await _wheel_at(pause_rect.get_center(), MOUSE_BUTTON_WHEEL_UP)
		_check("hud_time_control_wheel_does_not_zoom_world",
			is_equal_approx(float(_controller.call("camera_zoom")), zoom_before_time_controls),
			"wheel over time controls is consumed by the UI")
		await _click_at(pause_rect.get_center())
		var paused_world_time: float = float(_controller.call("simulation_time"))
		await _wait_frames(8)
		_check("hud_pause_stops_clock_without_pausing_scene_tree",
			bool(_controller.call("is_simulation_paused")) and not get_tree().paused
				and is_equal_approx(float(_controller.call("simulation_time")), paused_world_time),
			"world time freezes while the HUD/SceneTree remains active")
		_check("hud_pause_button_changes_to_resume",
			str(_hud.call("visible_text")).contains("Resume"),
			"Resume is visible while paused")
		speed_three_rect = _hud.call("time_control_button_rect", "3x")
		await _click_at(speed_three_rect.get_center())
		_check("hud_speed_button_changes_player_rate_while_paused",
			is_equal_approx(float(_controller.call("player_simulation_speed")), 3.0)
				and bool(_controller.call("is_simulation_paused")),
			"speed remains editable while paused")
		pause_rect = _hud.call("time_control_button_rect", "pause")
		await _click_at(pause_rect.get_center())
		_check("hud_resume_button_resumes_clock",
			not bool(_controller.call("is_simulation_paused")) and not get_tree().paused,
			"Resume clears only SimulationClock pause")
		var resumed_world_time: float = float(_controller.call("simulation_time"))
		await _wait_frames(8)
		_check("hud_resume_advances_world_time",
			float(_controller.call("simulation_time")) > resumed_world_time,
			"world time advances after Resume")
		speed_two_rect = _hud.call("time_control_button_rect", "2x")
		await _click_at(speed_two_rect.get_center())
		_check("hud_speed_two_button_selects_two_x",
			is_equal_approx(float(_controller.call("player_simulation_speed")), 2.0),
			"2x selected")
		speed_one_rect = _hud.call("time_control_button_rect", "1x")
		await _click_at(speed_one_rect.get_center())
		_check("hud_speed_one_button_restores_one_x",
			is_equal_approx(float(_controller.call("player_simulation_speed")), 1.0),
			"1x selected")
		# The visible buttons must open and close the existing systems, not a
		# second copy of Architect or the roster. Their clicks must also stop at
		# the UI instead of selecting a world target underneath.
		var selected_before_toolbar: String = str(_controller.call("selected_colonist_id"))
		var camera_before_toolbar: Vector2 = _controller.call("camera_position")
		var zoom_before_toolbar_wheel: float = float(_controller.call("camera_zoom"))
		await _wheel_at(build_rect.get_center(), MOUSE_BUTTON_WHEEL_UP)
		_check("hud_management_toolbar_wheel_does_not_zoom_world",
			is_equal_approx(float(_controller.call("camera_zoom")), zoom_before_toolbar_wheel),
			"wheel over toolbar is consumed by the UI")
		await _click_at(build_rect.get_center())
		var camera_after_toolbar: Vector2 = _controller.call("camera_position")
		_check("hud_build_button_click_does_not_reach_world",
			str(_controller.call("selected_colonist_id")) == selected_before_toolbar
				and camera_after_toolbar.distance_to(camera_before_toolbar) < 0.01,
			"world selection and camera remain unchanged")
		var architect_open: Dictionary = _controller.call("architect_status") as Dictionary
		_check("hud_build_button_opens_architect",
			bool(architect_open.get("active", false)), str(architect_open))
		_check("hud_build_hides_expanded_colonist_card",
			not bool((_hud.get_node("ColonistCard") as Control).visible)
				and bool((_hud.get_node("ColonistStripPanel") as Control).visible),
			"the selected colonist remains visible in the strip without left-column overlap")
		_hud.call("refresh_now")
		await _wait_frames(3)
		var category_button: Button = _hud.get_node_or_null("ArchitectPanel/Menu/Categories/Category_function") as Button
		_check("hud_architect_has_clickable_category", category_button != null and category_button.is_visible_in_tree(), "Function category")
		if category_button != null:
			var before_zoom: float = float(_controller.call("camera_zoom"))
			await _wheel_at(category_button.get_global_rect().get_center(), MOUSE_BUTTON_WHEEL_UP)
			_check("hud_architect_wheel_does_not_zoom_world",
				is_equal_approx(float(_controller.call("camera_zoom")), before_zoom), "Architect owns mouse wheel")
			await _click_at(category_button.get_global_rect().get_center())
			var category_status: Dictionary = _controller.call("architect_status") as Dictionary
			_check("hud_architect_mouse_changes_category",
				str(category_status.get("category", "")) == "function" and str(category_status.get("state", "")) == "menu", str(category_status))
			await _wait_frames(3)
			var workshop_button: Button = _hud.get_node_or_null("ArchitectPanel/Menu/Scroll/Choices/Building_wood_workshop") as Button
			_check("hud_architect_has_clickable_building", workshop_button != null and workshop_button.is_visible_in_tree(), "Wood Workshop")
			if workshop_button != null:
				var scroll: ScrollContainer = _hud.get_node("ArchitectPanel/Menu/Scroll") as ScrollContainer
				scroll.ensure_control_visible(workshop_button)
				await _wait_frames(3)
				_check("hud_architect_bottom_row_is_inside_scroll_view",
					scroll.get_global_rect().has_point(workshop_button.get_global_rect().get_center()),
					"last building remains reachable in the bounded menu")
				var before_blueprints: Array = _controller.call("blueprint_ids") as Array
				await _click_at(workshop_button.get_global_rect().get_center())
				var placing_status: Dictionary = _controller.call("architect_status") as Dictionary
				_check("hud_architect_mouse_picks_building_without_placing",
					str(placing_status.get("state", "")) == "placing" and str(placing_status.get("type_id", "")) == "wood_workshop"
						and (_controller.call("blueprint_ids") as Array) == before_blueprints,
					str(placing_status))
				_check("hud_architect_mouse_click_preserves_selected_colonist",
					str(_controller.call("selected_colonist_id")) == selected_before_toolbar, "no world click")
		_hud.call("refresh_now")
		build_rect = _hud.call("management_button_rect", "build")
		await _click_at(build_rect.get_center())
		var architect_closed: Dictionary = _controller.call("architect_status") as Dictionary
		_check("hud_build_button_closes_architect",
			not bool(architect_closed.get("active", false)), str(architect_closed))
		_check("hud_build_restores_expanded_colonist_card",
			bool((_hud.get_node("ColonistCard") as Control).visible),
			"selected colonist details return when Architect closes")

		work_rect = _hud.call("management_button_rect", "work")
		selected_before_toolbar = str(_controller.call("selected_colonist_id"))
		camera_before_toolbar = _controller.call("camera_position")
		await _click_at(work_rect.get_center())
		camera_after_toolbar = _controller.call("camera_position")
		_check("hud_work_button_click_does_not_reach_world",
			str(_controller.call("selected_colonist_id")) == selected_before_toolbar
				and camera_after_toolbar.distance_to(camera_before_toolbar) < 0.01,
			"world selection and camera remain unchanged")
		_check("hud_work_button_opens_existing_roster",
			bool(_hud.call("roster_visible")), "roster open")
		var roster_rect: Rect2 = (_hud.get_node("RosterPanel") as Control).get_global_rect()
		var management_rect: Rect2 = (_hud.get_node("ManagementToolbar") as Control).get_global_rect()
		var viewport_rect: Rect2 = get_viewport().get_visible_rect()
		_check("hud_roster_fits_current_viewport",
			roster_rect.position.x >= -0.5 and roster_rect.position.y >= -0.5
				and roster_rect.end.x <= viewport_rect.size.x + 0.5
				and roster_rect.end.y <= viewport_rect.size.y + 0.5,
			"roster=%s viewport=%s" % [str(roster_rect), str(viewport_rect.size)])
		_check("hud_roster_does_not_overlap_management_toolbar",
			not roster_rect.intersects(management_rect),
			"roster=%s toolbar=%s viewport=%s" % [str(roster_rect), str(management_rect), str(viewport_rect.size)])
		_check("hud_colonist_strip_hides_behind_roster",
			not bool((_hud.get_node("ColonistStripPanel") as Control).visible),
			"no overlap with the right-side roster")
		var roster_scroll: ScrollContainer = _hud.get_node("RosterPanel").find_child("Scroll", true, false) as ScrollContainer
		# Mouse orders must use the real roster buttons and enter the same drag
		# mode as the existing G/H keyboard commands, without editing the map yet.
		for spec in [["GrowZone", true, false], ["RemoveZone", true, true], ["Harvest", false, false], ["UnmarkHarvest", false, true]]:
			await _wait_frames(4)
			var order_button: Button = roster_scroll.find_child(str(spec[0]), true, false) as Button
			if order_button != null and order_button.is_visible_in_tree():
				roster_scroll.ensure_control_visible(order_button)
				await _wait_frames(2)
			_check("hud_order_button_exists_" + str(spec[0]), order_button != null and order_button.is_visible_in_tree() and roster_scroll.get_global_rect().has_point(order_button.get_global_rect().get_center()), "clickable order button")
			if order_button == null:
				continue
			var before_farm: Dictionary = _controller.work_settings.farm_marks.duplicate()
			var before_berries: Dictionary = _controller.work_settings.berry_marks.duplicate()
			await _click_at(order_button.get_global_rect().get_center())
			var overlay: Object = _controller.get("_berry_overlay")
			_check("hud_order_mode_" + str(spec[0]), not bool(_hud.call("roster_visible")) and bool(overlay.get("active")) and bool(overlay.get("farming")) == bool(spec[1]) and bool(overlay.get("erase")) == bool(spec[2]), "correct drag mode")
			_check("hud_order_no_world_edit_" + str(spec[0]), _controller.work_settings.farm_marks == before_farm and _controller.work_settings.berry_marks == before_berries, "button is not a map edit")
			_controller.call("cancel_berry_order")
			work_rect = _hud.call("management_button_rect", "work")
			await _click_at(work_rect.get_center())
		work_rect = _hud.call("management_button_rect", "work")
		await _click_at(work_rect.get_center())
		_check("hud_work_button_closes_existing_roster",
			not bool(_hud.call("roster_visible")), "roster closed")
		_hud.call("refresh_now")

		await _wait_frames(3)
		var strip_panel: PanelContainer = _hud.get_node("ColonistStripPanel") as PanelContainer
		var strip_scroll: ScrollContainer = strip_panel.find_child("Scroll", true, false) as ScrollContainer
		var second_portrait: Button = null
		for item in strip_scroll.get_node("Rows").get_children():
			if item.get_meta("colonist_id", "") == "Colonist1":
				second_portrait = item as Button
				break
		_check("hud_colonist_strip_has_second_portrait", second_portrait != null, "live second resident")
		if second_portrait != null:
			strip_scroll.ensure_control_visible(second_portrait)
			await _wait_frames(3)
		var camera_before_select: Vector2 = _controller.call("camera_position")
		var zoom_before_select: float = float(_controller.call("camera_zoom"))
		var follow_before_select: bool = bool(_controller.call("camera_follow_enabled"))
		var second_colonist_rect: Rect2 = _hud.call(
			"colonist_strip_button_rect", "Colonist1")
		await _click_at(second_colonist_rect.get_center())
		_check("hud_colonist_strip_selects_clicked_colonist",
			str(_controller.call("selected_colonist_id")) == "Colonist1",
			str(_controller.call("selected_colonist_id")) + " portrait=" + str(second_colonist_rect) + " scroller=" + str(strip_scroll.get_global_rect()))
		var camera_after_select: Vector2 = _controller.call("camera_position")
		_check("hud_colonist_selection_does_not_move_camera",
			camera_after_select.distance_to(camera_before_select) < 0.01
				and is_equal_approx(float(_controller.call("camera_zoom")), zoom_before_select)
				and bool(_controller.call("camera_follow_enabled")) == follow_before_select,
			"selection does not pan, zoom or restore follow")

		var zoom_before_strip_wheel: float = float(_controller.call("camera_zoom"))
		var strip_rect_before_scroll: Rect2 = (_hud.get_node("ColonistStripPanel") as Control).get_global_rect()
		await _wheel_at(strip_rect_before_scroll.get_center(), MOUSE_BUTTON_WHEEL_UP)
		_check("hud_colonist_strip_wheel_does_not_zoom_world",
			is_equal_approx(float(_controller.call("camera_zoom")), zoom_before_strip_wheel),
			"wheel over strip stays out of the world camera")

		# A long portrait simulates overflow without setting panel offsets
		# that normal responsive layout recalculates on every refresh.
		if second_portrait != null:
			var original_minimum: Vector2 = second_portrait.custom_minimum_size
			second_portrait.custom_minimum_size.x = strip_scroll.size.x * 1.2
			strip_scroll.scroll_horizontal = 0
			await _wait_frames(4)
			var horizontal_bar: HScrollBar = strip_scroll.get_h_scroll_bar()
			var max_scroll: float = horizontal_bar.max_value - horizontal_bar.page
			_check("hud_colonist_strip_scrolls_when_narrow", max_scroll > 0.0,
				"horizontal scroll range=%d" % int(max_scroll))
			if max_scroll > 0.0:
				strip_scroll.scroll_horizontal = int(max_scroll)
				await _wait_frames(2)
				second_colonist_rect = _hud.call("colonist_strip_button_rect", "Colonist1")
				_check("hud_colonist_strip_scroll_reveals_later_entry",
					strip_scroll.get_global_rect().has_point(second_colonist_rect.get_center()),
					"second entry reaches the visible strip")
			second_portrait.custom_minimum_size = original_minimum
		strip_scroll.scroll_horizontal = 0
		await _wait_frames(3)

	LocaleScript.set_locale(LocaleScript.ZH, false)
	_hud.call("refresh_now")
	var chinese_management_text: String = str(_hud.call("visible_text"))
	_check("hud_management_buttons_localize_chinese",
		chinese_management_text.contains("建造")
			and chinese_management_text.contains("殖民者 / 工作"),
		"Build and Colonists / Work use the existing translation table")
	_controller.call("set_simulation_paused", true)
	_hud.call("refresh_now")
	_check("hud_pause_resume_text_localizes_chinese",
		str(_hud.call("visible_text")).contains("继续"),
		"paused button is localized as Resume")
	_controller.call("set_simulation_paused", false)
	_hud.call("refresh_now")
	_check("hud_pause_text_localizes_chinese",
		str(_hud.call("visible_text")).contains("暂停"),
		"running button is localized as Pause")
	LocaleScript.set_locale(LocaleScript.EN, false)
	_hud.call("refresh_now")

	_check("hud_text_has_no_diagnostics",
		bool(PlayerTextScript.is_player_facing(str(_hud.call("visible_text")))),
		"no FPS / Explored / Path calls")
	_check("hud_research_line_named",
		str(_hud.call("visible_text")).contains("Deep Drilling"), "research line")

	# The starting policy applies to a new world only: loading a save must bring
	# its own settings back untouched.
	# The property is a typed Array[String]; an untyped literal would be refused
	# and the scene default (empty) would silently win.
	var one_job: Array[String] = ["mining"]
	_controller.set("new_game_jobs", one_job)
	var started_world: bool = bool(_controller.call("start_new_world", "mvp03c_hud_defaults"))
	await _wait_frames(6)
	var seeded: bool = int(_controller.call("work_priority_of", CARRIER,
		WorkSettingsScript.JOB_MINING)) == WorkSettingsScript.ENABLED_PRIORITY
	_check("new_world_gets_the_starting_policy", started_world and seeded,
		"mining=%d" % int(_controller.call("work_priority_of", CARRIER,
			WorkSettingsScript.JOB_MINING)))
	var no_jobs: Array[String] = []
	_controller.set("new_game_jobs", no_jobs)
	_controller.call("save_slot", "mvp03c_hud_defaults")
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_MINING, 0)
	var saved_world_time: float = float(_controller.call("simulation_time"))
	_controller.call("set_player_simulation_speed", 3.0)
	_controller.call("set_simulation_paused", true)
	_controller.set("simulation_scale", 2.0)
	var successful_load: Dictionary = _controller.call("load_slot", "mvp03c_hud_defaults")
	var restored_world_time: float = float(_controller.call("simulation_time"))
	_check("load_keeps_the_saved_policy",
		int(_controller.call("work_priority_of", CARRIER,
			WorkSettingsScript.JOB_MINING)) == WorkSettingsScript.ENABLED_PRIORITY,
		"a load does not re-seed the scene defaults")
	_check("successful_load_restores_world_time_and_resets_player_controls",
		bool(successful_load.get("ok", false))
			and is_equal_approx(restored_world_time, saved_world_time)
			and not bool(_controller.call("is_simulation_paused"))
			and is_equal_approx(float(_controller.call("player_simulation_speed")), 1.0)
			and is_equal_approx(float(_controller.get("simulation_scale")), 2.0),
		"saved world time restored; Pause off and player speed 1x; capture scale preserved")
	await _wait_frames(6)


	# The colonist card, on a job whose timing this test controls: a builder with
	# a supplied site and nothing else to do.
	_controller.call("set_colonist_work_period", 0, 0.2)
	_controller.call("select_colonist", 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_MINING, 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_RESEARCH, 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_CHOPPING, 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_HAULING, 0)
	_controller.call("choose_building", BuildingTypesScript.TYPE_WOOD_WALL)
	var placed: Dictionary = _controller.call("place_blueprint_at", WALL_SITE)
	_controller.call("toggle_architect")
	var site: String = str(placed.get("id", ""))
	_check("hud_site_placed", bool(placed.get("ok", false)), str(placed))
	# Wait on the data, not on the text: the HUD refreshes four times a second, so
	# asserting the text immediately would only be testing the refresh interval.
	var registered: bool = await _wait_until(func() -> bool:
		return not (_controller.call("construction_report") as Array).is_empty(), 300)
	_hud.call("refresh_now")
	_check("hud_site_shows_waiting", registered
		and str(_hud.call("visible_text")).contains("Wood Wall")
		and str(_hud.call("visible_text")).contains("0/2 wood")
		and str(_hud.call("visible_text")).contains("Waiting for materials"),
		"site line before materials")

	_controller.call("colony_object").call("deliver_material", site,
		ItemTypesScript.ID_WOOD_LOG, 2)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_CONSTRUCTION, 1)
	var automatic_approach: bool = await _wait_until(func() -> bool:
		var row: Dictionary = _work_row(CARRIER)
		return str(row.get("state", "")) == "moving to work" and str(row.get("job", "")) == "build"
	, 300)
	_hud.call("refresh_now")
	var automatic_text: String = str(_hud.call("visible_text"))
	var automatic_row: Dictionary = _work_row(CARRIER)
	# Match the production HUD projection: work_report carries a building record
	# id, and the visible card resolves that id to a localized building type.
	var automatic_building: Dictionary = _controller.call(
		"building_record", str(automatic_row.get("building", "")))
	automatic_row["building_type"] = str(automatic_building.get("type", ""))
	var automatic_label: String = PlayerTextScript.job_label(automatic_row)
	_check("issue50_automatic_work_move_keeps_job",
		automatic_approach and automatic_label == "Building Wood Wall"
		and automatic_text.contains(automatic_label),
		"label=%s state=%s" % [automatic_label, str(automatic_row)])
	await _shot("issue50_automatic_work_moving")
	var building: bool = await _wait_until(func() -> bool:
		return float(_controller.call("building_construction_fraction", site)) > 0.1, 1800)
	_hud.call("refresh_now")
	_check("hud_site_shows_construction",
		building and str(_hud.call("visible_text")).contains("Under construction"),
		"site line while building")
	_check("hud_site_shows_the_bill_filled",
		str(_hud.call("visible_text")).contains("2/2 wood"), "bill complete")
	_check("hud_card_shows_the_job",
		str(_hud.call("visible_text")).contains("Building Wood Wall"),
		"card job line")
	_check("hud_card_shows_the_colonist",
		str(_hud.call("visible_text")).contains("Colonist0"), "selected colonist")
	_check("hud_card_shows_priorities",
		str(_hud.call("visible_text")).contains("Jobs: building 1"), "jobs line")
	_focus(WALL_SITE, 4.0)
	await _wait_frames(8)
	await _shot("02_colonist_card_and_build_site")

	# Pause while the wall is still a fraction of a wall: turning the job off has
	# to read as "Paused" next to the percentage it stopped at.
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_CONSTRUCTION, 0)
	await _wait_frames(4)
	_hud.call("refresh_now")
	_check("hud_site_shows_paused",
		str(_hud.call("visible_text")).contains("Paused"),
		"paused status at %d%%" % int(round(float(_controller.call(
			"building_construction_fraction", site)) * 100.0)))
	_check("hud_card_back_to_idle",
		str(_hud.call("visible_text")).contains("Idle"), "card after pause")
	_check("hud_still_has_no_diagnostics",
		bool(PlayerTextScript.is_player_facing(str(_hud.call("visible_text")))),
		"after a full work cycle")
	await _shot("02b_build_site_paused")

	# Help panel.
	_hud.call("toggle_help")
	await _wait_frames(6)
	_check("hud_help_opens", bool(_hud.call("help_visible")), "help open")
	var rendered_help: String = str(_hud.call("help_text"))
	var expected_context_help: String = PlayerTextScript._t(
		"RMB: open context actions on objects; right click open ground to move")
	var expected_demolish_help: String = PlayerTextScript._t(
		"%s: demolish the building under the cursor") % PlayerTextScript._shortcut(
		"demolish_building", "X")
	_check("hud_help_lists_controls",
		rendered_help.contains(expected_context_help)
		and rendered_help.contains(expected_demolish_help)
		and bool(PlayerTextScript.is_player_facing(rendered_help)),
		"expected RMB=%s demolish=%s rendered=%s" % [
			expected_context_help, expected_demolish_help, rendered_help])
	await _shot("03_help_panel")
	_hud.call("toggle_help")
	await _wait_frames(4)
	_check("hud_help_closes", not bool(_hud.call("help_visible")), "closed")

	# The selected-colonist card must distinguish an in-flight direct move from
	# true idle through the actual world input route.
	await _run_manual_move_gui_check()

	# A successful cross-slot adoption is also a fresh player clock state.
	var switch_target: Object = WorldSaveScript.new("mvp03c_ux02b_switch_target")
	var switch_path: String = str(switch_target.call("save_path"))
	if FileAccess.file_exists(switch_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(switch_path))
	_controller.call("set_player_simulation_speed", 3.0)
	_controller.call("set_simulation_paused", true)
	_controller.set("simulation_scale", 2.0)
	var switched_ok: bool = bool(_controller.call("save_slot", "mvp03c_ux02b_switch_target"))
	_check("successful_slot_switch_resets_player_controls_only",
		switched_ok and str(_controller.call("session_slot")) == "mvp03c_ux02b_switch_target"
			and is_equal_approx(float(_controller.call("simulation_time")), 0.0)
			and not bool(_controller.call("is_simulation_paused"))
			and is_equal_approx(float(_controller.call("player_simulation_speed")), 1.0)
			and is_equal_approx(float(_controller.get("simulation_scale")), 2.0),
		"new target slot owns time zero; Pause off, speed 1x, capture scale preserved")

	# A refused pre-adoption load must leave the active slot and its clock controls
	# byte-for-byte in place. This slot is deliberately absent from the fixture.
	var missing_target: Object = WorldSaveScript.new("mvp03c_ux02b_missing_target")
	var missing_path: String = str(missing_target.call("save_path"))
	if FileAccess.file_exists(missing_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(missing_path))
	var previous_slot: String = str(_controller.call("session_slot"))
	var previous_world_time: float = float(_controller.call("simulation_time"))
	_controller.call("set_player_simulation_speed", 3.0)
	_controller.call("set_simulation_paused", true)
	_controller.set("simulation_scale", 2.0)
	var failed_load: Dictionary = _controller.call("load_slot", "mvp03c_ux02b_missing_target")
	_check("failed_pre_adoption_load_preserves_player_clock",
		not bool(failed_load.get("ok", true))
			and str(_controller.call("session_slot")) == previous_slot
			and is_equal_approx(float(_controller.call("simulation_time")), previous_world_time)
			and bool(_controller.call("is_simulation_paused"))
			and is_equal_approx(float(_controller.call("player_simulation_speed")), 3.0)
			and is_equal_approx(float(_controller.get("simulation_scale")), 2.0),
		"missing target rejected; active slot, time, pause, speed and capture multiplier preserved")
	_controller.call("set_simulation_paused", false)
	_controller.call("set_player_simulation_speed", 1.0)
	_controller.set("simulation_scale", original_capture_scale)



## Issue #113 live path: place a finished food bin in a fresh world, stock it
## through the real colony ledger, and confirm the HUD reads the storage_report
## snapshot on screen. A blueprint next to it must not add to the totals.
func _run_storage_food_world_check() -> void:
	if _hud == null:
		return
	LocaleScript.set_locale(LocaleScript.EN, false)
	var slot: String = "hud113_food_summary"
	_check("food_summary_world_started", bool(_controller.call("start_new_world", slot)), slot)
	await _wait_frames(8)
	_hud.set("guide_key", slot)
	_hud.call("bind", _controller)
	_hud.call("dismiss_guide")
	_hud.call("refresh_now")
	# A new colony has no warehouse, so the food line stays off the HUD.
	_check("food_summary_live_no_warehouse",
		not str(_hud.call("visible_text")).contains("Food in storage:"),
		"no warehouse, no food line")
	var colony: Object = _controller.call("colony_object")
	var placed: Dictionary = colony.call("place_building",
		BuildingTypesScript.TYPE_WOOD_FOOD_BIN, Vector2i(6, 6))
	var bin_id: String = str(placed.get("id", ""))
	_check("food_summary_live_bin_placed",
		bool(placed.get("ok", false)) and bin_id != "", str(placed))
	if bin_id == "":
		return
	# An empty finished warehouse is a real zero, not a hidden line.
	_hud.call("refresh_now")
	_check("food_summary_live_empty_is_zero",
		str(_hud.call("visible_text")).contains("Food in storage: 0 meals   0 berries"),
		"empty finished bin shows zero")
	colony.call("add_storage", bin_id, ItemTypesScript.ID_FOOD_MEAL, 2)
	colony.call("add_storage", bin_id, ItemTypesScript.ID_FOOD_BERRY, 3)
	# A blueprint must never contribute to the warehouse totals.
	var blueprint: Dictionary = colony.call("place_blueprint",
		BuildingTypesScript.TYPE_WOOD_FOOD_BIN, Vector2i(7, 6))
	_hud.call("refresh_now")
	var live_text: String = str(_hud.call("visible_text"))
	_check("food_summary_live_itemized_totals",
		bool(blueprint.get("ok", false))
			and live_text.contains("Food in storage: 2 meals   3 berries"),
		live_text.substr(0, 200))
	_check("food_summary_live_keeps_detail",
		live_text.contains("2 meal") and live_text.contains("3 berries"),
		"per-building detail remains alongside the summary")
	LocaleScript.set_locale(LocaleScript.ZH, false)
	_hud.call("refresh_now")
	_check("food_summary_live_localizes_chinese",
		str(_hud.call("visible_text")).contains("仓库内食物：2 份餐食   3 浆果"),
		str(_hud.call("visible_text")).substr(0, 200))
	await _shot("10_food_storage_summary_zh")
	LocaleScript.set_locale(LocaleScript.EN, false)


## Issue #114 live path: a real cookstove with no input in storage must tell the
## player which material is short and how much one batch needs, then keep the
## batch-paused / remaining wording when the order is paused.
func _run_input_wait_world_check() -> void:
	if _hud == null:
		return
	LocaleScript.set_locale(LocaleScript.EN, false)
	var slot: String = "hud114_input_wait"
	_check("input_wait_world_started", bool(_controller.call("start_new_world", slot)), slot)
	await _wait_frames(8)
	_hud.set("guide_key", slot)
	_hud.call("bind", _controller)
	_hud.call("dismiss_guide")
	var colony: Object = _controller.call("colony_object")
	var placed: Dictionary = colony.call("place_building",
		BuildingTypesScript.TYPE_WOOD_COOKSTOVE, Vector2i(6, 6))
	var stove_id: String = str(placed.get("id", ""))
	_check("input_wait_stove_placed",
		bool(placed.get("ok", false)) and stove_id != "", str(placed))
	if stove_id == "":
		return
	# An enabled batch with no berries in any storage is genuinely waiting.
	_controller.call("command_set_production", stove_id, true, 1)
	_hud.call("refresh_now")
	var report: Array = _controller.call("production_report") as Array
	var row: Dictionary = {}
	for entry_v in report:
		var entry: Dictionary = entry_v as Dictionary
		if str(entry.get("id", "")) == stove_id:
			row = entry
			break
	var recipes := preload("res://scripts/world/recipe_types.gd")
	var expected_batch: int = recipes.input_count(recipes.RECIPE_BERRY_MEAL)
	var wait_text := "waiting for berries: 0 in storage, %d needed per batch" % expected_batch
	_check("input_wait_report_status", str(row.get("status", "")) == "waiting for input" \
		and int(row.get("input_count", 0)) == expected_batch,
		JSON.stringify(row))
	_hud.call("refresh_now")
	var sites: String = str(_hud.call("visible_text"))
	_check("input_wait_live_names_stock_and_batch",
		sites.contains(wait_text),
		sites.substr(0, 260))
	LocaleScript.set_locale(LocaleScript.ZH, false)
	_hud.call("refresh_now")
	_check("input_wait_live_localizes_chinese",
		str(_hud.call("visible_text")).contains("等待 浆果：库存 0，每批需 %d" % expected_batch),
		str(_hud.call("visible_text")).substr(0, 260))
	LocaleScript.set_locale(LocaleScript.EN, false)
	# Pausing the batch must switch to the pause wording, not the wait detail.
	_controller.call("command_set_production", stove_id, false)
	_hud.call("refresh_now")
	sites = str(_hud.call("visible_text"))
	_check("input_wait_live_pause_keeps_semantics",
		sites.contains("Batch paused · 1 left")
			and not sites.contains(wait_text),
		sites.substr(0, 260))


## Exercise the production mouse path in a real window. Headless runs retain the
## wording assertions above; GUI runs additionally select and move a colonist.
func _run_manual_move_gui_check() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var colonist: Node2D = _controller.get_node_or_null("Colonists/Colonist0") as Node2D
	if colonist == null:
		_check("issue50_gui_colonist_present", false, "Colonist0")
		return
	var start_tile: Vector2i = colonist.call("world_tile")
	# The preceding build-site shot uses a different camera anchor. At 900x600
	# that can leave the actor under the left HUD, where a click must not select.
	# Frame the actor and its eastward destination in the open world instead.
	_focus(start_tile - Vector2i(3, 4), 2.0)
	await _wait_frames(4)
	var goal_tile: Vector2i = _find_open_move_tile(start_tile)
	_check("issue50_gui_open_move_goal_found", goal_tile != Vector2i(-1, -1), str(goal_tile))
	if goal_tile == Vector2i(-1, -1):
		return

	# Move the selection away first; the real left click must select Colonist0.
	_controller.call("select_colonist", 1)
	var colonist_screen: Vector2 = get_viewport().get_canvas_transform() * colonist.global_position
	await _click_mouse_at(colonist_screen, MOUSE_BUTTON_LEFT)
	await _wait_frames(2)
	_check("issue50_real_left_click_selects_colonist",
		int(_controller.call("selected_colonist_index")) == 0,
		"selected=%d" % int(_controller.call("selected_colonist_index")))

	await _shot("issue50_selected_before_move")
	var goal_world: Vector2 = ExplorationScript.tile_center_world(goal_tile)
	var goal_screen: Vector2 = get_viewport().get_canvas_transform() * goal_world
	await _click_mouse_at(goal_screen, MOUSE_BUTTON_RIGHT)
	var entered_manual_move: bool = await _wait_until(func() -> bool:
		return str(_work_row(CARRIER).get("state", "")) == "manual moving"
	, 180)
	_hud.call("refresh_now")
	var moving_text: String = str(_hud.call("visible_text"))
	var moving_row: Dictionary = _work_row(CARRIER)
	var moving_label: String = PlayerTextScript.job_label(moving_row)
	var moving_detail: String = PlayerTextScript.colonist_detail(moving_row)
	var moving_card_text: String = str(_hud.call("_colonist_text"))
	_check("issue50_selected_colonist_card_shows_manual_move",
		moving_card_text.contains(CARRIER) and moving_card_text.contains("Walking")
		and moving_card_text.contains("Manual move"),
		moving_card_text.replace("\n", " | "))
	_check("issue50_real_right_click_starts_manual_move",
		entered_manual_move and str(_controller.call("selected_colonist_id")) == CARRIER,
		"selected=%s row=%s" % [str(_controller.call("selected_colonist_id")), str(moving_row)])
	_check("issue50_gui_shows_walking_and_manual_move",
		moving_label == "Walking" and moving_detail.contains("Manual move")
		and not moving_detail.contains("construction disabled")
		and moving_text.contains(moving_label) and moving_text.contains("Manual move"),
		"label=%s detail=%s visible=%s" % [
			moving_label, moving_detail, moving_text.replace("\n", " | ")])
	await _shot("issue50_manual_moving")

	var reached_goal: bool = await _wait_until(func() -> bool:
		return not bool(colonist.get("has_move_target"))
	, 2400)
	_hud.call("refresh_now")
	var final_row: Dictionary = _work_row(CARRIER)
	var final_text: String = str(_hud.call("visible_text"))
	var final_label: String = PlayerTextScript.job_label(final_row)
	var final_detail: String = PlayerTextScript.colonist_detail(final_row)
	var final_card_text: String = str(_hud.call("_colonist_text"))
	_check("issue50_selected_colonist_card_returns_to_idle",
		final_card_text.contains(CARRIER) and final_card_text.contains("Idle")
		and not final_card_text.contains("Manual move"),
		final_card_text.replace("\n", " | "))
	var arrived_at_goal: bool = colonist.call("world_tile") == goal_tile
	_check("issue50_manual_move_returns_to_idle",
		reached_goal and arrived_at_goal and str(final_row.get("state", "")) == "idle"
		and final_label == "Idle" and not final_detail.contains("Manual move")
		and final_text.contains(final_label),
		"reached=%s arrived=%s goal=%s actual=%s label=%s detail=%s row=%s" % [
			str(reached_goal), str(arrived_at_goal), str(goal_tile),
			str(colonist.call("world_tile")), final_label, final_detail, str(final_row)])
	await _shot("issue50_manual_move_idle")


func _find_open_move_tile(start_tile: Vector2i) -> Vector2i:
	_controller.call("debug_set_camera_zoom", 2.0)
	var canvas: Transform2D = get_viewport().get_canvas_transform()
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	for distance in range(6, 13):
		for dy in [-2, -1, 0, 1, 2]:
			var tile: Vector2i = start_tile + Vector2i(distance, dy)
			var screen: Vector2 = canvas * ExplorationScript.tile_center_world(tile)
			if screen.x < 430.0 or screen.x > viewport_size.x - 24.0:
				continue
			if screen.y < 100.0 or screen.y > viewport_size.y - 150.0:
				continue
			var payload: Dictionary = _controller.call("context_actions_at_screen", screen)
			var target: Dictionary = payload.get("target", {}) as Dictionary
			if str(target.get("kind", "")) != "tile":
				continue
			if not bool(target.get("visible", false)) or not bool(target.get("walkable", false)):
				continue
			if not bool(_controller.call("is_tile_walkable", tile)):
				continue
			var path: Dictionary = _controller.call("find_path", start_tile, tile)
			if bool(path.get("ok", false)):
				return tile
	return Vector2i(-1, -1)


func _work_row(colonist_id: String) -> Dictionary:
	for row_v in (_controller.call("work_report") as Array):
		var row: Dictionary = row_v as Dictionary
		if str(row.get("id", "")) == colonist_id:
			return row
	return {}


func _click_mouse_at(point: Vector2, index: MouseButton) -> void:
	for pressed in [true, false]:
		var event: InputEventMouseButton = InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = index
		event.pressed = bool(pressed)
		if pressed:
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if index == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		get_viewport().push_input(event, true)
		await get_tree().process_frame


# ------------------------------------------------------------------- helpers

## The guide memory is user-level UI state, not save data: deleting it is how a
## test asks "what does a player who has never seen this see?".
func _clear_guide_memory() -> void:
	for path in ["user://player_guide_seen.json", "user://player_guide_progress.json"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


func _focus(tile: Vector2i, zoom: float = 1.0) -> void:
	_controller.call("debug_move_camera",
		ExplorationScript.tile_center_world(tile))
	_controller.call("debug_set_camera_zoom", zoom)


## Send real mouse input through the viewport, never call a Button signal.
func _click_at(point: Vector2) -> void:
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


func _wheel_at(point: Vector2, direction: MouseButton) -> void:
	# A synthetic wheel press with no matching release leaves the viewport's
	# mouse-button state latched, so every later synthetic click is swallowed.
	# Send the complete press/release pair like a real wheel event.
	for pressed in [true, false]:
		var event: InputEventMouseButton = InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = direction
		event.pressed = bool(pressed)
		get_viewport().push_input(event, true)
		await get_tree().process_frame


func _shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	var err: int = img.save_png(path)
	_check("shot_%s" % tag, err == OK, path)


func _check(name: String, ok: bool, detail: String = "") -> void:
	(_report["checks"] as Dictionary)[name] = {"ok": ok, "detail": detail}
	if ok:
		print("[PASS] %s %s" % [name, detail])
	else:
		print("[FAIL] %s %s" % [name, detail])


func _all_checks_ok() -> bool:
	for key in (_report["checks"] as Dictionary).keys():
		if not bool((_report["checks"] as Dictionary)[key].get("ok", false)):
			return false
	return true


func _print_summary(tag: String) -> void:
	var total: int = (_report["checks"] as Dictionary).size()
	var passed: int = 0
	for key in (_report["checks"] as Dictionary).keys():
		if bool((_report["checks"] as Dictionary)[key].get("ok", false)):
			passed += 1
	print("[%s_RESULT] ok=%s passed=%d/%d mode=%s" % [
		tag, str(bool(_report["ok"])), passed, total, _mode])


func _setup_probe(speed: float) -> void:
	_controller.call("set_simulation_paused", true)
	var started: bool = bool(_controller.call("start_new_world", PROBE_SLOT))
	_check("speed_%d_fresh_world" % int(speed), started, PROBE_SLOT)
	await _wait_frames(2)
	# Fixture writes and ecology updates require the plant owner chunk to
	# be active. These streamer queries take chunk coordinates, not world tiles.
	var probe_chunk: Vector2i = ChunkCoordsScript.world_to_chunk(PROBE_PLANT)
	var probe_chunk_active: bool = await _wait_until(func() -> bool:
		return bool(_controller.call("chunk_active", probe_chunk)), 180)
	_check("speed_%d_plant_chunk_active" % int(speed), probe_chunk_active,
		"chunk=%s" % str(probe_chunk))
	if not probe_chunk_active:
		return
	_controller.call("set_simulation_paused", true)
	_controller.set("simulation_scale", 1.0)
	_controller.call("set_player_simulation_speed", speed)
	# Disable automatic jobs so the scheduler cannot move the two probe
	# colonists while their manual commands are measured.
	var jobs: Array = [WorkSettingsScript.JOB_MINING, WorkSettingsScript.JOB_RESEARCH,
		WorkSettingsScript.JOB_CHOPPING, WorkSettingsScript.JOB_HAULING,
		WorkSettingsScript.JOB_CONSTRUCTION]
	var ids: Array = _controller.call("colonist_ids") as Array
	for id_v in ids:
		for job_v in jobs:
			_controller.call("set_work_priority", str(id_v), str(job_v), 0)
		# Mid-range needs stay away from the eat/rest thresholds for this short
		# probe, so the measured drain is the plain per-second drain.
		_controller.call("debug_set_food", str(id_v), 50.0)
		_controller.call("debug_set_energy", str(id_v), 50.0)
	# Colonist 1 walks a long, unobstructed line. A reduced movement speed keeps
	# the furthest sample far short of the target, so no arrival clamp can hide
	# a missing multiplier.
	var move_start: Vector2 = (_controller.call("colonist_positions") as Array)[PROBE_MOVE_COLONIST] as Vector2
	var move_target: Vector2 = move_start + Vector2(0.0, float(ChunkCoordsScript.TILE_SIZE) * 12.0)
	_controller.call("set_colonist_speed", PROBE_MOVE_COLONIST, 12.0)
	_controller.call("select_colonist", PROBE_MOVE_COLONIST)
	var move_ok: bool = bool(_controller.call("command_selected_move", move_target))
	_check("speed_%d_move_command" % int(speed), move_ok,
		"start=%s target=%s" % [str(move_start), str(move_target)])
	# Colonist 0 mines one staged iron tile from an adjacent standing position.
	var ore_ok: bool = bool(_controller.call("debug_set_surface_ore", PROBE_ORE,
		SurfaceOreScript.ORE_IRON, 255))
	var worker_pos: Vector2 = ExplorationScript.tile_center_world(PROBE_WORKER_TILE)
	_controller.call("debug_move_colonist_keep_work", PROBE_WORK_COLONIST, worker_pos)
	_controller.call("set_colonist_work_period", PROBE_WORK_COLONIST, PROBE_WORK_PERIOD)
	_controller.call("select_colonist", PROBE_WORK_COLONIST)
	var work_ok: bool = bool(_controller.call("command_selected_mine", PROBE_ORE))
	_check("speed_%d_work_command" % int(speed), ore_ok and work_ok,
		"ore_staged=%s mine=%s chunk_active=%s chunk_cached=%s" % [
			str(ore_ok), str(work_ok),
			str(_controller.call("chunk_active", ChunkCoordsScript.world_to_chunk(PROBE_ORE))),
			str(_controller.call("chunk_cached", ChunkCoordsScript.world_to_chunk(PROBE_ORE)))])
	var plant_ok: bool = bool(_controller.call("debug_set_plant", PROBE_PLANT,
		PlantTypesScript.WILD, 4.0, true))
	_check("speed_%d_plant_fixture" % int(speed), plant_ok, str(PROBE_PLANT))
	if move_ok:
		_report["probe_move_target_%d" % int(speed)] = move_target


func _probe_snapshot() -> Dictionary:
	var positions: Array = _controller.call("colonist_positions") as Array
	var ore: Dictionary = _controller.call("surface_ore_info", PROBE_ORE) as Dictionary
	var ground: Dictionary = _controller.call("ground_items_at", PROBE_ORE) as Dictionary
	var ground_count: int = 0
	for stack_v in (ground.get("items", []) as Array):
		ground_count += int((stack_v as Dictionary).get("count", 0))
	var food_rows: Array = _controller.call("food_report") as Array
	var energy_rows: Array = _controller.call("energy_report") as Array
	var plant: Dictionary = _controller.call("plant_info", PROBE_PLANT) as Dictionary
	var worker: Object = _controller.call("colonist_node", PROBE_WORK_COLONIST) as Object
	return {
		"time": float(_controller.call("simulation_time")),
		"move": positions[PROBE_MOVE_COLONIST] as Vector2,
		"ore": int(ore.get("remaining", -1)),
		"ground": ground_count,
		"food": float((food_rows[PROBE_WORK_COLONIST] as Dictionary).get("food", -1.0)),
		"energy": float((energy_rows[PROBE_WORK_COLONIST] as Dictionary).get("energy", -1.0)),
		"biomass": float(plant.get("biomass", -1.0)),
		"work_fraction": float(worker.call("work_progress_fraction")) if worker != null else -1.0,
	}


func _advance_probe_frames(count: int) -> void:
	for i in count:
		_controller.call("_advance_simulation", PROBE_FRAME_DELTA)


func _probe_delta(base: Dictionary, after: Dictionary) -> Dictionary:
	return {
		"time": float(after.get("time", 0.0)) - float(base.get("time", 0.0)),
		"move": float((base.get("move", Vector2.ZERO) as Vector2).distance_to(
			after.get("move", Vector2.ZERO) as Vector2)),
		"ore": float(base.get("ore", 0)) - float(after.get("ore", 0)),
		"ground": float(after.get("ground", 0)) - float(base.get("ground", 0)),
		"food": float(base.get("food", 0.0)) - float(after.get("food", 0.0)),
		"energy": float(base.get("energy", 0.0)) - float(after.get("energy", 0.0)),
		"biomass": float(after.get("biomass", 0.0)) - float(base.get("biomass", 0.0)),
	}


func _run_speed_sample(speed: float) -> Dictionary:
	var tag: String = "speed_%d" % int(speed)
	await _setup_probe(speed)
	var base: Dictionary = _probe_snapshot()
	_controller.call("set_simulation_paused", false)
	_advance_probe_frames(PROBE_FRAMES)
	_controller.call("set_simulation_paused", true)
	# Isolate simulation-rate correctness from round-robin chunk service
	# latency. Run the same production ecology path over active chunks at the
	# exact sampled world_time, without advancing the clock.
	var probe_chunk: Vector2i = ChunkCoordsScript.world_to_chunk(PROBE_PLANT)
	var probe_chunk_active: bool = bool(_controller.call("chunk_active", probe_chunk))
	_check("%s_plant_chunk_active_at_sample" % tag, probe_chunk_active,
		"chunk=%s" % str(probe_chunk))
	if probe_chunk_active:
		_controller.call("debug_advance_ecology", 0.0, true)
	var after: Dictionary = _probe_snapshot()
	var delta: Dictionary = _probe_delta(base, after)
	_check("%s_clock" % tag,
		is_equal_approx(float(delta["time"]), float(PROBE_FRAMES) * PROBE_FRAME_DELTA * speed),
		"speed=%dx frames=%d delta=%.4f expected=%.4f" % [
			int(speed), PROBE_FRAMES, float(delta["time"]),
			float(PROBE_FRAMES) * PROBE_FRAME_DELTA * speed])
	var target: Vector2 = _report.get("probe_move_target_%d" % int(speed), Vector2.ZERO) as Vector2
	_check("%s_move_not_clamped" % tag,
		target == Vector2.ZERO \
			or (after["move"] as Vector2).distance_to(target) > 4.0,
		"speed=%dx end=%s target=%s" % [int(speed), str(after["move"]), str(target)])
	return {"base": base, "after": after, "delta": delta, "speed": speed}


func _run_speed_behavior() -> void:
	var samples: Dictionary = {}
	for speed_v in [1.0, 2.0, 3.0]:
		samples[int(speed_v)] = await _run_speed_sample(speed_v)
	var d1: Dictionary = (samples[1] as Dictionary).get("delta", {}) as Dictionary
	var d2: Dictionary = (samples[2] as Dictionary).get("delta", {}) as Dictionary
	var d3: Dictionary = (samples[3] as Dictionary).get("delta", {}) as Dictionary
	_check("behavior_clock_is_1_2_3",
		is_equal_approx(float(d2["time"]), 2.0 * float(d1["time"]))
			and is_equal_approx(float(d3["time"]), 3.0 * float(d1["time"])),
		"sim_time 1x=%.3f 2x=%.3f 3x=%.3f" % [
			float(d1["time"]), float(d2["time"]), float(d3["time"])])
	# Movement is linear before arrival; allow one frame of quantisation on the
	# ratio, but require a clearly increasing displacement at every step.
	var m1: float = float(d1["move"])
	var m2: float = float(d2["move"])
	var m3: float = float(d3["move"])
	_check("behavior_movement_scales_with_speed",
		m1 > 1.0 and m2 > m1 * 1.6 and m3 > m2 * 1.25
			and absf(m2 / maxf(m1, 0.0001) - 2.0) < 0.45
			and absf(m3 / maxf(m1, 0.0001) - 3.0) < 0.75,
		"displacement 1x=%.2f 2x=%.2f 3x=%.2f" % [m1, m2, m3])
	# Work output is whole ore units per completed cycle. Require the count to
	# track the simulated work time and the ground stack to match it exactly,
	# so a duplicate cycle or a lost output cannot be hidden by a ratio.
	for speed_v in [1, 2, 3]:
		var d: Dictionary = (samples[speed_v] as Dictionary).get("delta", {}) as Dictionary
		var expected_cycles: int = int(floorf(float(d["time"]) / PROBE_WORK_PERIOD + 0.001))
		var consumed: int = int(d["ore"])
		var ground: int = int(d["ground"])
		_check("behavior_work_cycles_%dx" % speed_v,
			consumed > 0 and absf(float(consumed - expected_cycles)) <= 1.0
				and ground == consumed,
			"speed=%dx sim=%.3f cycles=%d expected=%d ore_consumed=%d ground_added=%d" % [
				speed_v, float(d["time"]), consumed, expected_cycles, consumed, ground])
	var w1: float = float(d1["ore"])
	var w2: float = float(d2["ore"])
	var w3: float = float(d3["ore"])
	_check("behavior_work_output_scales_with_speed",
		w2 > w1 and w3 > w2 and w2 >= w1 * 1.7 and w3 >= w1 * 2.6,
		"ore units 1x=%d 2x=%d 3x=%d" % [int(w1), int(w2), int(w3)])
	var f1: float = float(d1["food"])
	var f2: float = float(d2["food"])
	var f3: float = float(d3["food"])
	var e1: float = float(d1["energy"])
	var e2: float = float(d2["energy"])
	var e3: float = float(d3["energy"])
	_check("behavior_needs_scale_with_speed",
		f1 > 0.0 and e1 > 0.0
			and absf(f2 / maxf(f1, 0.000001) - 2.0) < 0.05
			and absf(f3 / maxf(f1, 0.000001) - 3.0) < 0.05
			and absf(e2 / maxf(e1, 0.000001) - 2.0) < 0.05
			and absf(e3 / maxf(e1, 0.000001) - 3.0) < 0.05,
		"food 1x=%.6f 2x=%.6f 3x=%.6f energy 1x=%.6f 2x=%.6f 3x=%.6f" % [
			f1, f2, f3, e1, e2, e3])
	# Ecology only samples on a 0.25s simulation-time threshold, so a sample
	# can lag the wall-frame total by up to one tick at that speed. The closed
	# form growth still has to track simulated time within that bound.
	var rate: float = PlantTypesScript.regrow_rate(PlantTypesScript.WILD)
	var b1: float = float(d1["biomass"])
	var b2: float = float(d2["biomass"])
	var b3: float = float(d3["biomass"])
	# Ecology samples on a 0.25s threshold and a round-robin chunk budget, so a
	# sample can lag the frame total. Require real biomass growth, ordering by
	# simulated time, and that no sample grew faster than the closed-form rate
	# applied to its own simulated time.
	_check("behavior_ecology_grows_with_simulated_time",
		b1 > 0.0 and b2 > b1 and b3 > b2
			and b1 <= rate * float(d1["time"]) + 0.01
			and b2 <= rate * float(d2["time"]) + 0.01
			and b3 <= rate * float(d3["time"]) + 0.01
			and b3 >= b1 * 2.0,
		"biomass 1x=%.3f 2x=%.3f 3x=%.3f regrow_rate=%.3f sim=%.1f/%.1f/%.1f" % [
			b1, b2, b3, rate, float(d1["time"]), float(d2["time"]), float(d3["time"])])
	await _run_pause_behavior()
	_report["ok"] = _all_checks_ok()
	var total: int = (_report["checks"] as Dictionary).size()
	var passed: int = 0
	for key in (_report["checks"] as Dictionary).keys():
		if bool((_report["checks"] as Dictionary)[key].get("ok", false)):
			passed += 1
	var code: int = RegressionResultScript.finish(total, passed, total - passed,
		bool(_report["ok"]) and total > 0)
	get_tree().quit(code)


func _run_pause_behavior() -> void:
	await _setup_probe(2.0)
	_controller.call("set_simulation_paused", true)
	var before: Dictionary = _probe_snapshot()
	_advance_probe_frames(12)
	var frozen: Dictionary = _probe_snapshot()
	_check("pause_freezes_clock_and_all_consumers",
		is_equal_approx(float(frozen["time"]), float(before["time"]))
			and (frozen["move"] as Vector2).distance_to(before["move"] as Vector2) < 0.0001
			and int(frozen["ore"]) == int(before["ore"])
			and absf(float(frozen["work_fraction"]) - float(before["work_fraction"])) < 0.0001
			and absf(float(frozen["food"]) - float(before["food"])) < 0.000001
			and absf(float(frozen["energy"]) - float(before["energy"])) < 0.000001
			and absf(float(frozen["biomass"]) - float(before["biomass"])) < 0.0001,
		"paused 12 frames: time=%.4f->%.4f move=%s->%s ore=%d->%d food=%.6f->%.6f energy=%.6f->%.6f biomass=%.3f->%.3f" % [
			float(before["time"]), float(frozen["time"]),
			str(before["move"]), str(frozen["move"]),
			int(before["ore"]), int(frozen["ore"]),
			float(before["food"]), float(frozen["food"]),
			float(before["energy"]), float(frozen["energy"]),
			float(before["biomass"]), float(frozen["biomass"])])
	_controller.call("set_simulation_paused", false)
	_advance_probe_frames(PROBE_FRAMES)
	_controller.call("set_simulation_paused", true)
	var resumed: Dictionary = _probe_snapshot()
	_check("resume_restarts_all_consumers",
		float(resumed["time"]) > float(frozen["time"])
			and (resumed["move"] as Vector2).distance_to(frozen["move"] as Vector2) > 1.0
			and int(resumed["ore"]) < int(frozen["ore"])
			and float(resumed["food"]) < float(frozen["food"])
			and float(resumed["energy"]) < float(frozen["energy"])
			and float(resumed["biomass"]) > float(frozen["biomass"]),
		"resumed %d frames: time=%.4f->%.4f ore=%d->%d food=%.6f->%.6f biomass=%.3f->%.3f" % [
			PROBE_FRAMES, float(frozen["time"]), float(resumed["time"]),
			int(frozen["ore"]), int(resumed["ore"]),
			float(frozen["food"]), float(resumed["food"]),
			float(frozen["biomass"]), float(resumed["biomass"])])


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 600) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false
