extends Node

## MVP-05B verification driver: wood workshop, planks and the production order.
##
## Modes (pass after "--"):
##   full     deterministic headless suite (tables, ledger, real work, faults, saves)
##   prepare  build a stored world with a running order, save it, write expectations
##   verify   fresh process: --uf-autoload-save --uf-save-slot=<slot>
##   site_prepare / site_verify   restart mid-delivery with slot mvp05b_production
##   storehouse    produce, store and build (with a shot prefix, place through the UI)
##   site_queue    blocked blueprints must not starve later work
##   site_edges    supply contention, cancellation, failure and blocked routes
##   carrier_prepare / carrier_verify
##            two-process regression where Colonist1 holds the input and the
##            higher-priority-ordered Colonist0 must not take the produce job
##   status_one_log
##            one real log drives the HUD through fetch, carry and work states
##   logistics_negative
##            storage refusal/unreachable and unreachable-workshop, each must
##            keep the log and let the order recover afterwards
##   multi_storage
##            two loaded crates: the nearer route is blocked, the farther one
##            stays reachable, and real dispatch must fetch from the far crate
##   storage_scan
##            nine loaded crates: the eight stable-id-prefix crates are blocked,
##            so only a fair per-pass scan can reach the ninth and produce
##   workshop_fair
##            two workshops under one global candidate cap: the first owns eight
##            blocked crates, the second a reachable one, and fair allocation
##            must still let the second bench fetch and produce
##   workshop_single_crate
##            two workshops but only one loaded crate and two production
##            workers: the crate must be offered to a single bench, so the two
##            workers cannot race for the same box
##   workshop_overflow
##            nine runnable workshops against a cap of eight: the first eight
##            own blocked crates and only the ninth is reachable, so the bench
##            window itself has to rotate for it to be measured at all
##   workshop_tail_window
##            one bench owning six blocked crates and a second bench with a
##            reachable one: the crates of one bench must not ride along in the
##            same pass, or they fill the measurement window that the second
##            bench needs
##   colonist_label
##            selected colonist card must name the production leg, not a bare
##            "Walking"/"Working"
##   gui      real windowed mouse/keyboard walkthrough with screenshots
##
## The invariant is the same sum the storage slice uses, extended by the one
## transformation this slice introduces:
##   ground + cargo + storage + blueprint.delivered
##   wood.log:  - (logs consumed by a committed recipe)
##   wood.plank: + (planks produced by a committed recipe)
## Explicit production is the ONLY log -> plank conversion, so every check below
## compares both item totals against a counted number of committed outputs
## instead of trusting one ledger to describe the others.

const ArchitectInput = preload("res://scripts/dev/architect_input.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const RecipeTypesScript = preload("res://scripts/world/recipe_types.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")
const Text = preload("res://scripts/ui/player_text.gd")

const SLOT: String = "mvp05b_production"
const CARRIER_SLOT: String = "mvp05b_carrier_recovery"
const STATUS_SLOT: String = "mvp05b_status_one_log"
const NEGATIVE_SLOT: String = "mvp05b_logistics_negative"
const MULTI_SLOT: String = "mvp05b_multi_storage"
const LABEL_SLOT: String = "mvp05b_colonist_label"
const SCAN_SLOT: String = "mvp05b_storage_scan"
const FAIR_SLOT: String = "mvp05b_workshop_fair"
const SINGLE_SLOT: String = "mvp05b_workshop_single_crate"
const OVERFLOW_SLOT: String = "mvp05b_workshop_overflow"
const TAIL_SLOT: String = "mvp05b_workshop_tail_window"
const CARRIER: String = "Colonist0"
const SECOND: String = "Colonist1"
const SEED: int = 10
const WORK_PERIOD: float = 0.12
const SHOT_ZOOM: float = 5.0
const RECIPE: String = RecipeTypesScript.RECIPE_PLANK
const RESTART_REPORT_PATH: String = "user://mvp05b_production_restart_report.json"
const CARRIER_REPORT_PATH: String = "user://mvp05b_carrier_recovery_report.json"

## Candidate origins, tried in order: world generation decides which tiles are
## buildable, so a fixed coordinate would make the suite depend on the seed.
const WORKSHOP_ORIGINS: Array[Vector2i] = [
	Vector2i(8, 6), Vector2i(10, 6), Vector2i(6, 8), Vector2i(4, 6),
	Vector2i(10, 10), Vector2i(6, 4), Vector2i(12, 10), Vector2i(4, 10)]
const STORAGE_ORIGINS: Array[Vector2i] = [
	Vector2i(12, 6), Vector2i(14, 6), Vector2i(6, 12), Vector2i(14, 10),
	Vector2i(10, 4), Vector2i(4, 12), Vector2i(12, 12), Vector2i(2, 8)]

var _controller: Node = null
var _mode: String = "full"
var _shot_prefix: String = ""
var _requested_window: Vector2i = Vector2i.ZERO
var _report: Dictionary = {"checks": {}, "ok": false}
const GUI_PILE: int = 14
const GUI_STORAGE_SEED: int = 1
var _transform_checks: int = 0


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		var text: String = str(arg)
		if text.begins_with("--uf-production-mode="):
			_mode = text.trim_prefix("--uf-production-mode=")
		elif text.begins_with("--uf-hud-shot-prefix="):
			_shot_prefix = text.trim_prefix("--uf-hud-shot-prefix=")
		elif text.begins_with("--uf-hud-window="):
			_requested_window = _parse_size(text.trim_prefix("--uf-hud-window="))
	_report["mode"] = _mode
	_controller = get_parent()
	call_deferred("_dispatch")


func _dispatch() -> void:
	match _mode:
		"prepare":
			await _run_prepare()
		"verify":
			await _run_verify()
		"carrier_prepare":
			await _run_carrier_prepare()
		"carrier_verify":
			await _run_carrier_verify()
		"status_one_log":
			await _run_status_one_log()
		"workshop_menu_fog":
			await _run_pause_checks()
		"workshop_staffing_hint":
			await _run_workshop_staffing_hint()
		"logistics_negative":
			await _run_logistics_negative()
		"multi_storage":
			await _run_multi_storage()
		"storage_scan":
			await _run_storage_scan()
		"workshop_fair":
			await _run_workshop_fair()
		"workshop_single_crate":
			await _run_workshop_single_crate()
		"workshop_overflow":
			await _run_workshop_overflow()
		"workshop_onward_fair":
			await _run_workshop_onward_fair()
		"workshop_tail_window":
			await _run_workshop_tail_window()
		"colonist_label":
			await _run_colonist_label()
		"storehouse":
			await _run_storehouse_consumer_checks()
		"industrial_restock":
			await _run_industrial_restock()
		"site_ground_bill":
			await _run_construction_checks()
		"industrial_haul_role":
			await _run_haul_role()
		"industrial_role_stock":
			await _run_role_stock()
		"industrial_materials":
			await _run_industrial_materials()
		"site_queue":
			await _run_site_queue()
		"site_edges":
			await _run_site_edges()
		"site_prepare":
			await _run_storehouse_consumer_checks(true)
		"site_verify":
			await _verify_site_delivery()
		"gui":
			await _run_gui()
		_:
			await _run_full()
	# A chunk generation still queued on the WorkerThreadPool blocks engine
	# shutdown: quitting immediately after an autoload load hangs the process on
	# Windows. Drain the queue first (same rule the other drivers use).
	await _wait_frames(60)
	_report["ok"] = _all_checks_ok()
	var code: int = RegressionResultScript.finish(
		(_report["checks"] as Dictionary).size(), _passed_count(),
		(_report["checks"] as Dictionary).size() - _passed_count(), bool(_report["ok"]))
	get_tree().quit(code)


# ------------------------------------------------------------------ headless

func _run_full() -> void:
	_run_config_checks()
	_run_ledger_checks()
	_run_work_settings_checks()
	await _run_construction_checks()
	await _run_production_loop()
	await _run_pause_checks()
	await _run_fault_checks()
	await _run_contention_checks()
	await _run_haul_back_checks()
	await _run_storehouse_consumer_checks()
	await _run_industrial_materials()
	await _run_site_edges()
	await _run_site_queue()
	await _run_persistence_checks()


## Pure data: the tables that describe "a log becomes a plank at a workshop".
func _run_config_checks() -> void:
	_check("plank_is_a_real_item_id", ItemTypesScript.is_valid_id(ItemTypesScript.ID_WOOD_PLANK))
	_check("plank_id_is_stable", ItemTypesScript.ID_WOOD_PLANK == "wood.plank")
	_check("workshop_is_placeable",
		BuildingTypesScript.is_placeable(BuildingTypesScript.TYPE_WOOD_WORKSHOP))
	_check("workshop_is_function_category",
		str(BuildingTypesScript.category(BuildingTypesScript.TYPE_WOOD_WORKSHOP)) == "function")
	_check("workshop_blocks_movement",
		bool(BuildingTypesScript.blocks_movement(BuildingTypesScript.TYPE_WOOD_WORKSHOP)))
	_check("workshop_is_production_type",
		BuildingTypesScript.is_production_type(BuildingTypesScript.TYPE_WOOD_WORKSHOP))
	_check("workshop_names_the_recipe",
		BuildingTypesScript.production_recipe(BuildingTypesScript.TYPE_WOOD_WORKSHOP) == RECIPE)
	_check("bench_is_not_production",
		not BuildingTypesScript.is_production_type(BuildingTypesScript.TYPE_RESEARCH_BENCH))
	_check("recipe_is_known", RecipeTypesScript.is_known(RECIPE))
	_check("recipe_belongs_to_the_workshop",
		RecipeTypesScript.building_of(RECIPE) == BuildingTypesScript.TYPE_WOOD_WORKSHOP)
	_check("recipe_input_is_one_log",
		RecipeTypesScript.input_item(RECIPE) == ItemTypesScript.ID_WOOD_LOG
		and RecipeTypesScript.input_count(RECIPE) == 1)
	_check("recipe_output_is_one_plank",
		RecipeTypesScript.output_item(RECIPE) == ItemTypesScript.ID_WOOD_PLANK
		and RecipeTypesScript.output_count(RECIPE) == 1)
	_check("recipe_has_a_prototype_duration",
		RecipeTypesScript.seconds_of(RECIPE) > 0.0 and RecipeTypesScript.seconds_of(RECIPE) <= 60.0,
		str(RecipeTypesScript.seconds_of(RECIPE)))
	_check("workshop_bill_is_logs_only",
		BuildingTypesScript.build_materials(BuildingTypesScript.TYPE_WOOD_WORKSHOP).keys()
			== [ItemTypesScript.ID_WOOD_LOG])
	# MVP-05-A's container stays one central capacity, with the output added to
	# its accepted set. Nothing else about the crate changes.
	_check("storage_still_accepts_log_and_plank",
		BuildingTypesScript.storage_accepted_items(BuildingTypesScript.TYPE_WOOD_STORAGE)
			== [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK])
	_check("storage_capacity_unchanged",
		BuildingTypesScript.storage_capacity(BuildingTypesScript.TYPE_WOOD_STORAGE) == 80)
	_check("storehouse_is_the_plank_consumer",
		BuildingTypesScript.is_placeable(BuildingTypesScript.TYPE_WOOD_STOREHOUSE)
		and BuildingTypesScript.build_materials(BuildingTypesScript.TYPE_WOOD_STOREHOUSE)
			== {ItemTypesScript.ID_WOOD_PLANK: 4})
	_check("storehouse_capacity_and_footprint",
		BuildingTypesScript.storage_capacity(BuildingTypesScript.TYPE_WOOD_STOREHOUSE) == 200
		and BuildingTypesScript.footprint(BuildingTypesScript.TYPE_WOOD_STOREHOUSE) == Vector2i(2, 1))
	_check("storehouse_accepts_both_wood_items",
		BuildingTypesScript.storage_accepted_items(BuildingTypesScript.TYPE_WOOD_STOREHOUSE)
			== [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK])
	_check("production_is_a_known_job",
		WorkSettingsScript.is_known_job(WorkSettingsScript.JOB_PRODUCTION)
		and WorkSettingsScript.KNOWN_JOBS.has(WorkSettingsScript.JOB_PRODUCTION))


## The order switch and the work clock, without a world: every rule the
## controller relies on at commit time is asserted here first.
func _run_ledger_checks() -> void:
	var colony: Object = ColonyStateScript.new()
	var placed: Dictionary = colony.call("place_building",
		BuildingTypesScript.TYPE_WOOD_WORKSHOP, Vector2i(4, 4))
	var id: String = str(placed.get("id", ""))
	_check("ledger_workshop_placed", bool(placed.get("ok", false)) and id == "building:1", str(placed))
	_check("ledger_creates_order_record",
		colony.call("production_ids") == [id] and bool(colony.call("is_production_building", id)))
	_check("ledger_order_starts_off",
		not bool(colony.call("production_enabled", id))
		and is_zero_approx(float(colony.call("production_progress", id))))
	_check("ledger_exposes_recipe",
		str(colony.call("production_recipe_of", id)) == RECIPE
		and is_equal_approx(float(colony.call("production_seconds", id)),
			RecipeTypesScript.seconds_of(RECIPE)))
	_check("ledger_refuses_progress_while_off",
		not bool((colony.call("advance_production", id, 1.0) as Dictionary).get("ok", false)))
	_check("ledger_turns_order_on",
		bool((colony.call("set_production_enabled", id, true) as Dictionary).get("ok", false))
		and bool(colony.call("production_enabled", id)))
	_check("ledger_refuses_unknown_building",
		not bool((colony.call("set_production_enabled", "building:99", true) as Dictionary).get("ok", false)))
	var half: Dictionary = colony.call("advance_production", id, 2.0)
	_check("ledger_credits_seconds",
		bool(half.get("ok", false)) and not bool(half.get("completed", false))
		and is_equal_approx(float(colony.call("production_progress", id)), 2.0))
	_check("ledger_fraction_is_relative",
		is_equal_approx(float(colony.call("production_fraction", id)),
			2.0 / RecipeTypesScript.seconds_of(RECIPE)))
	var done: Dictionary = colony.call("advance_production", id, 99.0)
	_check("ledger_clamps_at_finish_line",
		bool(done.get("completed", false))
		and is_equal_approx(float(colony.call("production_progress", id)),
			RecipeTypesScript.seconds_of(RECIPE)), str(done))
	_check("ledger_completion_is_idempotent",
		bool((colony.call("advance_production", id, 1.0) as Dictionary).get("completed", false))
		and is_equal_approx(float(colony.call("production_progress", id)),
			RecipeTypesScript.seconds_of(RECIPE)))
	_check("ledger_resets_only_after_output",
		bool(colony.call("complete_production", id))
		and is_zero_approx(float(colony.call("production_progress", id))))
	_check("ledger_cannot_reset_early", not bool(colony.call("complete_production", id)))

	# A blueprint owns a record so a save can never lose the site's order, but it
	# can never be running one: the site has no interior yet.
	var blueprint: Dictionary = colony.call("place_blueprint",
		BuildingTypesScript.TYPE_WOOD_WORKSHOP, Vector2i(8, 4))
	var blueprint_id: String = str(blueprint.get("id", ""))
	_check("ledger_blueprint_has_a_record",
		bool(blueprint.get("ok", false)) and bool(colony.call("is_production_building", blueprint_id))
		and not bool(colony.call("production_enabled", blueprint_id)))
	_check("ledger_blueprint_cannot_start_an_order",
		not bool((colony.call("set_production_enabled", blueprint_id, true) as Dictionary).get("ok", false)))
	_check("ledger_non_production_building_refused",
		not bool(colony.call("is_production_building",
			str((colony.call("place_building", BuildingTypesScript.TYPE_WOOD_DOOR,
				Vector2i(2, 2)) as Dictionary).get("id", "")))))

	# Round trip, then the strict half: a hand-edited save is corruption, not a
	# value to repair.
	colony.call("set_production_enabled", id, true)
	colony.call("advance_production", id, 1.5)
	var payload: Dictionary = colony.call("serialize")
	var probe: Object = ColonyStateScript.new()
	_check("v7_roundtrip", bool(probe.call("deserialize", payload)), str(probe.get("last_error")))
	_check("v7_roundtrip_keeps_order",
		bool(probe.call("production_enabled", id))
		and is_equal_approx(float(probe.call("production_progress", id)), 1.5))
	_check("v7_roundtrip_keeps_blueprint_record",
		bool(probe.call("is_production_building", blueprint_id))
		and not bool(probe.call("production_enabled", blueprint_id)))

	var rejected: Array = _decode_rejections(payload, id)
	_check("v7_rejects_unknown_building", bool(rejected[0]), str(rejected[1]))
	_check("v7_rejects_non_bool_flag", bool(rejected[2]), str(rejected[3]))
	_check("v7_rejects_negative_progress", bool(rejected[4]), str(rejected[5]))
	_check("v7_rejects_progress_past_the_end", bool(rejected[6]), str(rejected[7]))
	_check("v7_rejects_missing_row", bool(rejected[8]), str(rejected[9]))
	_check("v7_rejects_duplicate_row", bool(rejected[10]), str(rejected[11]))
	_check("v7_rejects_blueprint_with_running_order", bool(rejected[12]), str(rejected[13]))
	# A rejected decode must not half-apply.
	var polluted: Object = ColonyStateScript.new()
	_check("pollution_probe_seeded", bool(polluted.call("deserialize", payload)),
		str(polluted.get("last_error")))
	var before_text: String = var_to_str(polluted.call("serialize"))
	var bad: Dictionary = payload.duplicate(true)
	(((bad["production"] as Dictionary)["entries"] as Array)[0] as Array)[1] = [true, -3.0]
	_check("pollution_decode_rejected", not bool(polluted.call("deserialize", bad)),
		str(polluted.get("last_error")))
	_check("pollution_state_unchanged",
		var_to_str(polluted.call("serialize")) == before_text
		and is_equal_approx(float(polluted.call("production_progress", id)), 1.5),
		str(polluted.get("last_error")))

	# v6 -> v7: an older colony gains an OFF order per production building and
	# changes nothing else. A v6 payload that already carries production is a
	# contradiction, so it is rejected.
	var v6: Dictionary = payload.duplicate(true)
	v6["schema_version"] = 6
	v6.erase("production")
	v6.erase("health")
	v6.erase("scanner_states")
	v6.erase("frontier_threats")
	var migrated: Object = ColonyStateScript.new()
	_check("v6_migrates", bool(migrated.call("deserialize", v6)), str(migrated.get("last_error")))
	_check("v6_migration_adds_off_orders",
		migrated.call("production_ids") == colony.call("production_ids")
		and not bool(migrated.call("production_enabled", id))
		and is_zero_approx(float(migrated.call("production_progress", id))))
	_check("v6_migration_keeps_other_state",
		migrated.call("building_ids") == colony.call("building_ids")
		and int(migrated.get("next_building_id")) == int(colony.get("next_building_id")))
	var smuggled: Dictionary = payload.duplicate(true)
	smuggled["schema_version"] = 6
	var p_smuggled: Object = ColonyStateScript.new()
	_check("v6_with_production_rejected", not bool(p_smuggled.call("deserialize", smuggled)))

	# Demolition drops the order record with the building.
	var doomed: String = str((colony.call("place_building",
		BuildingTypesScript.TYPE_WOOD_WORKSHOP, Vector2i(12, 12)) as Dictionary).get("id", ""))
	colony.call("set_production_enabled", doomed, true)
	_check("demolish_removes_the_order",
		bool(colony.call("remove_building", doomed))
		and not bool(colony.call("is_production_building", doomed))
		and not (colony.call("production_ids") as Array).has(doomed))


## The eight strict-decode probes, kept in one place so the checks above stay
## readable. Returns [[ok, reason], ...] pairs in a fixed order.
func _decode_rejections(payload: Dictionary, id: String) -> Array:
	var out: Array = []
	var rows_of := func(source: Dictionary) -> Array:
		return ((source["production"] as Dictionary)["entries"] as Array)

	var unknown: Dictionary = payload.duplicate(true)
	(rows_of.call(unknown)[0] as Array)[0] = "building:404"
	out.append_array(_probe(unknown, "unknown building"))

	var non_bool: Dictionary = payload.duplicate(true)
	((rows_of.call(non_bool)[0] as Array)[1] as Array)[0] = 1
	out.append_array(_probe(non_bool, "non-boolean"))

	var negative: Dictionary = payload.duplicate(true)
	((rows_of.call(negative)[0] as Array)[1] as Array)[1] = -1.0
	out.append_array(_probe(negative, "invalid progress"))

	var past_end: Dictionary = payload.duplicate(true)
	((rows_of.call(past_end)[0] as Array)[1] as Array)[1] = 999.0
	out.append_array(_probe(past_end, "invalid progress"))

	var missing: Dictionary = payload.duplicate(true)
	rows_of.call(missing).erase(rows_of.call(missing)[0])
	out.append_array(_probe(missing, "missing building"))

	var duplicate: Dictionary = payload.duplicate(true)
	rows_of.call(duplicate).append((rows_of.call(duplicate)[0] as Array).duplicate(true))
	out.append_array(_probe(duplicate, "repeats building"))

	# A blueprint row that claims a running order describes a site that cannot
	# exist, so it is corruption rather than a value to repair.
	var blueprint_running: Dictionary = payload.duplicate(true)
	for row_v in rows_of.call(blueprint_running):
		var row: Array = row_v as Array
		if str(row[0]) != id:
			(row[1] as Array)[0] = true
	out.append_array(_probe(blueprint_running, "cannot have a running order"))
	return out


func _probe(payload: Dictionary, expected: String) -> Array:
	var probe: Object = ColonyStateScript.new()
	var ok: bool = bool(probe.call("deserialize", payload))
	var error: String = str(probe.get("last_error"))
	return [not ok and error.contains(expected), error]


## Issue #77: an older v5 work settings payload has no production row at all and
## must read as priority 0, not as "inherited from the next job".
func _run_work_settings_checks() -> void:
	var settings: Object = WorkSettingsScript.new()
	var legacy: Dictionary = {
		"version": 5,
		"jobs": ["chopping", "construction", "hauling", "mining", "research"],
		"profiles": {"work_profile_1": {"name": "Colonist", "priorities": {"mining": 2}}},
		"assignments": {CARRIER: "work_profile_1"},
	}
	_check("legacy_v5_settings_accepted", bool(settings.call("deserialize", legacy)),
		str(settings.get("last_error")))
	_check("legacy_v5_production_is_zero",
		int(settings.call("job_priority", CARRIER, WorkSettingsScript.JOB_PRODUCTION)) == 0)
	_check("legacy_v5_other_priority_kept",
		int(settings.call("job_priority", CARRIER, WorkSettingsScript.JOB_MINING)) == 2)
	_check("legacy_v5_production_is_off",
		not bool(settings.call("is_enabled", CARRIER, WorkSettingsScript.JOB_PRODUCTION)))
	var roundtrip: Dictionary = settings.call("serialize")
	_check("settings_serialization_lists_the_job",
		(roundtrip["jobs"] as Array).has(WorkSettingsScript.JOB_PRODUCTION))
	var reread: Object = WorkSettingsScript.new()
	_check("settings_roundtrip_ok", bool(reread.call("deserialize", roundtrip)),
		str(reread.get("last_error")))
	_check("settings_roundtrip_keeps_zero",
		int(reread.call("job_priority", CARRIER, WorkSettingsScript.JOB_PRODUCTION)) == 0
		and int(reread.call("job_priority", CARRIER, WorkSettingsScript.JOB_MINING)) == 2)


## The honest path: a blueprint, real logs hauled to the site, real construction,
## then the order switch. No test API writes the finished building.
func _run_construction_checks() -> void:
	_check("build_world_started", await _prepare_world(SLOT), "fresh world")
	var site: Dictionary = _place_blueprint(BuildingTypesScript.TYPE_WOOD_WORKSHOP)
	var id: String = str(site.get("id", ""))
	_check("build_blueprint_placed", id != "", str(site))
	_check("build_order_unavailable_while_unfinished",
		not bool((_controller.call("command_set_production", id, true) as Dictionary).get("ok", false)))
	var target: Dictionary = _context_for_building(id)
	_check("build_context_menu_hides_the_switch",
		not _has_action(target, "production_toggle")
		and (target.get("notes", []) as Array).has("That workshop is not finished yet"),
		JSON.stringify(target.get("notes", [])))
	_check("build_material_pile_seeded",
		bool((await _seed(_seed_tile_near(_origin_tile(id)), 12)).get("ok", false)))
	# A site is supplied by the existing hauling job; construction only bills the
	# seconds. Both are switched on here, exactly like a player would.
	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_CONSTRUCTION, 1)
	var built: bool = await _wait_until(func() -> bool:
		return bool(_controller.call("is_building_complete", id)), 3600)
	_check("build_completed_by_real_work", built,
		"state=%s" % str(_controller.call("building_state_of", id)))
	var logs := ItemTypesScript.ID_WOOD_LOG
	var delivered: Dictionary = (_controller.call("colony_object") as Object).call("delivered_of", id)
	var total := _totals(logs)
	var used := int(delivered.get(logs, 0))
	_check("build_haul_leaves_surplus_on_ground_and_preserves_empty_hands",
		built and used > 0 and used < 12 and int(total.ground) == 12 - used
		and int(total.carried) == 0 and int(total.stored) == 0,
		"bill=%d ledger=%s" % [used, str(total)])
	var target2: Dictionary = _context_for_building(id)
	_check("build_context_menu_offers_the_switch",
		_has_action(target2, "production_toggle"), JSON.stringify(target2.get("actions", [])))
	var toggled: Dictionary = _controller.call("command_set_production", id, true)
	_check("build_order_starts_by_command", bool(toggled.get("ok", false)), str(toggled))
	var report: Array = _controller.call("production_report") as Array
	_check("build_report_shows_the_order",
		report.size() == 1 and bool((report[0] as Dictionary).get("enabled", false))
		and str((report[0] as Dictionary).get("status", "")) != "order off", JSON.stringify(report))


## The core loop: a colonist walks to the crate, takes exactly one log, walks to
## the workshop, and one plank appears on the ground.
func _run_production_loop() -> void:
	_check("loop_world_started", await _prepare_world(SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("loop_buildings_placed", workshop != "" and storage != "", "%s / %s" % [workshop, storage])
	if workshop == "" or storage == "":
		return
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 3)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_check("loop_order_on",
		bool((_controller.call("command_set_production", workshop, true) as Dictionary).get("ok", false)))
	# 1) The fetch leg must happen physically: the crate loses a log before cargo
	#    gains one, and the worker is a real colonist with a real path.
	var fetched: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) == 1, 2400)
	_check("loop_input_fetched_into_cargo", fetched,
		"carried=%d stored=%d" % [int(_controller.call("carried_count_of", CARRIER)),
			int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG))])
	_check("loop_storage_released_one_log",
		int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)) == 2,
		"stored=%d" % int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)))
	_check("loop_claim_is_held", str(_controller.call("debug_claim_owner",
		"produce:%s" % workshop)) != "")
	var kind: String = str(_controller.call("colonist_work_kind", 0))
	_check("loop_worker_is_on_a_production_leg",
		kind == "produce" or kind == "produce_fetch", kind)
	# 2) The produce leg commits exactly one plank on the ground.
	var produced: bool = await _wait_until(func() -> bool:
		return int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)) >= 1, 3600)
	_check("loop_plank_appeared_on_the_ground", produced,
		"planks=%d" % int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)))
	var after: Dictionary = _totals()
	_check("loop_input_consumed",
		int(after["carried"]) == 0
		and int(after["stored"]) == 2, JSON.stringify(after))
	_check("loop_clock_reset_after_output",
		is_zero_approx(float(colony.call("production_progress", workshop)))
		or float(colony.call("production_progress", workshop))
			< RecipeTypesScript.seconds_of(RECIPE),
		str(colony.call("production_progress", workshop)))
	# One log left the crate, one plank exists: the unit changed shape, so the
	# conservation rule is "owned logs + owned planks", not "logs unchanged".
	_check("loop_one_log_one_plank",
		int(_plank_total()) == 1 and int(after["total"]) + int(_plank_total()) == 3,
		JSON.stringify(after))
	_check("loop_log_conserved",
		int(after["total"]) + int(_plank_total()) == 3, JSON.stringify(after))
	# 3) The workshop keeps its order and continues on the next log.
	var second: bool = await _wait_until(func() -> bool:
		return int(_plank_total()) == 2, 3600)
	_check("loop_order_keeps_producing", second, "planks=%d" % int(_plank_total()))
	var third: bool = await _wait_until(func() -> bool:
		return int(_plank_total()) == 3, 3600)
	_check("loop_stops_when_storage_is_empty", third
		and int((_controller.call("colony_object") as Object).call(
			"storage_total", storage, ItemTypesScript.ID_WOOD_LOG)) == 0,
		"planks=%d stored=%d" % [int(_plank_total()),
			int((_controller.call("colony_object") as Object).call(
				"storage_total", storage, ItemTypesScript.ID_WOOD_LOG))])
	_check("loop_no_extra_planks", int(_plank_total()) == 3, "planks=%d" % int(_plank_total()))
	var ledger: Array = _controller.call("production_report") as Array
	_check("loop_report_is_player_readable",
		ledger.size() == 1 and (String(JSON.stringify(ledger))).contains(workshop), JSON.stringify(ledger))


## Pausing freezes the clock, stops the worker, and never deletes a half-carry.
func _run_pause_checks() -> void:
	_check("pause_world_started", await _prepare_world(SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("pause_buildings_placed", workshop != "" and storage != "", "%s / %s" % [workshop, storage])
	if workshop == "" or storage == "":
		return
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 2)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", workshop, true)
	var carrying: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) == 1, 2400)
	_check("pause_worker_took_the_input", carrying)
	# Pause while the bench is actually being worked, so "the clock froze" is a
	# statement about real progress and not about a unit that had not started.
	var working: bool = await _wait_until(func() -> bool:
		var seconds: float = float(colony.call("production_progress", workshop))
		return seconds > 0.0 and seconds < RecipeTypesScript.seconds_of(RECIPE), 2400)
	_check("pause_worker_started_the_unit", working,
		str(colony.call("production_progress", workshop)))
	var paused: Dictionary = _controller.call("command_set_production", workshop, false)
	_check("pause_order_stops", bool(paused.get("ok", false))
		and not bool(colony.call("production_enabled", workshop)))
	_check("pause_keeps_the_carried_input",
		int(_controller.call("carried_count_of", CARRIER)) == 1,
		"carried=%d" % int(_controller.call("carried_count_of", CARRIER)))
	_check("pause_stops_the_worker",
		str(_controller.call("colonist_work_kind", 0)) == "",
		str(_controller.call("colonist_work_kind", 0)))
	_check("pause_releases_the_claim",
		str(_controller.call("debug_claim_owner", "produce:%s" % workshop)) == "")
	var frozen_at: float = float(colony.call("production_progress", workshop))
	await _wait_frames(90)
	_check("pause_does_not_advance_the_clock",
		frozen_at > 0.0
		and is_equal_approx(float(colony.call("production_progress", workshop)), frozen_at),
		"%f -> %f" % [frozen_at, float(colony.call("production_progress", workshop))])
	_check("pause_produced_nothing", int(_plank_total()) == 0,
		"planks=%d" % int(_plank_total()))
	_check("pause_conserved", int((_totals())["total"]) == 2, JSON.stringify(_totals()))
	# Resuming picks the carried log back up instead of starting over from the
	# crate (the crate still holds the second one).
	_controller.call("command_set_production", workshop, true)
	var resumed: bool = await _wait_until(func() -> bool:
		return int(_plank_total()) >= 1, 3600)
	_check("resume_finishes_the_carried_unit", resumed, "planks=%d" % int(_plank_total()))
	_check("resume_conserved",
		int((_totals())["total"]) + int(_plank_total()) == 2, JSON.stringify(_totals()))
	# Toggling the order off through the real context action works as well. The
	# action is read back from the same hit-test a right click uses, so this is
	# the menu the player sees and not a hand-built one.
	_focus(_origin_tile(workshop))
	await _wait_frames(2)
	var payload: Dictionary = _controller.call("context_actions_at_screen",
		_world_to_screen(_origin_tile(workshop))) as Dictionary
	_check("context_menu_offers_pause",
		_has_action(payload, "production_toggle"), JSON.stringify(payload.get("actions", [])))
	var result: Dictionary = _controller.call("execute_context_action", "production_toggle")
	_check("context_menu_pauses_the_order",
		bool(result.get("ok", false)) and not bool(colony.call("production_enabled", workshop)),
		str(result))

	var origin := _origin_tile(workshop)
	var menu_point := _world_to_screen(origin)
	payload = _controller.call("context_actions_at_screen", menu_point) as Dictionary
	_check("visible_workshop_offers_finite_order", _has_action(payload, "production_1"))
	var before_ledger := _totals()
	var memory: Object = _controller.call("map_memory")
	memory.call("clear_visible")
	_check("open_workshop_menu_target_is_now_fogged", not bool(memory.call("is_visible", origin)))
	result = _controller.call("execute_context_action", "production_1")
	_check("owned_workshop_menu_survives_sight_loss", result.get("ok", false)
		and colony.call("production_enabled", workshop)
		and int(colony.call("production_remaining", workshop)) == 1 and _totals() == before_ledger, str(result))
	_controller.call("inspect_at_screen", menu_point)
	var hidden: Dictionary = _controller.call("inspect_target")
	_check("fogged_inspection_uses_own_ledger_only", hidden.get("id") == workshop
		and not hidden.get("visible", true) and hidden.has("production")
		and not hidden.has("items") and not hidden.has("production_visible_loose_input"))
	_check("fogged_pause", _controller.call("command_pause_inspected_production", workshop)
		and not colony.call("production_enabled", workshop) and colony.call("production_remaining", workshop) == 1)
	payload = _controller.call("context_actions_at_screen", menu_point)
	result = _controller.call("execute_context_action", "production_toggle")
	_check("fogged_resume_keeps_map_hidden", _has_action(payload, "production_toggle")
		and result.get("ok", false) and colony.call("production_enabled", workshop)
		and not memory.call("is_visible", origin) and _totals() == before_ledger)
	_controller.call("command_set_production", workshop, false)
	payload = _controller.call("context_actions_at_screen", menu_point)
	result = _controller.call("execute_context_action", "discard_paused_batch")
	_check("fogged_explicit_discard", _has_action(payload, "discard_paused_batch")
		and result.get("ok", false) and colony.call("production_remaining", workshop) == 0)
	var fog: Object = _controller.get("fog")
	fog.call("refresh_visible")
	payload = _controller.call("context_actions_at_screen", menu_point) as Dictionary
	result = _controller.call("execute_context_action", "production_1")
	_check("reopened_visible_menu_accepts_finite_order",
		_has_action(payload, "production_1") and bool(result.get("ok", false))
		and bool(colony.call("production_enabled", workshop))
		and int(colony.call("production_remaining", workshop)) == 1, str(result))
	_controller.call("command_set_production", workshop, false)
	_controller.call("context_actions_at_screen", menu_point)
	colony.call("remove_building", workshop)
	var origins: Array[Vector2i] = [origin]
	var replacement := _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, origins)
	result = _controller.call("execute_context_action", "production_4")
	_check("stale_menu_cannot_order_replacement", replacement != "" and replacement != workshop
		and not result.get("ok", false) and not colony.call("production_enabled", replacement)
		and _totals() == before_ledger)
	var other_origins: Array[Vector2i] = []
	for candidate in WORKSHOP_ORIGINS:
		if candidate != origin:
			other_origins.append(candidate)
	var second := _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, other_origins)
	_check("b6_second_workshop_placed", second != "" and second != replacement, second)
	_focus(_origin_tile(second))
	await _wait_frames(2)
	var second_point := _world_to_screen(_origin_tile(second))
	payload = _controller.call("context_actions_at_screen", second_point) as Dictionary
	colony.call("remove_building", second)
	result = _controller.call("execute_context_action", "production_1")
	_check("stale_menu_cannot_order_demolished_empty_tile",
		_has_action(payload, "production_1") and not result.get("ok", false)
		and not colony.call("production_enabled", replacement)
		and _totals() == before_ledger, str(result))

	# B7: an owned fogged workshop exposes only its own ledger. Adjacent hidden
	# enemies, loose ore and another owned structure must not leak into the
	# workshop menu, inspection text or hit test.
	var probe_tiles: Array[Vector2i] = []
	for delta in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
			Vector2i(1, 1), Vector2i(-1, -1), Vector2i(1, -1), Vector2i(-1, 1)]:
		var candidate: Vector2i = origin + delta
		if bool(_controller.call("is_tile_walkable", candidate)) \
				and (_controller.call("building_at", candidate) as Dictionary).is_empty():
			probe_tiles.append(candidate)
	_check("b7_probe_tiles_found", probe_tiles.size() >= 3, str(probe_tiles))
	if probe_tiles.size() >= 3:
		var ore_tile: Vector2i = probe_tiles[0]
		var chair_tile: Vector2i = probe_tiles[1]
		var enemy_tile: Vector2i = probe_tiles[2]
		var seeded_ore: Dictionary = {}
		for attempt in 20:
			seeded_ore = _controller.call("debug_add_ground_items", ore_tile,
				ItemTypesScript.ID_IRON_ORE, 3) as Dictionary
			if bool(seeded_ore.get("ok", false)):
				break
			await _wait_frames(1)
		var chair: Dictionary = _controller.call("place_building",
			BuildingTypesScript.TYPE_WOOD_CHAIR, chair_tile) as Dictionary
		var enemy_row := {"id": "fog-probe:0", "rx": enemy_tile.x, "ry": enemy_tile.y,
			"x": enemy_tile.x, "y": enemy_tile.y, "hp": 48}
		var enemy_added: bool = bool(colony.call("introduce_monster", enemy_row))
		_focus(origin)
		await _wait_frames(2)
		memory.call("clear_visible")
		payload = _controller.call("context_actions_at_screen", menu_point) as Dictionary
		var menu_text: String = JSON.stringify(payload.get("actions", [])) \
			+ JSON.stringify(payload.get("notes", []))
		_controller.call("inspect_at_screen", menu_point)
		var hidden_target: Dictionary = _controller.call("inspect_target")
		var hidden_text: String = Text.inspection_lines(hidden_target)
		var enemy_hit: Dictionary = _controller.call("world_hit_at_screen",
			_world_to_screen(enemy_tile)) as Dictionary
		var ore_hit: Dictionary = _controller.call("world_hit_at_screen",
			_world_to_screen(ore_tile)) as Dictionary
		_check("fogged_workshop_menu_never_leaks_adjacent_hidden_world",
			enemy_added and bool(chair.get("ok", false)) and bool(seeded_ore.get("ok", false))
			and str(enemy_hit.get("kind", "")) != "monster" and not enemy_hit.has("hp")
			and str(ore_hit.get("kind", "")) != "item" and not ore_hit.has("items")
			and hidden_target.get("id") == replacement and hidden_target.has("production")
			and not hidden_text.contains("Health") and not hidden_text.contains("Nearby on the ground")
			and not menu_text.contains("fog-probe:0") and not menu_text.contains("Health")
			and not menu_text.contains("Nearby on the ground"), hidden_text)



## Both commit halves, with the same fault-injection contract the storage slice
## uses: a refused step leaves the exact previous state behind.
func _run_fault_checks() -> void:
	_check("fault_fetch_world_started", await _prepare_world(SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("fault_buildings_placed", workshop != "" and storage != "", "%s / %s" % [workshop, storage])
	if workshop == "" or storage == "":
		return
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 2)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", workshop, true)
	_controller.call("debug_inject_transfer_fault", "produce_cargo")
	await _wait_frames(240)
	_controller.call("debug_clear_transfer_fault")
	var after_fetch: Dictionary = _totals()
	_check("fault_fetch_cargo_refusal_restores_storage",
		int(after_fetch["carried"]) == 0 and int(after_fetch["stored"]) == 2,
		JSON.stringify(after_fetch))
	_check("fault_fetch_conserved", int(after_fetch["total"]) == 2, JSON.stringify(after_fetch))

	# Output write refusal: the input goes straight back into cargo and the clock
	# stays at the finish line so the retry commits the same unit.
	var carrying: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) == 1, 2400)
	_check("fault_output_worker_ready", carrying,
		"carried=%d" % int(_controller.call("carried_count_of", CARRIER)))
	_controller.call("debug_inject_transfer_fault", "produce_output")
	var reached: bool = await _wait_until(func() -> bool:
		return is_equal_approx(float(colony.call("production_progress", workshop)),
			RecipeTypesScript.seconds_of(RECIPE)), 3600)
	_check("fault_output_clock_reached_the_end", reached,
		str(colony.call("production_progress", workshop)))
	await _wait_frames(30)
	_controller.call("debug_clear_transfer_fault")
	var after_output: Dictionary = _totals()
	_check("fault_output_keeps_the_input_in_cargo",
		int(after_output["carried"]) == 1 and int(after_output["stored"]) == 1,
		JSON.stringify(after_output))
	_check("fault_output_wrote_no_plank", int(_plank_total()) == 0,
		"planks=%d" % int(_plank_total()))
	_check("fault_output_conserved", int(after_output["total"]) == 2, JSON.stringify(after_output))
	var retried: bool = await _wait_until(func() -> bool:
		return int(_plank_total()) == 1, 3600)
	_check("fault_output_retry_commits_once", retried and int(_plank_total()) == 1,
		"planks=%d" % int(_plank_total()))
	_check("fault_output_retry_conserved",
		int((_totals())["total"]) + int(_plank_total()) == 2, JSON.stringify(_totals()))

	# Input removal refusal: nothing is produced and the log stays carried.
	_check("fault_input_world_started", await _prepare_world(SLOT), "fresh world")
	workshop = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	storage = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	colony = _controller.call("colony_object")
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", workshop, true)
	var held: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) == 1, 2400)
	_check("fault_input_worker_ready", held)
	_controller.call("debug_inject_transfer_fault", "produce_input")
	await _wait_frames(240)
	_controller.call("debug_clear_transfer_fault")
	var after_input: Dictionary = _totals()
	_check("fault_input_keeps_the_log",
		int(after_input["carried"]) == 1 and int(_plank_total()) == 0,
		JSON.stringify(after_input))
	_check("fault_input_conserved", int(after_input["total"]) == 1, JSON.stringify(after_input))


## Two colonists, one bench, one crate: the reservation is what makes the
## difference between "slow" and "duplicated".
func _run_contention_checks() -> void:
	_check("contention_world_started", await _prepare_world(SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("contention_buildings_placed", workshop != "" and storage != "", "%s / %s" % [workshop, storage])
	if workshop == "" or storage == "":
		return
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 2)
	for index in 2:
		_set_priority(_colonist_id(index), WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", workshop, true)
	var peak_carried: int = 0
	var produced_two: bool = false
	for i in 3600:
		await get_tree().process_frame
		peak_carried = maxi(peak_carried, int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_LOG)))
		if int(_plank_total()) >= 2:
			produced_two = true
			break
	_check("contention_produces_each_log_once", produced_two, "planks=%d" % int(_plank_total()))
	_check("contention_never_carries_two_logs", peak_carried <= 1, "peak=%d" % peak_carried)
	_check("contention_no_duplicate_planks", int(_plank_total()) == 2,
		"planks=%d" % int(_plank_total()))
	_check("contention_storage_drained",
		int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)) == 0,
		"stored=%d" % int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)))
	var rows: Array = _controller.call("work_report") as Array
	var production_priorities: Array = []
	for row_v in rows:
		production_priorities.append(int((row_v as Dictionary).get("production", -1)))
	_check("contention_work_report_exposes_the_job",
		production_priorities == [1, 1], JSON.stringify(production_priorities))


## The existing hauling job must carry planks back into the same crate, which is
## the whole reason the output is a real ground stack.
func _run_haul_back_checks() -> void:
	_check("haulback_world_started", await _prepare_world(SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("haulback_buildings_placed", workshop != "" and storage != "", "%s / %s" % [workshop, storage])
	if workshop == "" or storage == "":
		return
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", workshop, true)
	var produced: bool = await _wait_until(func() -> bool:
		return int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)) >= 1, 3600)
	_check("haulback_plank_on_the_ground", produced,
		"planks=%d" % int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)))
	# The order is switched off and hauling switched on: from here on the only
	# thing that can move the plank is the existing deposit path.
	_controller.call("command_set_production", workshop, false)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 0)
	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
	var stored: bool = await _wait_until(func() -> bool:
		return int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_PLANK)) >= 1, 3600)
	_check("haulback_plank_stored_by_hauling", stored,
		"stored=%d ground=%d" % [
			int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_PLANK)),
			int(_ground_total(ItemTypesScript.ID_WOOD_PLANK))])
	_check("haulback_ground_emptied", int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)) == 0,
		"planks=%d" % int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)))
	_check("haulback_conserved",
		int((_totals())["total"]) + int(_plank_total()) == 1, JSON.stringify(_totals()))
	# And it can be taken out again by the MVP-05-A retrieval order, so the new
	# item id is a first-class citizen of the storage ledger.
	_controller.call("select_colonist", 0)
	var order: Dictionary = _controller.call("command_retrieve_from_storage", storage, 1)
	_check("haulback_retrieval_order_accepted", bool(order.get("ok", false)), str(order))
	_check("haulback_retrieval_takes_the_plank",
		str(order.get("item", "")) == ItemTypesScript.ID_WOOD_PLANK, str(order))



## Competing bills, a blocked source, a revoked order and a rejected transfer.
## All movement and ledger commits still run on the ordinary simulation clock.
func _run_site_queue() -> void:
	_check("queue_world", await _prepare_world(SLOT))
	var colony: Object = _controller.call("colony_object")
	var blocked: Array = []
	var walls: Array = []
	for y in [14, 18, 22]:
		for x in range(3, 25, 3):
			if walls.size() == 8:
				break
			var placed: Dictionary = colony.call("place_blueprint",
				BuildingTypesScript.TYPE_WOOD_WALL, Vector2i(x, y))
			if placed.get("ok", false):
				walls.append(placed.id)
				blocked.append_array(_site_tiles(_interact_tile(placed.id)))
	var target: String = _place_blueprint(BuildingTypesScript.TYPE_WOOD_WALL).get("id", "")
	var crate := _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("queue_ninth_wall", walls.size() == 8 and target != "" and crate != "", str(walls))
	if walls.size() != 8 or target == "" or crate == "":
		return
	_block_site(blocked)
	_seed_crate(colony, crate, 2)
	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
	var bounded := true
	for attempt in 10:
		_controller.call("debug_dispatch_now")
		var stats: Dictionary = _controller.call("work_dispatch_stats")
		bounded = bounded and int(stats.path_calls) <= int(stats.path_budget)
		if _site_job(target, "haul_fetch") != "":
			break
	var assigned := _site_job(target, "haul_fetch") != ""
	_check("queue_reachable_fetch", assigned)
	_check("queue_budget", bounded)
	if assigned:
		var arrived := await _wait_until(func() -> bool:
			return bool(colony.call("is_supplied", target)), 600)
		_check("queue_delivered_once", arrived and int(colony.call("storage_total", crate)) == 0
			and int(colony.call("cargo_total")) == 0)
	else:
		colony.call("deliver_material", target, ItemTypesScript.ID_WOOD_LOG, 2)
	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 0)
	for wall in walls:
		colony.call("deliver_material", wall, ItemTypesScript.ID_WOOD_LOG, 2)
	_set_priority(CARRIER, WorkSettingsScript.JOB_CONSTRUCTION, 1)
	for attempt in 10:
		_controller.call("debug_dispatch_now")
		if _site_job(target, "build") != "":
			break
	var building := _site_job(target, "build") != ""
	_check("queue_reachable_build", building)
	if building:
		_check("queue_wall_completed", await _wait_until(func() -> bool:
			return bool(colony.call("is_complete", target)), 600))
	_unblock_site(blocked)


func _run_site_edges() -> void:
	_check("site_edges_started", await _prepare_world(SLOT))
	var colony: Object = _controller.call("colony_object")
	var crate := _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	var other := _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, [Vector2i(4, 12)])
	var a: String = _place_blueprint(BuildingTypesScript.TYPE_WOOD_WALL).id
	var b: String = _place_blueprint(BuildingTypesScript.TYPE_WOOD_WALL).id
	_check("site_edges_placed", not [crate, other, a, b].has(""))
	if [crate, other, a, b].has(""):
		return
	_seed_crate(colony, crate, 2)
	_seed_crate(colony, other, 1)
	var hud := _controller.get_node("HUD")
	hud.call("refresh_now")
	_check("site_unstaffed_haul_hint", str(hud.call("visible_text")).contains(tr("Assign hauling")))
	var blocked := _site_tiles(_interact_tile(crate))
	_block_site(blocked)
	for id in [CARRIER, SECOND]:
		_set_priority(id, WorkSettingsScript.JOB_HAULING, 1)
	_controller.call("debug_dispatch_now")
	var active: Array = []
	for site in [a, b]:
		if _site_job(site, "haul_fetch") != "":
			active.append(site)
	_check("site_one_unit_one_worker", active.size() == 1, str(active))
	if active.size() != 1:
		_unblock_site(blocked)
		return
	var canceled: String = active[0]
	var kept: String = b if canceled == a else a
	var key := "haul:%s:pickup:%s" % [canceled, ItemTypesScript.ID_WOOD_LOG]
	_controller.call("set_simulation_paused", true)
	await _wait_frames(15)
	_check("site_pause_preserves_stock", int(colony.call("storage_total_all")) == 3
		and _site_job(canceled, "haul_fetch") != "")
	colony.call("remove_building", canceled)
	_controller.call("debug_inject_transfer_fault", "haul_cargo")
	_controller.call("set_simulation_paused", false)
	var refused := await _wait_until(func() -> bool:
		return (_controller.call("work_note_contains", CARRIER, "cargo refused")
			or _controller.call("work_note_contains", SECOND, "cargo refused")), 600)
	_check("site_cancel_and_refusal_restore_stock", refused
		and _controller.call("debug_claim_owner", key) == ""
		and int(colony.call("storage_total_all")) == 3
		and int(colony.call("cargo_total")) == 0)
	_controller.call("debug_clear_transfer_fault")
	var partial := await _wait_until(func() -> bool:
		return int(colony.call("missing_materials", kept).get(ItemTypesScript.ID_WOOD_LOG, 0)) == 1, 600)
	_check("site_partial_from_far_crate", partial and int(colony.call("storage_total", crate)) == 2
		and int(colony.call("storage_total", other)) == 0)
	_unblock_site(blocked)
	var done := await _wait_until(func() -> bool:
		return bool(colony.call("is_supplied", kept)), 600)
	hud.call("refresh_now")
	_check("site_unstaffed_builder_hint", str(hud.call("visible_text")).contains(tr("Assign construction")))
	_check("site_exact_remainder_from_reopened_crate", done
		and int(colony.call("storage_total", crate)) == 1
		and int(colony.call("cargo_total")) == 0
		and int(colony.call("delivered_of", kept).get(ItemTypesScript.ID_WOOD_LOG, 0)) == 2)


func _site_job(site: String, kind: String) -> String:
	for row: Dictionary in _controller.call("work_report"):
		if row["building"] == site and row["job"] == kind:
			return str(row["id"])
	return ""


func _verify_site_delivery() -> void:
	_controller.call("set_simulation_paused", true)
	var colony: Object = _controller.call("colony_object")
	var loaded: Dictionary = _controller.get("session_autoload_result")
	_check("site_autoload_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	var sites: Array = _controller.call("blueprint_ids")
	_check("site_autoload_in_transit", sites.size() == 1
		and int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_PLANK)) == 4
		and int(colony.call("storage_total_all", ItemTypesScript.ID_WOOD_PLANK)) == 0)
	if sites.size() != 1:
		return
	_controller.call("set_simulation_paused", false)
	var completed: bool = await _wait_until(func() -> bool:
		return bool(colony.call("is_complete", sites[0])), 2400)
	_check("site_finished_after_restart", completed
		and int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_PLANK)) == 0
		and int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)) == 0
		and int(colony.call("storage_total_all", ItemTypesScript.ID_WOOD_PLANK)) == 0)


## MVP-05-C: planks leave the workshop, are hauled into the crate, retrieved
## physically, then become the construction bill for a larger storehouse. The
## finished building reuses the same storage/deposit/retrieval paths.
func _run_storehouse_consumer_checks(save_in_transit: bool = false) -> void:
	_check("storehouse_world_started", await _prepare_world(SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("storehouse_source_buildings_placed", workshop != "" and storage != "",
		"%s / %s" % [workshop, storage])
	if workshop == "" or storage == "":
		return
	var colony: Object = _controller.call("colony_object")
	var input: Dictionary = colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 4)
	_check("storehouse_four_logs_seeded", bool(input.get("ok", false))
		and int(input.get("accepted", 0)) == 4, str(input))
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", workshop, true)
	var produced: bool = await _wait_until(func() -> bool:
		return int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)) >= 4, 9000)
	_check("storehouse_four_planks_produced", produced,
		"ground=%d" % int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)))
	if not produced:
		return
	_controller.call("command_set_production", workshop, false)
	for index in 2:
		_set_priority(_colonist_id(index), WorkSettingsScript.JOB_PRODUCTION, 0)
		_set_priority(_colonist_id(index), WorkSettingsScript.JOB_HAULING, 1)
	var planks_stored: bool = await _wait_until(func() -> bool:
		return (
			int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_PLANK)) == 4
			and int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)) == 0
		), 9000)
	_check("storehouse_planks_haul_into_base_storage", planks_stored,
		"stored=%d ground=%d" % [
			int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_PLANK)),
			int(_ground_total(ItemTypesScript.ID_WOOD_PLANK))])
	if not planks_stored:
		return
	for index in 2:
		_set_priority(_colonist_id(index), WorkSettingsScript.JOB_CONSTRUCTION, 1)
	var origins: Array[Vector2i] = [
		Vector2i(18, 6), Vector2i(18, 10), Vector2i(18, 14), Vector2i(16, 14),
		Vector2i(20, 10), Vector2i(20, 14), Vector2i(4, 16), Vector2i(8, 16),
		Vector2i(12, 16), Vector2i(16, 16), Vector2i(22, 10), Vector2i(22, 14),
		Vector2i(24, 6), Vector2i(24, 12), Vector2i(6, 18), Vector2i(12, 20)]
	var site: Dictionary = {}
	for origin in origins:
		var gate: Dictionary = colony.call("can_place", BuildingTypesScript.TYPE_WOOD_STOREHOUSE, origin)
		if not bool(gate.get("ok", false)):
			continue
		if _shot_prefix != "":
			var hud := _controller.get_node("HUD")
			hud.call("dismiss_guide")
			_focus(Vector2i(13, 7))
			_controller.call("debug_set_camera_zoom", 3.0)
			_controller.call("set_simulation_paused", true)
			await _wait_frames(3)
			await _click_at((hud.call("management_button_rect", "build") as Rect2).get_center())
			var row := await ArchitectInput.find_row(_controller, BuildingTypesScript.TYPE_WOOD_STOREHOUSE, _press_key)
			_check("storehouse_architect_entry", row >= 0)
			if row >= 0:
				await ArchitectInput.choose(_controller, row, _press_key)
				await _click_world_tile(origin)
				await _press_key(KEY_B)
				_check("site_menu_closed", not bool(_controller.call("architect_status").active))
			_controller.call("set_simulation_paused", false)
			var sites: Array = _controller.call("blueprint_ids")
			if sites.size() == 1:
				site = _controller.call("building_record", sites[0])
				_check("storehouse_placed_from_menu", site.type == BuildingTypesScript.TYPE_WOOD_STOREHOUSE)
			break
		site = colony.call("place_blueprint", BuildingTypesScript.TYPE_WOOD_STOREHOUSE, origin)
		if bool(site.get("ok", false)):
			break
	var storehouse: String = str(site.get("id", ""))
	_check("storehouse_blueprint_uses_plank_bill", storehouse != "", str(site))
	if storehouse == "":
		return
	_check("storehouse_blueprint_owes_four_planks",
		int((colony.call("missing_materials", storehouse) as Dictionary)
			.get(ItemTypesScript.ID_WOOD_PLANK, 0)) == 4)
	var fetching: bool = await _wait_until(func() -> bool:
		return _site_job(storehouse, "haul_fetch") != "", 180)
	_check("storehouse_automatic_fetch", fetching, "" if fetching else str(_controller.call("work_report")))
	if not fetching:
		return
	_check("storehouse_no_remote_withdrawal",
		int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_PLANK)) == 4)
	_check("site_fetch_visible", _controller.call("building_construction_status", storehouse) == "fetching materials")
	var display := _controller.get_node("HUD")
	display.call("refresh_now")
	var labels: String = display.call("visible_text")
	_check("site_stock_and_fetch_hud", labels.contains(tr("Fetching from storage"))
		and labels.contains(tr("%d %s") % [4, Text.item_name(ItemTypesScript.ID_WOOD_PLANK)]), labels)
	await _shot("fetch")
	var carrying: bool = await _wait_until(func() -> bool:
		return _site_job(storehouse, "haul") != "" and int(colony.call(
			"cargo_total", ItemTypesScript.ID_WOOD_PLANK)) == 4, 1200)
	_check("storehouse_one_physical_load", carrying
		and int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_PLANK)) == 0
		and int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)) == 0
		and not bool(colony.call("is_supplied", storehouse)))
	_check("site_haul_visible", _controller.call("building_construction_status", storehouse) == "materials in transit")
	if _shot_prefix != "":
		await _wait_frames(10)
		display.call("refresh_now")
	await _shot("carrying")
	if save_in_transit:
		_check("site_save_in_transit", carrying and bool(_controller.call("save_slot", SLOT)))
		return
	var completed: bool = await _wait_until(func() -> bool:
		return bool(_controller.call("is_building_complete", storehouse)), 12000)
	var build_details: String = "state=%s" % str(_controller.call("building_state_of", storehouse))
	if not completed:
		build_details = "state=%s missing=%s delivered=%s work=%s notes=%s" % [
			str(_controller.call("building_state_of", storehouse)),
			str(colony.call("missing_materials", storehouse)),
			str(colony.call("delivered_of", storehouse)),
			str(_controller.call("work_report")),
			str(_controller.call("work_note_history"))]
	_check("storehouse_built_by_real_hauling_and_construction", completed, build_details)
	if not completed:
		return
	display.call("refresh_now")
	await _shot("complete")
	var delivered: Dictionary = colony.call("delivered_of", storehouse)
	_check("storehouse_consumed_four_plank_bill",
		int(delivered.get(ItemTypesScript.ID_WOOD_PLANK, 0)) == 4
			and int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)) == 0,
		JSON.stringify(delivered))
	_check("storehouse_is_live_storage",
		bool(colony.call("is_storage_building", storehouse))
			and int(colony.call("storage_capacity", storehouse)) == 200
			and (colony.call("storage_accepted_items", storehouse) as Array)
				== [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK])

	# Fill the small crate to capacity. Its deposit candidate must be skipped,
	# allowing the nearby ground log to enter the new storehouse.
	var full: Dictionary = colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 80)
	_check("storehouse_small_crate_filled", bool(full.get("ok", false))
		and int(colony.call("storage_total", storage)) == 80, str(full))
	var pile: Dictionary = await _seed(_seed_tile_near(_origin_tile(storehouse)), 1)
	_check("storehouse_test_log_seeded", bool(pile.get("ok", false)), str(pile))
	for index in 2:
		_set_priority(_colonist_id(index), WorkSettingsScript.JOB_HAULING, 1)
	var deposited: bool = await _wait_until(func() -> bool:
		return (
			int(colony.call("storage_total", storehouse, ItemTypesScript.ID_WOOD_LOG)) == 1
			and int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_LOG)) == 0
		), 3600)
	_check("storehouse_accepts_real_haul_when_small_crate_is_full", deposited,
		"small=%d large=%d ground=%d" % [
			int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)),
			int(colony.call("storage_total", storehouse, ItemTypesScript.ID_WOOD_LOG)),
			int(_ground_total(ItemTypesScript.ID_WOOD_LOG))])
	for index in 2:
		_set_priority(_colonist_id(index), WorkSettingsScript.JOB_HAULING, 0)
		_set_priority(_colonist_id(index), WorkSettingsScript.JOB_CONSTRUCTION, 0)
	var context: Dictionary = _context_for_building(storehouse)
	_check("storehouse_context_offers_generic_retrieval", _has_action(context, "retrieve"),
		JSON.stringify(context.get("actions", [])))
	_controller.call("select_colonist", 0)
	var ground_before: int = int(_ground_total(ItemTypesScript.ID_WOOD_LOG))
	var total_before: int = (
		int(colony.call("storage_total_all", ItemTypesScript.ID_WOOD_LOG))
		+ int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_LOG)) + ground_before)
	var retrieve: Dictionary = _controller.call("command_retrieve_from_storage", storehouse, 1)
	_check("storehouse_manual_retrieval_accepted", bool(retrieve.get("ok", false)), str(retrieve))
	var retrieved: bool = await _wait_until(func() -> bool:
		return (
			int(colony.call("storage_total", storehouse, ItemTypesScript.ID_WOOD_LOG)) == 0
			and int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_LOG)) == 0
			and int(_ground_total(ItemTypesScript.ID_WOOD_LOG)) > ground_before
		), 2400)
	var total_after: int = (
		int(colony.call("storage_total_all", ItemTypesScript.ID_WOOD_LOG))
		+ int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_LOG))
		+ int(_ground_total(ItemTypesScript.ID_WOOD_LOG)))
	_check("storehouse_manual_retrieval_keeps_item_physical", retrieved,
		"ground=%d before=%d" % [int(_ground_total(ItemTypesScript.ID_WOOD_LOG)), ground_before])
	_check("storehouse_manual_retrieval_conserves_item", total_after == total_before,
		"before=%d after=%d" % [total_before, total_after])


## Real work simulation from explicitly seeded raw material to a completed
## consumer building and reloaded stock. Source facilities are fixtures.
## A cook must not wait for a hauler to empty their cargo into an already full
## pantry. The cook can get the same ingredient from stock. A carrier who is
## actually assigned production keeps priority over a fresh ingredient trip.
func _run_role_stock() -> void:
	var guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
	var saves := ProjectSettings.globalize_path("user://saves")
	if guard.exact_home("uf-role-stock-").is_empty() or not guard.no_links(saves) \
			or DirAccess.dir_exists_absolute(saves) or FileAccess.file_exists(saves):
		_check("role_stock_isolation", false)
		return
	if not await _prepare_world("uf_role_stock"):
		_check("role_stock_world", false)
		return
	_controller.call("debug_split_profiles")
	var stove := _place_finished(BuildingTypesScript.TYPE_WOOD_COOKSTOVE, WORKSHOP_ORIGINS)
	var bin := _place_finished(BuildingTypesScript.TYPE_WOOD_FOOD_BIN, STORAGE_ORIGINS)
	_check("role_stock_two_real_finished_buildings", not stove.is_empty() and not bin.is_empty())
	if stove.is_empty() or bin.is_empty():
		return
	var colony: Object = _controller.call("colony_object")
	var berries := ItemTypesScript.ID_FOOD_BERRY
	var meal := ItemTypesScript.ID_FOOD_MEAL
	var cap := int(colony.call("storage_capacity", bin))
	var stock: Dictionary = colony.call("add_storage", bin, berries, cap)
	var carried: Dictionary = colony.call("add_cargo", CARRIER, berries, 1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
	var ordered: Dictionary = _controller.call("command_set_production", stove, true, 1)
	var key := "produce:%s" % stove
	_controller.call("debug_dispatch_now")
	_check("role_stock_does_not_assign_order_when_production_disabled_for_both",
		str(_controller.call("debug_claim_owner", key)).is_empty() and int(_totals(meal).total) == 0
		and int(colony.call("production_remaining", stove)) == 1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	var good: Array = _controller.call("_production_candidates", [CARRIER, SECOND])
	_check("role_stock_enabled_carrier_keeps_priority",
		good.size() == 1 and good[0].get("work_kind") == "produce" and good[0].get("carrier") == CARRIER)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 0)
	_set_priority(SECOND, WorkSettingsScript.JOB_PRODUCTION, 1)
	_set_priority(SECOND, WorkSettingsScript.JOB_HAULING, 1)
	var seeded := cap > 1 and bool(stock.get("ok", false)) and bool(carried.get("ok", false)) \
		and bool(ordered.get("ok", false)) and int(_totals(berries).total) == cap + 1 \
		and int(_controller.call("get_work_priority", CARRIER, WorkSettingsScript.JOB_PRODUCTION)) == 0 \
		and int(_controller.call("get_work_priority", SECOND, WorkSettingsScript.JOB_PRODUCTION)) == 1
	_check("role_stock_hauler_has_berry_but_only_second_can_cook", seeded)
	if not seeded:
		return
	var offers: Array = _controller.call("_production_candidates", [CARRIER, SECOND])
	var offer: Dictionary = offers[0] if offers.size() == 1 else {}
	_check("role_stock_cook_fetches_stored_input_instead_of_pinning_disabled_hauler",
		offer.get("work_kind") == "produce_fetch" and offer.get("storage") == bin
		and offer.get("carrier") == "", str(offer))
	_controller.call("debug_dispatch_now")
	_check("role_stock_enabled_cook_claims_original_order", str(_controller.call("debug_claim_owner", key)) == SECOND)
	# Observe the normal fetch, then put one extra berry in the hauler's hands
	# so a real two-unit delivery competes with the already active cook.
	var took_input := await _wait_until(func() -> bool:
		return int(colony.call("storage_remaining", bin)) == 1 \
			and int((colony.call("cargo_of", SECOND) as Dictionary).get("count", 0)) == 1, 300)
	var removed_extra: Dictionary = colony.call("remove_storage", bin, berries, 1)
	var held_extra: Dictionary = colony.call("add_cargo", CARRIER, berries, 1)
	var two_space := took_input and bool(removed_extra.get("ok", false)) and bool(held_extra.get("ok", false)) \
		and int(colony.call("storage_remaining", bin)) == 2 \
		and int((colony.call("cargo_of", CARRIER) as Dictionary).get("count", 0)) == 2
	var delivered_part := await _wait_until(func() -> bool:
		return int(colony.call("storage_total", bin, berries)) == cap - 1 \
			and int((colony.call("cargo_of", CARRIER) as Dictionary).get("count", 0)) == 1, 300)
	_check("role_stock_automatic_bulk_deposit_uses_extra_space_but_leaves_one",
		two_space and delivered_part and int(colony.call("storage_remaining", bin)) == 1
		and int(_controller.call("_automatic_storage_space", bin, berries)) == 0
		and int(_totals(berries).total) + int(_totals(meal).total) == cap + 1)
	var finished := await _wait_until(func() -> bool:
		return int(_totals(meal).total) == 1 and not bool(colony.call("production_enabled", stove)), 900)
	_check("role_stock_original_order_uses_one_berry_for_one_meal", finished and int(_totals(berries).total) == cap
		and int(colony.call("production_remaining", stove)) == 0 and str(_controller.call("debug_claim_owner", key)).is_empty(),
		"berries=%d meal=%d" % [int(_totals(berries).total), int(_totals(meal).total)])
	var in_bin := await _wait_until(func() -> bool:
		return int(colony.call("storage_total", bin, meal)) == 1, 900)
	_check("role_stock_meal_reaches_pantry_without_losing_raw_food", in_bin
		and int(colony.call("storage_total", bin, berries)) == cap - 1
		and int(_totals(berries).total) == cap and int(_totals(meal).total) == 1,
		"berries=%d meal_in_bin=%d meal_total=%d" % [int(colony.call("storage_total", bin, berries)),
			int(colony.call("storage_total", bin, meal)), int(_totals(meal).total)])
	if not in_bin:
		return

	# End-to-end ownership is established above. Now probe each release
	# condition in the same live world without advancing between mutations.
	colony.call("remove_storage", bin, meal, 1)
	_check("role_stock_without_order_or_meal_uses_full_capacity",
		int(_controller.call("_automatic_storage_space", bin, berries)) == 1)
	var out: Vector2i = colony.call("building_interact_tile", stove)
	var ground: Dictionary = _controller.call("debug_add_ground_items", out, meal, 1)
	_check("role_stock_waiting_meal_holds_a_slot_without_changing_manual_capacity",
		bool(ground.get("ok", false))
		and int(_controller.call("_automatic_storage_space", bin, berries)) == 0
		and int((colony.call("can_accept_storage", bin, berries, 1) as Dictionary).get("accepted", 0)) == 1)
	var alternative := _place_finished(BuildingTypesScript.TYPE_WOOD_FOOD_BIN, STORAGE_ORIGINS)
	_check("role_stock_another_food_bin_releases_the_automatic_slot", not alternative.is_empty()
		and int(_controller.call("_automatic_storage_space", bin, berries)) == 1)
	if not alternative.is_empty():
		_controller.call("demolish_building", alternative)
	_controller.call("debug_remove_ground_items", out, meal, 1)
	_check("role_stock_lost_meal_releases_the_slot",
		int(_controller.call("_automatic_storage_space", bin, berries)) == 1)

	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 0)
	_controller.call("command_set_production", stove, true, 1)
	var fetched := await _wait_until(func() -> bool:
		return int(colony.call("storage_remaining", bin)) == 2 \
			and str(_controller.call("debug_claim_owner", key)) == SECOND, 300)
	var reserved: bool = fetched and int(_controller.call("_automatic_storage_space", bin, berries)) == 1
	var paused: Dictionary = _controller.call("command_set_production", stove, false)
	_check("role_stock_cancelled_order_releases_slot_and_keeps_input", reserved and bool(paused.get("ok", false))
		and int(_controller.call("_automatic_storage_space", bin, berries)) == 2
		and int((colony.call("cargo_of", SECOND) as Dictionary).get("count", 0)) == 1)

	# Ground food must not deadlock the only hauler: nobody can pick up
	# a different item while holding berries, and cooking is now stopped.
	_set_priority(SECOND, WorkSettingsScript.JOB_HAULING, 0)
	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
	var top_up: Dictionary = colony.call("add_storage", bin, berries, 1)
	var pending: Dictionary = _controller.call("debug_add_ground_items", out, meal, 1)
	var before_last: int = int(_totals(berries).total)
	var sole_loaded := bool(top_up.get("ok", false)) and bool(pending.get("ok", false)) \
		and int(colony.call("storage_remaining", bin)) == 1 \
		and int((colony.call("cargo_of", CARRIER) as Dictionary).get("count", 0)) == 1
	var drained_cargo := await _wait_until(func() -> bool:
		return int((colony.call("cargo_of", CARRIER) as Dictionary).get("count", 0)) == 0, 240)
	_check("role_stock_ground_meal_does_not_lock_the_only_loaded_hauler",
		sole_loaded and drained_cargo and int(colony.call("storage_total", bin, berries)) == cap
		and int(_totals(berries).total) == before_last and int(_totals(meal).ground) == 1)


func _run_haul_role() -> void:
	var guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
	if guard.exact_home("uf-haul-role-").is_empty():
		_check("haul_role_isolation", false)
		return
	if not await _prepare_world("uf_haul_role"):
		_check("haul_role_world", false)
		return
	_controller.call("debug_split_profiles")
	var depot := _place_finished(BuildingTypesScript.TYPE_MINERAL_DEPOT, STORAGE_ORIGINS)
	_check("haul_role_finished_depot", not depot.is_empty())
	if depot.is_empty():
		return
	var colony: Object = _controller.call("colony_object")
	var ore := ItemTypesScript.ID_IRON_ORE
	var held: Dictionary = colony.call("add_cargo", CARRIER, ore, 1)
	var pile: Dictionary = await _seed(_seed_tile_near(_origin_tile(depot)), 1, ore)
	_check("haul_role_physical_ore", held.get("ok", false) and pile.get("ok", false)
		and int(_totals(ore).total) == 2)
	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
	var key := "haulstore:%s:pickup:%s" % [depot, ore]
	var offers: Array = _controller.call("_haul_candidates", [CARRIER, SECOND])
	_check("haul_role_active_carrier_prevents_duplicate_trip",
		not offers.any(func(row: Dictionary) -> bool: return row.key == key))
	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 0)
	_set_priority(SECOND, WorkSettingsScript.JOB_HAULING, 1)
	offers = _controller.call("_haul_candidates", [CARRIER, SECOND])
	_check("haul_role_off_duty_cargo_does_not_hide_ground_pickup",
		offers.any(func(row: Dictionary) -> bool: return row.key == key))
	var delivered: bool = await _wait_until(func() -> bool:
		return int(colony.call("storage_total", depot, ore)) == 1, 600)
	_check("haul_role_enabled_worker_stores_ground_ore_without_spending_other_cargo",
		delivered and int(_controller.call("carried_count_of", CARRIER)) == 1
		and int(_totals(ore).total) == 2)


func _run_industrial_materials() -> void:
	var slot := "uf_industrial_materials"
	var started: bool = await _prepare_world(slot)
	_check("industrial_materials_world", started)
	if not started:
		return
	var smelter: String = _place_finished(BuildingTypesScript.TYPE_IRON_SMELTER, WORKSHOP_ORIGINS)
	var depot: String = _place_finished(BuildingTypesScript.TYPE_MINERAL_DEPOT, STORAGE_ORIGINS)
	_check("industrial_materials_facilities", smelter != "" and depot != "")
	if smelter == "" or depot == "":
		return
	var colony: Object = _controller.call("colony_object")
	# Validate the new quantity gate before a full production cycle.
	var ore: String = ItemTypesScript.ID_IRON_ORE
	var ingot: String = ItemTypesScript.ID_IRON_INGOT
	var plank: String = ItemTypesScript.ID_WOOD_PLANK
	# One ore is insufficient for a batch. No doomed fetch assignment
	# should be emitted and the HUD must report waiting for input.
	_check("industrial_partial_stock", bool((colony.call("add_storage", depot, ore, 1) as Dictionary).get("ok", false)))
	_check("industrial_partial_order", bool((_controller.call("command_set_production", smelter, true, 1) as Dictionary).get("ok", false)))
	_check("industrial_insufficient_stock_no_candidate", (_controller.call("_production_candidates", [CARRIER]) as Array).is_empty())
	var report: Array = _controller.call("production_report")
	_check("industrial_insufficient_stock_status", report.size() == 1 and str(report[0].get("status", "")) == "waiting for input")
	_controller.call("command_set_production", smelter, false)
	colony.call("remove_storage", depot, ore, 1)
	var input: Dictionary = await _seed(_seed_tile_near(_origin_tile(depot)), 4, ore)
	_check("industrial_ore_physical_input", bool(input.get("ok", false)))
	for index in 2:
		_set_priority(_colonist_id(index), WorkSettingsScript.JOB_HAULING, 1)
	var ore_stored: bool = await _wait_until(func() -> bool:
		return int(colony.call("storage_total", depot, ore)) == 4, 9000)
	_check("industrial_ore_hauled", ore_stored)
	if not ore_stored:
		return
	for index in 2:
		_set_priority(_colonist_id(index), WorkSettingsScript.JOB_HAULING, 0)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	var actions: Dictionary = _context_for_building(smelter)
	_check("industrial_smelter_has_finite_order", _has_action(actions, "production_1"))
	# The player can order one or four units (or continuous production).
	# Exercise two independent one-unit orders rather than inventing a limit.
	var order: Dictionary = _controller.call("command_set_production", smelter, true, 1)
	_check("industrial_smelter_order", bool(order.get("ok", false)), str(order))
	if not bool(order.get("ok", false)):
		return
	var first: bool = await _wait_until(func() -> bool:
		return int(_ground_total(ingot)) == 1 \
			and not bool(colony.call("production_enabled", smelter)), 9000)
	_check("industrial_first_batch_stops", first and int(_totals(ore)["total"]) == 2)
	if not first:
		return
	order = _controller.call("command_set_production", smelter, true, 1)
	_check("industrial_second_order", bool(order.get("ok", false)), str(order))
	if not bool(order.get("ok", false)):
		return
	var made: bool = await _wait_until(func() -> bool:
		return int(_ground_total(ingot)) == 2 \
			and not bool(colony.call("production_enabled", smelter)), 9000)
	_check("industrial_two_ingots_from_four_ore", made and int(_totals(ore)["total"]) == 0)
	if not made:
		return
	for index in 2:
		_set_priority(_colonist_id(index), WorkSettingsScript.JOB_PRODUCTION, 0)
		_set_priority(_colonist_id(index), WorkSettingsScript.JOB_HAULING, 1)
	var stocked: bool = await _wait_until(func() -> bool:
		return int(colony.call("storage_total", depot, ingot)) == 2, 9000)
	_check("industrial_ingots_hauled", stocked)
	if not stocked:
		return
	var site: Dictionary = {}
	for origin in [Vector2i(18, 6), Vector2i(18, 10), Vector2i(18, 14),
			Vector2i(16, 14), Vector2i(20, 10), Vector2i(4, 16),
			Vector2i(8, 16), Vector2i(12, 16), Vector2i(16, 16)]:
		site = colony.call("place_blueprint", BuildingTypesScript.TYPE_REINFORCED_STOREHOUSE, origin)
		if bool(site.get("ok", false)):
			break
	var warehouse: String = str(site.get("id", ""))
	_check("industrial_reinforced_blueprint", warehouse != ""
		and colony.call("missing_materials", warehouse) == {plank: 4, ingot: 2}, str(site))
	if warehouse == "":
		return
	var wood: Dictionary = await _seed(_seed_tile_near(_origin_tile(warehouse)), 4, plank)
	_check("industrial_wood_bill_physical_input", bool(wood.get("ok", false)))
	for index in 2:
		_set_priority(_colonist_id(index), WorkSettingsScript.JOB_CONSTRUCTION, 1)
	var completed: bool = await _wait_until(func() -> bool:
		return bool(_controller.call("is_building_complete", warehouse)), 12000)
	_check("industrial_reinforced_built", completed and int(_totals(ingot)["total"]) == 0
		and int(_totals(plank)["total"]) == 0)
	if not completed:
		return
	_check("industrial_reinforced_capacity", int(colony.call("storage_capacity", warehouse)) == 360
		and (colony.call("storage_accepted_items", warehouse) as Array).has(ore))
	var extra: Dictionary = await _seed(_seed_tile_near(_origin_tile(warehouse)), 1, ore)
	_check("industrial_reinforced_receives_minerals", bool(extra.get("ok", false)))
	var extra_stored: bool = await _wait_until(func() -> bool:
		return int(colony.call("storage_total_all", ore)) == 1, 9000)
	_check("industrial_extra_ore_conserved", extra_stored)
	var saved: bool = bool(_controller.call("save_slot", slot))
	var loaded: Dictionary = _controller.call("load_slot", slot)
	_check("industrial_save_reload", saved and bool(loaded.get("ok", false)))
	if bool(loaded.get("ok", false)):
		colony = _controller.call("colony_object")
		_check("industrial_reloaded_buildings_and_stock", bool(colony.call("is_complete", warehouse))
			and int(colony.call("storage_capacity", warehouse)) == 360
			and int(colony.call("storage_total_all", ore)) == 1
			and not bool(colony.call("production_enabled", smelter)))


func _run_persistence_checks() -> void:
	_check("persist_world_started", await _prepare_world(SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("persist_buildings_placed", workshop != "" and storage != "", "%s / %s" % [workshop, storage])
	if workshop == "" or storage == "":
		return
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 4)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", workshop, true)
	var started: bool = await _wait_until(func() -> bool:
		return float(colony.call("production_progress", workshop)) > 0.0, 2400)
	_check("persist_progress_started", started, str(colony.call("production_progress", workshop)))
	var progress_before: float = float(colony.call("production_progress", workshop))
	_check("persist_save_ok", bool(_controller.call("save_slot", SLOT)),
		str(_controller.call("last_save_error")))
	var loaded: Dictionary = _controller.call("load_slot", SLOT)
	_check("persist_load_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	await _wait_frames(6)
	colony = _controller.call("colony_object")
	_check("persist_order_restored", bool(colony.call("production_enabled", workshop)))
	_check("persist_progress_restored",
		float(colony.call("production_progress", workshop)) >= progress_before,
		"%f >= %f" % [float(colony.call("production_progress", workshop)), progress_before])
	# A claim is transient work state, never part of the save. After a load it can
	# only exist because a live colonist is really working this bench again: an
	# owner that is not on a production leg would be a claim restored from disk.
	var claim_owner: String = str(_controller.call("debug_claim_owner",
		"produce:%s" % workshop))
	var claim_rebuilt: bool = true
	if claim_owner != "":
		claim_rebuilt = false
		for index in 2:
			if _colonist_id(index) != claim_owner:
				continue
			var kind: String = str(_controller.call("colonist_work_kind", index))
			claim_rebuilt = kind == "produce" or kind == "produce_fetch"
	_check("persist_no_claim_survives_the_load", claim_rebuilt,
		"owner=%s" % claim_owner)
	# The save must not duplicate the carried input either: whatever the worker
	# held is still exactly one item, and the crate still owns the rest.
	var after: Dictionary = _totals()
	_check("persist_conserved_and_bounded",
		int(after["total"]) == 4 and int(after["carried"]) <= 1, JSON.stringify(after))


# ------------------------------------------------- cross-process save / load

func _run_prepare() -> void:
	_check("prepare_world_started", await _prepare_world(SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("prepare_buildings_placed", workshop != "" and storage != "", "%s / %s" % [workshop, storage])
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 5)
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_PLANK, 2)
	_controller.call("command_set_production", workshop, true)
	colony.call("advance_production", workshop, 2.0)
	_check("prepare_save_ok", bool(_controller.call("save_slot", SLOT)),
		str(_controller.call("last_save_error")))
	_report["expected"] = {
		"slot": SLOT, "workshop": workshop, "storage": storage,
		"enabled": true, "progress": 2.0, "logs": 5, "planks": 2,
	}
	_write_report(RESTART_REPORT_PATH + ".prepare")


func _run_verify() -> void:
	var autoload: Dictionary = _controller.get("session_autoload_result")
	_check("verify_autoload_ok", bool(autoload.get("ok", false)), str(autoload.get("error", "")))
	_check("verify_native_schema", int(autoload.get("migrated_from_version", -1)) == 0,
		"native v%d" % ColonyStateScript.SCHEMA_VERSION)
	var expected: Dictionary = _read_report(RESTART_REPORT_PATH + ".prepare").get("expected", {})
	var workshop: String = str(expected.get("workshop", ""))
	var storage: String = str(expected.get("storage", ""))
	_check("verify_expected_available", workshop != "" and storage != "", str(expected))
	var colony: Object = _controller.call("colony_object")
	_check("verify_order_restored",
		bool(colony.call("production_enabled", workshop)) == bool(expected.get("enabled", false)))
	_check("verify_progress_restored",
		is_equal_approx(float(colony.call("production_progress", workshop)),
			float(expected.get("progress", -1.0))),
		str(colony.call("production_progress", workshop)))
	_check("verify_logs_restored",
		int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG))
			== int(expected.get("logs", -1)))
	_check("verify_planks_restored",
		int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_PLANK))
			== int(expected.get("planks", -1)))


# ------------------------------------------- carrier recovery (issue #77 review)

## Process A: keep the first stable id busy with real move orders while the
## second colonist performs the real storage -> cargo fetch. Both colonists keep
## production priority 1 the whole time, so after the restart the first stable
## id is still evaluated before the carrier and must be filtered out.
func _run_carrier_prepare() -> void:
	_check("carrier_prepare_world_started", await _prepare_world(CARRIER_SLOT), "fresh world")
	_check("carrier_prepare_two_colonists",
		_colonist_id(0) == CARRIER and _colonist_id(1) == SECOND,
		"%s / %s" % [_colonist_id(0), _colonist_id(1)])
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("carrier_prepare_buildings_placed", workshop != "" and storage != "",
		"%s / %s" % [workshop, storage])
	if workshop == "" or storage == "":
		return
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_set_priority(SECOND, WorkSettingsScript.JOB_PRODUCTION, 1)
	var rows: Array = _controller.call("work_report") as Array
	_check("carrier_prepare_two_priorities_equal",
		rows.size() >= 2 \
			and int((rows[0] as Dictionary).get("production", -1)) == 1 \
			and int((rows[1] as Dictionary).get("production", -1)) == 1,
		str(rows))
	_check("carrier_prepare_first_id_evaluated_first",
		rows.size() >= 2 and str((rows[0] as Dictionary).get("id", "")) == CARRIER \
			and str((rows[1] as Dictionary).get("id", "")) == SECOND,
		str(rows))
	# Occupy Colonist0 before the order can emit a fetch candidate. These are
	# ordinary player move commands, not cargo edits or scheduler shortcuts.
	_controller.call("select_colonist", 0)
	var detours: Array = _detour_tiles(colony.call("building_interact_tile", storage))
	_check("carrier_prepare_detour_tiles", detours.size() > 0, str(detours))
	if detours.size() == 0:
		return
	_issue_detour(detours, 0)
	_check("carrier_prepare_order_on",
		bool((_controller.call("command_set_production", workshop, true) as Dictionary).get("ok", false)))
	var fetched_by_second: bool = false
	for i in 2400:
		if i % 4 == 0:
			_issue_detour(detours, i / 4)
		await get_tree().process_frame
		if int(_controller.call("carried_count_of", SECOND)) == 1:
			fetched_by_second = true
			break
	_check("carrier_prepare_second_fetched_the_log", fetched_by_second,
		"first=%d second=%d stored=%d" % [
			int(_controller.call("carried_count_of", CARRIER)),
			int(_controller.call("carried_count_of", SECOND)),
			int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG))])
	_check("carrier_prepare_first_carries_nothing",
		int(_controller.call("carried_count_of", CARRIER)) == 0,
		"carried=%d" % int(_controller.call("carried_count_of", CARRIER)))
	_check("carrier_prepare_storage_released_one_log",
		int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)) == 0,
		"stored=%d" % int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)))
	var snapshot: Dictionary = _carrier_snapshot(workshop, storage)
	_check("carrier_prepare_claim_held_by_second",
		str(snapshot.get("claim_owner", "")) == SECOND, JSON.stringify(snapshot))
	_check("carrier_prepare_failed_count_clean",
		int(snapshot.get("failed", -1)) == 0, JSON.stringify(snapshot))
	_check("carrier_prepare_one_log_no_plank",
		int(snapshot.get("logs_total", -1)) == 1 \
			and int(snapshot.get("planks_total", -1)) == 0, JSON.stringify(snapshot))
	_check("carrier_prepare_save_ok", bool(_controller.call("save_slot", CARRIER_SLOT)),
		str(_controller.call("last_save_error")))
	_report["expected"] = snapshot
	_write_report(CARRIER_REPORT_PATH + ".prepare")


## Process B: a fresh Godot process loads the slot through the real autoload
## entry. Simulation starts paused so the initial, pre-dispatch state can be
## inspected before the scheduler gets a chance to rebuild any claim.
func _run_carrier_verify() -> void:
	_controller.call("set_simulation_paused", true)
	var autoload: Dictionary = _controller.get("session_autoload_result")
	_check("carrier_verify_autoload_ok", bool(autoload.get("ok", false)),
		str(autoload.get("error", "")))
	if not bool(autoload.get("ok", false)):
		_controller.call("set_simulation_paused", false)
		return
	# The slot can be decoded before the saved positions are walkable. Try
	# dispatch while the placement plan is pending, then wait for settlement.
	if _controller.call("actor_location_restore_pending"):
		_controller.call("set_simulation_paused", false)
		var early: int = _controller.call("debug_dispatch_now")
		_controller.call("set_simulation_paused", true)
		_check("carrier_no_claim_from_template", early == 0, "claims=%d" % early)
		for frame in 600:
			if not _controller.call("actor_location_restore_pending"):
				break
			await get_tree().process_frame
	_check("carrier_placement_ready", not _controller.call("save_blocked"))
	var expected: Dictionary = _read_report(CARRIER_REPORT_PATH + ".prepare").get("expected", {})
	var workshop: String = str(expected.get("workshop", ""))
	var storage: String = str(expected.get("storage", ""))
	_check("carrier_verify_expected_available", workshop != "" and storage != "", str(expected))
	if workshop == "" or storage == "":
		_controller.call("set_simulation_paused", false)
		return
	var key: String = "produce:%s" % workshop
	var colony: Object = _controller.call("colony_object")
	_check("carrier_verify_order_restored",
		bool(colony.call("production_enabled", workshop)) == bool(expected.get("enabled", false)))
	var progress: float = float(colony.call("production_progress", workshop))
	_check("carrier_verify_progress_restored",
		progress >= float(expected.get("progress", 0.0)) - 0.001 \
			and progress < RecipeTypesScript.seconds_of(RECIPE), str(progress))
	var rows: Array = _controller.call("work_report") as Array
	_check("carrier_verify_priorities_equal",
		rows.size() >= 2 \
			and int((rows[0] as Dictionary).get("production", -1)) == 1 \
			and int((rows[1] as Dictionary).get("production", -1)) == 1,
		str(rows))
	_check("carrier_verify_first_id_evaluated_first",
		rows.size() >= 2 and str((rows[0] as Dictionary).get("id", "")) == CARRIER \
			and str((rows[1] as Dictionary).get("id", "")) == SECOND,
		str(rows))
	var second_cargo: Dictionary = colony.call("cargo_of", SECOND) as Dictionary
	_check("carrier_verify_second_cargo_restored",
		str(second_cargo.get("item_type_id", "")) == ItemTypesScript.ID_WOOD_LOG \
			and int(second_cargo.get("count", 0)) == 1 \
			and int(_controller.call("carried_count_of", SECOND)) == 1,
		JSON.stringify(second_cargo))
	_check("carrier_verify_first_cargo_empty",
		int(_controller.call("carried_count_of", CARRIER)) == 0,
		"carried=%d" % int(_controller.call("carried_count_of", CARRIER)))
	_check("carrier_verify_storage_still_empty",
		int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)) == 0,
		"stored=%d" % int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)))
	# Claims are transient. At this point one may exist only because the live
	# scheduler already rebuilt it for the carrier on a production leg.
	var initial_claim: String = str(_controller.call("debug_claim_owner", key))
	_check("carrier_verify_no_stale_claim",
		initial_claim == "" \
			or (initial_claim == SECOND \
				and _is_produce_kind(str(_controller.call("colonist_work_kind", 1)))),
		"owner=%s" % initial_claim)
	var failed_before: int = int(_controller.call("debug_failures_for", key))
	_check("carrier_verify_failed_count_restored_clean",
		failed_before == int(expected.get("failed", -1)),
		"before=%d expected=%d" % [failed_before, int(expected.get("failed", -1))])
	var initial_logs: int = int((_totals(ItemTypesScript.ID_WOOD_LOG))["total"])
	var initial_planks: int = int((_totals(ItemTypesScript.ID_WOOD_PLANK))["total"])
	var units_before: int = initial_logs + initial_planks
	_check("carrier_verify_initial_conserved",
		initial_logs == int(expected.get("logs_total", -1)) \
			and initial_planks == int(expected.get("planks_total", -1)),
		"logs=%d planks=%d expected=%s" % [initial_logs, initial_planks, JSON.stringify(expected)])
	_controller.call("set_simulation_paused", false)
	_controller.call("debug_dispatch_now")
	var claim: String = str(_controller.call("debug_claim_owner", key))
	_check("carrier_verify_second_reclaims_the_job",
		claim == SECOND \
			or _is_produce_kind(str(_controller.call("colonist_work_kind", 1))),
		"owner=%s kind=%s" % [claim, str(_controller.call("colonist_work_kind", 1))])
	_check("carrier_verify_first_did_not_take_the_job",
		claim != CARRIER \
			and not _is_produce_kind(str(_controller.call("colonist_work_kind", 0))),
		"owner=%s kind=%s" % [claim, str(_controller.call("colonist_work_kind", 0))])
	var saw_second_work: bool = claim == SECOND \
		or _is_produce_kind(str(_controller.call("colonist_work_kind", 1)))
	var failure_stayed_clean: bool = true
	var first_stayed_idle: bool = true
	var target_planks: int = initial_planks + 1
	for i in 3600:
		await get_tree().process_frame
		if int(_controller.call("debug_failures_for", key)) != failed_before:
			failure_stayed_clean = false
			break
		var owner: String = str(_controller.call("debug_claim_owner", key))
		var first_kind: String = str(_controller.call("colonist_work_kind", 0))
		if owner == CARRIER or _is_produce_kind(first_kind):
			first_stayed_idle = false
			break
		if owner == SECOND or _is_produce_kind(str(_controller.call("colonist_work_kind", 1))):
			saw_second_work = true
		if int((_totals(ItemTypesScript.ID_WOOD_PLANK))["total"]) >= target_planks:
			break
	_check("carrier_verify_failed_count_never_increased", failure_stayed_clean,
		"final=%d before=%d" % [int(_controller.call("debug_failures_for", key)), failed_before])
	_check("carrier_verify_first_never_ran_produce", first_stayed_idle)
	_check("carrier_verify_second_worked_the_job", saw_second_work)
	var final_logs: int = int((_totals(ItemTypesScript.ID_WOOD_LOG))["total"])
	var final_planks: int = int((_totals(ItemTypesScript.ID_WOOD_PLANK))["total"])
	_check("carrier_verify_log_consumed_exactly_once",
		final_logs == initial_logs - 1, "logs=%d expected=%d" % [final_logs, initial_logs - 1])
	_check("carrier_verify_exactly_one_plank",
		final_planks == target_planks, "planks=%d expected=%d" % [final_planks, target_planks])
	_check("carrier_verify_conserved",
		final_logs + final_planks == units_before,
		"logs=%d planks=%d units=%d expected=%d" % [
			final_logs, final_planks, final_logs + final_planks, units_before])
	_check("carrier_verify_first_still_holds_nothing",
		int(_controller.call("carried_count_of", CARRIER)) == 0,
		"carried=%d" % int(_controller.call("carried_count_of", CARRIER)))


# -------------------------------------------------------- status / logistics

## One crate log only: the HUD must follow the carrier, not the empty crate.
func _run_workshop_staffing_hint() -> void:
	_check("staffing_fresh_world", await _prepare_world(STATUS_SLOT), "fresh world")
	_controller.call("set_simulation_paused", true)
	var workshop := _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage := _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("staffing_workshop_and_storage", workshop != "" and storage != "")
	if workshop == "" or storage == "":
		return
	var colony: Object = _controller.call("colony_object")
	var interact: Vector2i = colony.call("building_interact_tile", workshop)
	_controller.call("debug_move_colonist_keep_work", 0, ExplorationScript.tile_center_world(interact))
	var fog: Object = _controller.get("fog")
	fog.call("refresh_visible")
	var origin := _origin_tile(workshop)
	_focus(origin)
	await _wait_frames(2)
	var hit: Dictionary = _controller.call("inspect_at_screen", _world_to_screen(origin))
	_check("staffing_real_inspection_target", hit.get("id") == workshop and hit.get("visible", false))
	_controller.call("command_set_production", workshop, true, 1)
	var target: Dictionary = _controller.call("inspect_target")
	var row: Dictionary = target.get("production", {})
	_check("staffing_missing_input_keeps_its_own_hint", row.get("status") == "waiting for input"
		and not target.get("production_staffing_needed", false))
	var seeded: Dictionary = colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 1)
	_check("staffing_input_present_for_finite_order", seeded.get("ok", false)
		and int(colony.call("production_remaining", workshop)) == 1)
	target = _controller.call("inspect_target")
	row = target.get("production", {})
	_check("staffing_status_without_workers", row.get("status") == "waiting for worker"
		and target.get("production_staffing_needed", false))
	var before_locale := TranslationServer.get_locale()
	for expectation in [
		["en", "Select one resident, then right-click this workshop to open Production work. Or use Colonists / Work."],
		["zh_CN", "选中一名居民，再右键工坊打开生产分工。也可用「殖民者 / 工作」。"],
		["zh_TW", "選中一名居民，再右鍵工坊開啟生產分工。也可用「殖民者 / 工作」。"],
		["fr", "Sélectionnez un colon, puis faites un clic droit sur cet atelier pour ouvrir ses tâches de production. Ou passez par Colons / Travail."],
	]:
		TranslationServer.set_locale(expectation[0])
		_check("staffing_inspector_" + expectation[0], Text.inspection_lines(target).contains(expectation[1]))
	TranslationServer.set_locale(before_locale)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	target = _controller.call("inspect_target")
	row = target.get("production", {})
	_check("staffing_enabled_immediately_retracts_hint", row.get("status") == "waiting for worker"
		and not target.get("production_staffing_needed", false)
		and not Text.inspection_lines(target).contains(tr("Enable production in Colonists / Work")))
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 0)
	_controller.call("command_set_production", workshop, false)
	target = _controller.call("inspect_target")
	row = target.get("production", {})
	_check("staffing_paused_order_keeps_its_own_status", row.get("status") == "order off"
		and not target.get("production_staffing_needed", false))
	_controller.call("command_set_production", workshop, true, 1)
	var memory: Object = _controller.call("map_memory")
	memory.call("clear_visible")
	target = _controller.call("inspect_target")
	_check("staffing_fogged_workshop_keeps_own_order", not target.get("visible", true)
		and target.get("production", {}).get("remaining") == 1 and target.get("can_pause_production", false))
	fog.call("refresh_visible")


func _run_status_one_log() -> void:
	_check("status_world_started", await _prepare_world(STATUS_SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("status_buildings_placed", workshop != "" and storage != "", "%s / %s" % [workshop, storage])
	if workshop == "" or storage == "":
		return
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", workshop, true)
	_check("status_order_on", bool(colony.call("production_enabled", workshop)))
	_check("status_seed_is_exactly_one",
		int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)) == 1,
		str(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)))
	var fetched: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) == 1, 2400)
	_check("status_one_log_fetched_by_real_work", fetched,
		"carried=%d stored=%d" % [int(_controller.call("carried_count_of", CARRIER)),
			int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG))])
	_check("status_storage_empty_after_fetch",
		int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)) == 0)
	var waiting_word: String = tr("waiting for %s") % Text.item_name(ItemTypesScript.ID_WOOD_LOG)
	var sites: String = _hud_sites_text()
	_check("status_report_not_waiting_for_input_after_fetch",
		str(_report_row().get("status", "")) != "waiting for input", JSON.stringify(_report_row()))
	_check("status_hud_not_waiting_for_wood_after_fetch",
		not sites.contains(waiting_word), sites.replace("\n", " | "))
	# The carrier is walking the produce leg: the report must say so even though
	# the crate is empty and the colonist has not started the clock yet.
	var carrying: bool = await _wait_until(func() -> bool:
		return str(_report_row().get("status", "")) == "carrying input", 2400)
	var row: Dictionary = _report_row()
	_check("status_reports_carrying_input", carrying, JSON.stringify(row))
	_check("status_carrier_derived_from_cargo", str(row.get("carrier", "")) == CARRIER,
		JSON.stringify(row))
	sites = _hud_sites_text()
	_check("status_hud_shows_carrying_input", sites.contains(tr("carrying input")),
		sites.replace("\n", " | "))
	var working_word: String = tr("working %.1f/%.1fs").split(" ")[0]
	var working: bool = await _wait_until(func() -> bool:
		var report: Dictionary = _report_row()
		return str(report.get("status", "")) == "working" \
			and float(report.get("progress", 0.0)) > 0.0, 3600)
	row = _report_row()
	_check("status_reports_working_with_progress", working, JSON.stringify(row))
	sites = _hud_sites_text()
	_check("status_hud_shows_working", sites.contains(working_word), sites.replace("\n", " | "))
	var produced: bool = await _wait_until(func() -> bool:
		return int(_plank_total()) == 1, 3600)
	_check("status_one_log_produced_one_plank", produced, "planks=%d" % int(_plank_total()))
	var totals: Dictionary = _totals()
	_check("status_one_log_consumed_exactly_once", int(totals["total"]) == 0,
		JSON.stringify(totals))
	_check("status_one_log_conserved", int(totals["total"]) + int(_plank_total()) == 1,
		"logs=%d planks=%d" % [int(totals["total"]), int(_plank_total())])


## Three targeted negative cases. None of them fakes cargo: either the real
## scheduler hands out the leg first, or the real fetch has already committed.
func _run_logistics_negative() -> void:
	await _negative_storage_refusal()
	await _negative_storage_unreachable()
	await _negative_workshop_unreachable()


## A: storage refuses the removal before the first transfer commits.
func _negative_storage_refusal() -> void:
	_check("neg_storage_refusal_world_started", await _prepare_world(NEGATIVE_SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("neg_storage_refusal_buildings_placed",
		workshop != "" and storage != "", "%s / %s" % [workshop, storage])
	if workshop == "" or storage == "":
		return
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", workshop, true)
	_controller.call("debug_inject_transfer_fault", "produce_storage")
	var assigned: bool = await _wait_until(func() -> bool:
		return str(_controller.call("debug_claim_owner", "produce:%s" % workshop)) != "", 1200)
	_check("neg_storage_refusal_claim_assigned", assigned)
	await _wait_frames(240)
	_controller.call("debug_clear_transfer_fault")
	var key: String = "produce:%s" % workshop
	var totals: Dictionary = _totals()
	_check("neg_storage_refusal_log_stays_in_storage",
		int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)) == 1 \
			and int(_controller.call("carried_count_of", CARRIER)) == 0,
		"stored=%d carried=%d" % [
			int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)),
			int(_controller.call("carried_count_of", CARRIER))])
	_check("neg_storage_refusal_no_plank", int(_plank_total()) == 0)
	_check("neg_storage_refusal_conserved", int(totals["total"]) == 1, JSON.stringify(totals))
	var owner: String = str(_controller.call("debug_claim_owner", key))
	# A transient refusal may immediately be retried by the same live worker;
	# that is not a stale claim. It must either be released or still be on a
	# real production leg, and it must be fully free once the unit completes.
	_check("neg_storage_refusal_claim_is_not_stale",
		owner == "" or (owner == CARRIER
			and _is_produce_kind(str(_controller.call("colonist_work_kind", 0)))), owner)
	_check("neg_storage_refusal_not_permanently_blocked",
		int(_controller.call("debug_failures_for", key)) < 3,
		str(_controller.call("debug_failures_for", key)))
	var recovered: bool = await _wait_until(func() -> bool:
		return int(_plank_total()) == 1, 3600)
	_check("neg_storage_refusal_recovers_after_fault_clear", recovered,
		"planks=%d" % int(_plank_total()))
	var after: Dictionary = _totals()
	_check("neg_storage_refusal_recovery_conserved",
		int(after["total"]) + int(_plank_total()) == 1, JSON.stringify(after))
	_check("neg_storage_refusal_claim_released_after_recovery",
		str(_controller.call("debug_claim_owner", key)) == "",
		str(_controller.call("debug_claim_owner", key)))


## A (continued): the fetch leg exists, then the route to the crate is cut.
func _negative_storage_unreachable() -> void:
	_check("neg_storage_unreachable_world_started", await _prepare_world(NEGATIVE_SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("neg_storage_unreachable_buildings_placed",
		workshop != "" and storage != "", "%s / %s" % [workshop, storage])
	if workshop == "" or storage == "":
		return
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", workshop, true)
	var assigned: bool = await _wait_until(func() -> bool:
		return str(_controller.call("colonist_work_kind", 0)) == "produce_fetch" \
			and str(_controller.call("debug_claim_owner", "produce:%s" % workshop)) != "", 1200)
	_check("neg_storage_unreachable_real_fetch_assigned", assigned)
	_controller.call("set_simulation_paused", true)
	var tiles: Array = _site_tiles(colony.call("building_interact_tile", storage))
	_block_site(tiles)
	_teleport_worker_away(0)
	_controller.call("set_simulation_paused", false)
	var released: bool = await _wait_work_released(workshop, 900)
	_check("neg_storage_unreachable_releases_claim", released)
	_check("neg_storage_unreachable_log_stays_in_storage",
		int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)) == 1 \
			and int(_controller.call("carried_count_of", CARRIER)) == 0,
		"stored=%d carried=%d" % [
			int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)),
			int(_controller.call("carried_count_of", CARRIER))])
	_check("neg_storage_unreachable_no_plank", int(_plank_total()) == 0)
	var totals: Dictionary = _totals()
	_check("neg_storage_unreachable_conserved", int(totals["total"]) == 1, JSON.stringify(totals))
	_check("neg_storage_unreachable_not_permanently_blocked",
		int(_controller.call("debug_failures_for", "produce:%s" % workshop)) < 3,
		str(_controller.call("debug_failures_for", "produce:%s" % workshop)))
	_unblock_site(tiles)
	_controller.call("debug_dispatch_now")
	var recovered: bool = await _wait_until(func() -> bool:
		return int(_plank_total()) == 1, 3600)
	_check("neg_storage_unreachable_recovers_after_route_returns", recovered,
		"planks=%d" % int(_plank_total()))
	var after: Dictionary = _totals()
	_check("neg_storage_unreachable_recovery_conserved",
		int(after["total"]) + int(_plank_total()) == 1, JSON.stringify(after))


## B: the log is already in cargo, then the bench route becomes unreachable.
func _negative_workshop_unreachable() -> void:
	_check("neg_workshop_unreachable_world_started", await _prepare_world(NEGATIVE_SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("neg_workshop_unreachable_buildings_placed",
		workshop != "" and storage != "", "%s / %s" % [workshop, storage])
	if workshop == "" or storage == "":
		return
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, 1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", workshop, true)
	var carrying: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) == 1 \
			and str(_report_row().get("status", "")) == "carrying input", 2400)
	_check("neg_workshop_unreachable_real_cargo_taken", carrying, JSON.stringify(_report_row()))
	_controller.call("set_simulation_paused", true)
	var tiles: Array = _site_tiles(colony.call("building_interact_tile", workshop))
	_block_site(tiles)
	_teleport_worker_away(0)
	_controller.call("set_simulation_paused", false)
	var released: bool = await _wait_work_released(workshop, 900)
	_check("neg_workshop_unreachable_releases_claim", released)
	_check("neg_workshop_unreachable_cargo_keeps_the_log",
		int(_controller.call("carried_count_of", CARRIER)) == 1,
		"carried=%d" % int(_controller.call("carried_count_of", CARRIER)))
	_check("neg_workshop_unreachable_no_plank", int(_plank_total()) == 0)
	var totals: Dictionary = _totals()
	_check("neg_workshop_unreachable_conserved", int(totals["total"]) == 1, JSON.stringify(totals))
	_check("neg_workshop_unreachable_not_permanently_blocked",
		int(_controller.call("debug_failures_for", "produce:%s" % workshop)) < 3,
		str(_controller.call("debug_failures_for", "produce:%s" % workshop)))
	_unblock_site(tiles)
	_controller.call("debug_dispatch_now")
	var recovered: bool = await _wait_until(func() -> bool:
		return int(_plank_total()) == 1, 3600)
	_check("neg_workshop_unreachable_recovers_after_route_returns", recovered,
		"planks=%d" % int(_plank_total()))
	var after: Dictionary = _totals()
	_check("neg_workshop_unreachable_cargo_consumed_once",
		int(_controller.call("carried_count_of", CARRIER)) == 0
			and int(after["total"]) == 0 and int(_plank_total()) == 1,
		"%s planks=%d" % [JSON.stringify(after), int(_plank_total())])


func _report_row() -> Dictionary:
	var rows: Array = _controller.call("production_report") as Array
	if rows.is_empty():
		return {}
	return rows[0] as Dictionary


func _hud_sites_text() -> String:
	var hud: Object = _controller.get_node_or_null("HUD") as Object
	if hud == null:
		return ""
	if hud.has_method("refresh_now"):
		hud.call("refresh_now")
	return str(hud.call("_sites_text"))


func _site_tiles(tile: Vector2i) -> Array:
	var out: Array = [tile]
	for offset in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1),
			Vector2i(-1, -1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(1, 1)]:
		out.append(tile + offset)
	return out


func _block_site(tiles: Array) -> void:
	for tile_v in tiles:
		_controller.call("debug_block_tile", tile_v)


func _unblock_site(tiles: Array) -> void:
	for tile_v in tiles:
		_controller.call("debug_unblock_tile", tile_v)


func _teleport_worker_away(index: int) -> void:
	# Keep the command so this is a route failure, not a cancelled order.
	_controller.call("debug_move_colonist_keep_work", index,
		ExplorationScript.tile_center_world(Vector2i(2, 2)))


func _wait_work_released(workshop: String, frames: int) -> bool:
	var key: String = "produce:%s" % workshop
	return await _wait_until(func() -> bool:
		return str(_controller.call("debug_claim_owner", key)) == "" \
			and str(_controller.call("colonist_work_kind", 0)) == "", frames)


func _is_produce_kind(kind: String) -> bool:
	return kind == "produce" or kind == "produce_fetch"


# ------------------------------------------- multi-storage fetch / HUD labels

## Two loaded crates, the nearer one cut off. The old provider picked one crate
## by straight-line distance before navigation ran, so a blocked near crate
## stopped the order even though a far crate was reachable. The fix emits every
## loaded crate as a fetch candidate and lets the existing path measurement pick
## the reachable one; this test drives that through real dispatch and walking.
func _run_multi_storage() -> void:
	_check("multi_world_started", await _prepare_world(MULTI_SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	_check("multi_workshop_placed", workshop != "", workshop)
	if workshop == "":
		return
	# Place two crates from separated corners of the origin table so blocking
	# one approach cannot accidentally block the other. Each call retries its
	# own origins; the second list excludes every origin the first consumed.
	var first_origins: Array[Vector2i] = [Vector2i(12, 6), Vector2i(14, 6), Vector2i(14, 10)]
	var second_origins: Array[Vector2i] = [Vector2i(4, 12), Vector2i(6, 12), Vector2i(2, 8)]
	var first: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, first_origins)
	var second: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, second_origins)
	_check("multi_two_storages_placed", first != "" and second != "",
		"%s / %s" % [first, second])
	if first == "" or second == "":
		return
	var colony: Object = _controller.call("colony_object")
	var bench: Vector2i = _interact_tile(workshop)
	var first_tile: Vector2i = _interact_tile(first)
	var second_tile: Vector2i = _interact_tile(second)
	var first_dist: int = absi(first_tile.x - bench.x) + absi(first_tile.y - bench.y)
	var second_dist: int = absi(second_tile.x - bench.x) + absi(second_tile.y - bench.y)
	var near: String = first if first_dist <= second_dist else second
	var far: String = second if first_dist <= second_dist else first
	var near_tile: Vector2i = first_tile if first_dist <= second_dist else second_tile
	_seed_crate(colony, near, 2)
	_seed_crate(colony, far, 2)
	# The generated world can leave loose logs on the ground; the invariant is
	# measured against this authoritative baseline, not a hard-coded unit count.
	var logs_before: int = int((_totals())["total"])
	var planks_before: int = int(_plank_total())
	_check("multi_near_crate_is_closer", first_dist != second_dist,
		"near=%d far=%d" % [mini(first_dist, second_dist), maxi(first_dist, second_dist)])
	_check("multi_both_crates_loaded",
		int(colony.call("storage_total", near, ItemTypesScript.ID_WOOD_LOG)) == 2 \
			and int(colony.call("storage_total", far, ItemTypesScript.ID_WOOD_LOG)) == 2)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", workshop, true)
	# Cut the near crate's interaction tile and every approach cell before the
	# first dispatch. The far crate's approach stays untouched.
	var near_tiles: Array = _site_tiles(near_tile)
	_block_site(near_tiles)
	var carried_near: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) == 1, 3600)
	_check("multi_fetch_succeeded_from_reachable_crate", carried_near,
		"carried=%d near=%d far=%d" % [int(_controller.call("carried_count_of", CARRIER)),
			int(colony.call("storage_total", near, ItemTypesScript.ID_WOOD_LOG)),
			int(colony.call("storage_total", far, ItemTypesScript.ID_WOOD_LOG))])
	_check("multi_near_crate_untouched",
		int(colony.call("storage_total", near, ItemTypesScript.ID_WOOD_LOG)) == 2,
		"near=%d" % int(colony.call("storage_total", near, ItemTypesScript.ID_WOOD_LOG)))
	_check("multi_far_crate_paid_exactly_one",
		int(colony.call("storage_total", far, ItemTypesScript.ID_WOOD_LOG)) == 1,
		"far=%d" % int(colony.call("storage_total", far, ItemTypesScript.ID_WOOD_LOG)))
	_check("multi_carrier_holds_one_log",
		int(_controller.call("carried_count_of", CARRIER)) == 1)
	var totals: Dictionary = _totals()
	_check("multi_no_item_loss_after_fetch", int(totals["total"]) == logs_before,
		"%s before=%d" % [JSON.stringify(totals), logs_before])
	var key: String = "produce:%s" % workshop
	_check("multi_failed_target_not_charged_for_detour",
		int(_controller.call("debug_failures_for", key)) == 0,
		str(_controller.call("debug_failures_for", key)))
	var produced: bool = await _wait_until(func() -> bool:
		return int(_plank_total()) == planks_before + 1, 3600)
	_check("multi_produced_one_plank", produced,
		"planks=%d before=%d" % [int(_plank_total()), planks_before])
	var after: Dictionary = _totals()
	_check("multi_far_crate_only_deducted_once",
		int(colony.call("storage_total", far, ItemTypesScript.ID_WOOD_LOG)) == 1,
		"far=%d" % int(colony.call("storage_total", far, ItemTypesScript.ID_WOOD_LOG)))
	_check("multi_near_crate_still_untouched",
		int(colony.call("storage_total", near, ItemTypesScript.ID_WOOD_LOG)) == 2)
	_check("multi_conserved_after_production",
		int(after["total"]) + int(_plank_total()) == logs_before + planks_before,
		"%s planks=%d before=%d+%d" % [JSON.stringify(after), int(_plank_total()),
			logs_before, planks_before])
	_check("multi_single_conversion",
		int(after["total"]) == logs_before - 1 \
			and int(_plank_total()) == planks_before + 1,
		"logs=%d planks=%d before=%d+%d" % [int(after["total"]), int(_plank_total()),
			logs_before, planks_before])
	var released: bool = await _wait_work_released(workshop, 900)
	_check("multi_claim_released_after_production", released,
		"owner=%s" % str(_controller.call("debug_claim_owner", key)))
	_unblock_site(near_tiles)


# ----------------------------------- candidate scan fairness (nine crates)

## A colony can own more loaded crates than the production candidate cap. When
## the cap kept re-offering the same stable-id prefix, eight walled-off crates
## hid the only reachable ninth crate forever: the workshop re-measured the same
## unreachable targets every pass and never produced. This drives that colony
## through real dispatch and walking, with the eight prefix crates' interaction
## cells blocked so their path measurement is a real refusal, not a guess.
func _run_storage_scan() -> void:
	_check("scan_world_started", await _prepare_world(SCAN_SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	_check("scan_workshop_placed", workshop != "", workshop)
	if workshop == "":
		return
	var bench: Vector2i = _interact_tile(workshop)
	var origins: Array = _scatter_storages(9, bench)
	_check("scan_nine_crates_placed", origins.size() == 9, "placed=%d" % origins.size())
	if origins.size() != 9:
		return
	var colony: Object = _controller.call("colony_object")
	var ids: Array = (colony.call("storage_ids") as Array).duplicate()
	ids.sort()
	_check("scan_nine_crates_registered", ids.size() == 9, "ids=%d" % ids.size())
	if ids.size() != 9:
		return
	# The ninth stable id is the candidate the old prefix cap could never offer.
	var tail: String = str(ids[8])
	var prefix: Array = []
	for index in 8:
		prefix.append(str(ids[index]))
	for storage_v in ids:
		_seed_crate(colony, str(storage_v), 2)
	var stocked: bool = true
	for storage_v in ids:
		if int(colony.call("storage_total", str(storage_v),
				ItemTypesScript.ID_WOOD_LOG)) != 2:
			stocked = false
	_check("scan_every_crate_stocked", stocked, "crates=%d" % ids.size())
	_check("scan_tail_crate_is_ninth_candidate", tail == str(ids[8]), tail)
	var tail_tile: Vector2i = _interact_tile(tail)
	_check("scan_tail_interact_tile_is_free",
		bool(_controller.call("is_tile_walkable", tail_tile)), str(tail_tile))
	# Block only each prefix crate's single standable interaction cell. That is
	# enough to make the real find_path() refuse the goal (target_blocked), and
	# it cannot merge into a wall that would also seal the tail crate.
	var blocked: Array = []
	for storage_v in prefix:
		var tile: Vector2i = _interact_tile(str(storage_v))
		blocked.append(tile)
		_controller.call("debug_block_tile", tile)
	var prefix_unreachable: bool = true
	for tile_v in blocked:
		if bool(_controller.call("is_tile_walkable", tile_v)):
			prefix_unreachable = false
	_check("scan_prefix_routes_unreachable", prefix_unreachable,
		"blocked=%d tail=%s" % [blocked.size(), str(tail_tile)])
	var logs_before: int = int((_totals())["total"])
	var planks_before: int = int(_plank_total())
	# Line the next dispatch pass up so the tail crate sits outside the
	# measurable head of the list: one starvation pass is then certain, and the
	# test proves the later pass, not luck, finds the crate.
	for guard in 18:
		if int((_controller.call("work_dispatch_stats") as Dictionary).get("passes", 0)) % 9 == 0:
			break
		_controller.call("debug_dispatch_now")
	var passes_before: int = int((_controller.call("work_dispatch_stats") as Dictionary).get("passes", 0))
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", workshop, true)
	var max_calls: int = 0
	var passes_used: int = 0
	var fetched: bool = false
	for i in 3600:
		await get_tree().process_frame
		var stats: Dictionary = _controller.call("work_dispatch_stats") as Dictionary
		passes_used = int(stats.get("passes", 0)) - passes_before
		if passes_used > 0:
			max_calls = maxi(max_calls, int(stats.get("path_calls", 0)))
		if int(_controller.call("carried_count_of", CARRIER)) == 1:
			fetched = true
			break
	_check("scan_fetched_from_reachable_tail", fetched,
		"carried=%d tail=%d prefix=%d passes=%d" % [
			int(_controller.call("carried_count_of", CARRIER)),
			int(colony.call("storage_total", tail, ItemTypesScript.ID_WOOD_LOG)),
			int(colony.call("storage_total", str(prefix[0]),
				ItemTypesScript.ID_WOOD_LOG)), passes_used])
	_check("scan_needed_more_than_one_dispatch_pass", passes_used >= 2,
		"passes=%d" % passes_used)
	# One crate per pass is offered now, so the starvation pass spends a single
	# path search on the crate it was handed. The point of this check is that the
	# refusal came from a real find_path() (the crate was offered and measured),
	# not that a whole window was probed at once.
	_check("scan_unreachable_prefix_was_really_measured", max_calls >= 1,
		"max_pass_calls=%d" % max_calls)
	var stats_now: Dictionary = _controller.call("work_dispatch_stats") as Dictionary
	_check("scan_starvation_passes_respected_path_budget",
		max_calls <= int(stats_now.get("path_budget", 0)),
		"max_pass_calls=%d budget=%d" % [max_calls, int(stats_now.get("path_budget", 0))])
	_check("scan_path_budget_limits_unchanged",
		int(stats_now.get("max_path_attempts", 0)) == 6 \
			and int(stats_now.get("path_budget", 0)) == 12,
		"attempts=%d budget=%d" % [int(stats_now.get("max_path_attempts", 0)),
			int(stats_now.get("path_budget", 0))])
	# The fix must not "solve" starvation by offering every crate: the scan
	# stays capped, the rotation is what makes the cap fair.
	_check("scan_candidate_cap_unchanged",
		int(stats_now.get("production_candidate_cap", 0)) == 8,
		"cap=%d" % int(stats_now.get("production_candidate_cap", 0)))
	_check("scan_tail_crate_paid_exactly_one",
		int(colony.call("storage_total", tail, ItemTypesScript.ID_WOOD_LOG)) == 1,
		"tail=%d" % int(colony.call("storage_total", tail, ItemTypesScript.ID_WOOD_LOG)))
	_check("scan_carrier_holds_one_log",
		int(_controller.call("carried_count_of", CARRIER)) == 1)
	var prefix_untouched: bool = true
	for storage_v in prefix:
		if int(colony.call("storage_total", str(storage_v),
				ItemTypesScript.ID_WOOD_LOG)) != 2:
			prefix_untouched = false
	_check("scan_unreachable_crates_untouched", prefix_untouched,
		"prefix=%d" % prefix.size())
	var totals: Dictionary = _totals()
	_check("scan_no_item_loss_after_fetch", int(totals["total"]) == logs_before,
		"%s before=%d" % [JSON.stringify(totals), logs_before])
	var key: String = "produce:%s" % workshop
	_check("scan_failed_target_not_charged_for_unreachable_crates",
		int(_controller.call("debug_failures_for", key)) == 0,
		str(_controller.call("debug_failures_for", key)))
	var produced: bool = await _wait_until(func() -> bool:
		return int(_plank_total()) == planks_before + 1, 3600)
	_check("scan_produced_one_plank", produced,
		"planks=%d before=%d" % [int(_plank_total()), planks_before])
	var after: Dictionary = _totals()
	_check("scan_conserved_after_production",
		int(after["total"]) + int(_plank_total()) == logs_before + planks_before,
		"%s planks=%d before=%d+%d" % [JSON.stringify(after), int(_plank_total()),
			logs_before, planks_before])
	_check("scan_single_conversion",
		int(after["total"]) == logs_before - 1 \
			and int(_plank_total()) == planks_before + 1,
		"logs=%d planks=%d before=%d+%d" % [int(after["total"]), int(_plank_total()),
			logs_before, planks_before])
	var tail_after: int = int(colony.call("storage_total", tail, ItemTypesScript.ID_WOOD_LOG))
	_check("scan_tail_crate_debited_once", tail_after <= 1,
		"tail=%d" % tail_after)
	_controller.call("command_set_production", workshop, false)
	var released: bool = await _wait_work_released(workshop, 900)
	_check("scan_claim_released_after_production", released,
		"owner=%s" % str(_controller.call("debug_claim_owner", key)))
	_unblock_site(blocked)


# --------------------------- fair production candidates across workshops

## Two workshops, both with the order on. The first owns eight loaded crates
## whose single interaction cell is walled off; the second owns one reachable
## crate. While candidates were emitted workshop by workshop under one global
## cap, the first workshop filled every slot, the second never entered the list,
## and the colony could not produce at all. This drives real dispatch and
## walking: the second bench must fetch the log and produce exactly one plank.
func _run_workshop_fair() -> void:
	_check("fair_world_started", await _prepare_world(FAIR_SLOT), "fresh world")
	var blocked_shop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP,
		WORKSHOP_ORIGINS)
	_check("fair_first_workshop_placed", blocked_shop != "", blocked_shop)
	if blocked_shop == "":
		return
	var blocked_bench: Vector2i = _interact_tile(blocked_shop)
	var crate_origins: Array = _scatter_storages(8, blocked_bench)
	_check("fair_eight_crates_placed", crate_origins.size() == 8,
		"placed=%d" % crate_origins.size())
	if crate_origins.size() != 8:
		return
	var colony: Object = _controller.call("colony_object")
	var blocked_crates: Array = (colony.call("storage_ids") as Array).duplicate()
	blocked_crates.sort()
	_check("fair_eight_crates_registered", blocked_crates.size() == 8,
		"ids=%d" % blocked_crates.size())
	if blocked_crates.size() != 8:
		return
	for storage_v in blocked_crates:
		_seed_crate(colony, str(storage_v), 2)
	# Every blocked crate loses its only standable interaction cell, so the real
	# find_path() refuses that goal (target_blocked): the routes are unreachable,
	# not merely expensive. One cell each cannot merge into a wall that would
	# also seal the second workshop's crate far away.
	var blocked: Array = []
	for storage_v in blocked_crates:
		var tile: Vector2i = _interact_tile(str(storage_v))
		blocked.append(tile)
		_controller.call("debug_block_tile", tile)
	var blocked_unreachable: bool = true
	for tile_v in blocked:
		if bool(_controller.call("is_tile_walkable", tile_v)):
			blocked_unreachable = false
	_check("fair_blocked_crate_routes_unreachable", blocked_unreachable,
		"blocked=%d" % blocked.size())
	# The second workshop and its crate stay clear of that corner, so the blocked
	# cells cannot take part in cutting this route.
	var second: String = ""
	for origin in _far_workshop_origins(crate_origins, blocked_bench):
		var placed: Dictionary = _controller.call("place_building",
			BuildingTypesScript.TYPE_WOOD_WORKSHOP, origin)
		if bool(placed.get("ok", false)):
			second = str(placed.get("id", ""))
			break
	_check("fair_second_workshop_placed", second != "", second)
	if second == "":
		_unblock_site(blocked)
		return
	var reachable: String = ""
	var reachable_tile: Vector2i = Vector2i(-1, -1)
	var second_origin: Vector2i = _origin_tile(second)
	for offset in [Vector2i(2, 0), Vector2i(3, 0), Vector2i(-3, 0), Vector2i(-2, 0),
			Vector2i(2, 1), Vector2i(-3, 1), Vector2i(2, -1), Vector2i(3, 1)]:
		var origin: Vector2i = second_origin + offset
		var tile: Vector2i = origin + Vector2i(0, 1)
		if not bool(_controller.call("is_tile_walkable", tile)):
			continue
		var placed: Dictionary = _controller.call("place_building",
			BuildingTypesScript.TYPE_WOOD_STORAGE, origin)
		if bool(placed.get("ok", false)):
			reachable = str(placed.get("id", ""))
			reachable_tile = tile
			break
	_check("fair_second_crate_placed", reachable != "" and reachable != blocked_shop,
		"%s at %s" % [reachable, str(reachable_tile)])
	if reachable == "":
		_unblock_site(blocked)
		return
	# Exactly one log: the crate empties on the only fetch, so "one plank" is a
	# property of the world rather than of when the test stopped watching.
	_seed_crate(colony, reachable, 1)
	var logs_before: int = int((_totals())["total"])
	var planks_before: int = int(_plank_total())
	_check("fair_reachable_crate_loaded",
		int(colony.call("storage_total", reachable, ItemTypesScript.ID_WOOD_LOG)) == 1,
		"crate=%d" % int(colony.call("storage_total", reachable,
			ItemTypesScript.ID_WOOD_LOG)))
	_check("fair_both_crates_distinct",
		reachable != str(blocked_crates[0]) and not blocked_crates.has(reachable))
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", blocked_shop, true)
	_controller.call("command_set_production", second, true)
	_check("fair_both_orders_enabled",
		bool(colony.call("production_enabled", blocked_shop))
			and bool(colony.call("production_enabled", second)))
	var blocked_key: String = "produce:%s" % blocked_shop
	var second_key: String = "produce:%s" % second
	var max_calls: int = 0
	var blocked_claimed: bool = false
	var fetched: bool = false
	for i in 5400:
		await get_tree().process_frame
		var stats: Dictionary = _controller.call("work_dispatch_stats") as Dictionary
		max_calls = maxi(max_calls, int(stats.get("path_calls", 0)))
		if str(_controller.call("debug_claim_owner", blocked_key)) != "":
			blocked_claimed = true
		if int(_controller.call("carried_count_of", CARRIER)) == 1:
			fetched = true
			break
	_check("fair_second_workshop_fetched_from_its_crate", fetched,
		"carried=%d blocked=%d reachable=%d max_calls=%d" % [
			int(_controller.call("carried_count_of", CARRIER)),
			int(colony.call("storage_total", str(blocked_crates[0]),
				ItemTypesScript.ID_WOOD_LOG)),
			int(colony.call("storage_total", reachable, ItemTypesScript.ID_WOOD_LOG)),
			max_calls])
	_check("fair_reachable_crate_paid_exactly_one",
		int(colony.call("storage_total", reachable, ItemTypesScript.ID_WOOD_LOG)) == 0,
		"crate=%d" % int(colony.call("storage_total", reachable,
			ItemTypesScript.ID_WOOD_LOG)))
	var blocked_untouched: bool = true
	for storage_v in blocked_crates:
		if int(colony.call("storage_total", str(storage_v),
				ItemTypesScript.ID_WOOD_LOG)) != 2:
			blocked_untouched = false
	_check("fair_blocked_crates_untouched", blocked_untouched,
		"crates=%d" % blocked_crates.size())
	_check("fair_fetch_kept_item_count", int((_totals())["total"]) == logs_before,
		"%s before=%d" % [JSON.stringify(_totals()), logs_before])
	var produced: bool = await _wait_until(func() -> bool:
		return int(_plank_total()) == planks_before + 1, 5400)
	_check("fair_second_workshop_produced_one_plank", produced,
		"planks=%d before=%d" % [int(_plank_total()), planks_before])
	_check("fair_first_workshop_never_worked", not blocked_claimed
			and float(colony.call("production_progress", blocked_shop)) == 0.0,
		"claimed=%s progress=%.3f" % [str(blocked_claimed),
			float(colony.call("production_progress", blocked_shop))])
	_check("fair_first_workshop_still_enabled",
		bool(colony.call("production_enabled", blocked_shop)))
	var after: Dictionary = _totals()
	_check("fair_single_conversion",
		int(after["total"]) == logs_before - 1
			and int(_plank_total()) == planks_before + 1,
		"logs=%d planks=%d before=%d+%d" % [int(after["total"]), int(_plank_total()),
			logs_before, planks_before])
	_check("fair_no_duplicate_output",
		int(colony.call("storage_total_all", ItemTypesScript.ID_WOOD_PLANK)) == 0
			and int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_PLANK)) == 0,
		"stored=%d cargo=%d" % [
			int(colony.call("storage_total_all", ItemTypesScript.ID_WOOD_PLANK)),
			int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_PLANK))])
	_check("fair_claims_released_independently",
		str(_controller.call("debug_claim_owner", blocked_key)) == ""
			and str(_controller.call("debug_claim_owner", second_key)) == "",
		"blocked=%s second=%s" % [
			str(_controller.call("debug_claim_owner", blocked_key)),
			str(_controller.call("debug_claim_owner", second_key))])
	_check("fair_failures_not_charged_for_unreachable_crates",
		int(_controller.call("debug_failures_for", blocked_key)) == 0
			and int(_controller.call("debug_failures_for", second_key)) == 0,
		"blocked=%d second=%d" % [
			int(_controller.call("debug_failures_for", blocked_key)),
			int(_controller.call("debug_failures_for", second_key))])
	var stats_now: Dictionary = _controller.call("work_dispatch_stats") as Dictionary
	_check("fair_path_budget_limits_unchanged",
		int(stats_now.get("max_path_attempts", 0)) == 6
			and int(stats_now.get("path_budget", 0)) == 12,
		"attempts=%d budget=%d" % [int(stats_now.get("max_path_attempts", 0)),
			int(stats_now.get("path_budget", 0))])
	_check("fair_candidate_cap_unchanged",
		int(stats_now.get("production_candidate_cap", 0)) == 8,
		"cap=%d" % int(stats_now.get("production_candidate_cap", 0)))
	_check("fair_scan_respected_path_budget",
		max_calls <= int(stats_now.get("path_budget", 0)),
		"max_pass_calls=%d budget=%d" % [max_calls,
			int(stats_now.get("path_budget", 0))])
	_controller.call("command_set_production", blocked_shop, false)
	_controller.call("command_set_production", second, false)
	_unblock_site(blocked)


## Two workshops, both with the order on, one loaded crate and two colonists with
## production switched on. A single crate has to be offered to exactly one bench:
## while the ownership split was skipped for `storages.size() == 1`, both benches
## published the same box under two different `produce:<workshop>` claims, so
## both workers walked to it -- one took the log, the other failed for nothing.
## Real dispatch and walking drive every check.
func _run_workshop_single_crate() -> void:
	_check("single_world_started", await _prepare_world(SINGLE_SLOT), "fresh world")
	var first_shop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP,
		WORKSHOP_ORIGINS)
	_check("single_first_workshop_placed", first_shop != "", first_shop)
	if first_shop == "":
		return
	var first_bench: Vector2i = _interact_tile(first_shop)
	var crate_origins: Array = _scatter_storages(1, first_bench)
	_check("single_one_crate_placed", crate_origins.size() == 1,
		"placed=%d" % crate_origins.size())
	if crate_origins.size() != 1:
		return
	var colony: Object = _controller.call("colony_object")
	var crates: Array = (colony.call("storage_ids") as Array).duplicate()
	crates.sort()
	_check("single_one_loaded_crate", crates.size() == 1, "ids=%d" % crates.size())
	if crates.size() != 1:
		return
	var crate: String = str(crates[0])
	# Exactly one log: the crate empties on the only fetch, so "exactly one
	# plank" is a property of the world rather than of when the test stopped
	# watching -- and a second worker racing for the same box finds nothing.
	_seed_crate(colony, crate, 1)
	# The second bench stays far from the crate and from the first bench, so the
	# nearest-bench rule cannot tie.
	var second_shop: String = ""
	for origin in _far_workshop_origins(crate_origins, first_bench):
		var placed: Dictionary = _controller.call("place_building",
			BuildingTypesScript.TYPE_WOOD_WORKSHOP, origin)
		if bool(placed.get("ok", false)):
			second_shop = str(placed.get("id", ""))
			break
	_check("single_second_workshop_placed", second_shop != "", second_shop)
	if second_shop == "":
		return
	var crate_tile: Vector2i = _interact_tile(crate)
	var first_distance: int = _manhattan(_interact_tile(first_shop), crate_tile)
	var second_distance: int = _manhattan(_interact_tile(second_shop), crate_tile)
	_check("single_ownership_is_unambiguous", first_distance != second_distance,
		"first=%d second=%d" % [first_distance, second_distance])
	# Which bench owns the crate follows the same nearest-bench rule the
	# controller uses; the test does not assume it is the bench placed first.
	# The point is that exactly one bench may offer the box.
	var owner_shop: String = _nearest_bench(crate, [first_shop, second_shop])
	var non_owner_shop: String = second_shop
	if owner_shop == second_shop:
		non_owner_shop = first_shop
	_check("single_crate_has_one_owner",
		owner_shop != "" and owner_shop != non_owner_shop,
		"owner=%s other=%s" % [owner_shop, non_owner_shop])
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_set_priority(SECOND, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("command_set_production", first_shop, true)
	_controller.call("command_set_production", second_shop, true)
	_check("single_both_orders_enabled",
		bool(colony.call("production_enabled", first_shop))
			and bool(colony.call("production_enabled", second_shop)))
	var owner_key: String = "produce:%s" % owner_shop
	var other_key: String = "produce:%s" % non_owner_shop
	var planks_before: int = int(_plank_total())
	var logs_before: int = int((_totals())["total"])
	var owner_claimed: bool = false
	var other_claimed: bool = false
	var max_carried: int = 0
	var max_calls: int = 0
	var fetched: bool = false
	var settled: bool = false
	for i in 7200:
		await get_tree().process_frame
		var carried: int = int(_controller.call("carried_count_of", CARRIER)) \
			+ int(_controller.call("carried_count_of", SECOND))
		max_carried = maxi(max_carried, carried)
		max_calls = maxi(max_calls,
			int((_controller.call("work_dispatch_stats") as Dictionary).get("path_calls", 0)))
		if str(_controller.call("debug_claim_owner", owner_key)) != "":
			owner_claimed = true
		if str(_controller.call("debug_claim_owner", other_key)) != "":
			other_claimed = true
		if carried == 1:
			fetched = true
		if int(_plank_total()) == planks_before + 1 and carried == 0:
			settled = true
			break
	_check("single_owner_bench_fetched_the_log", fetched and owner_claimed,
		"fetched=%s owner_claimed=%s" % [str(fetched), str(owner_claimed)])
	_check("single_non_owner_bench_never_offered_the_crate", not other_claimed,
		"other_claimed=%s" % str(other_claimed))
	_check("single_two_workers_never_raced", max_carried <= 1,
		"max_carried=%d" % max_carried)
	_check("single_crate_paid_exactly_once",
		int(colony.call("storage_total", crate, ItemTypesScript.ID_WOOD_LOG)) == 0,
		"crate=%d" % int(colony.call("storage_total", crate,
			ItemTypesScript.ID_WOOD_LOG)))
	_check("single_produced_one_plank", settled,
		"planks=%d carried=%d" % [int(_plank_total()),
			int(_controller.call("carried_count_of", CARRIER))
				+ int(_controller.call("carried_count_of", SECOND))])
	var after: Dictionary = _totals()
	_check("single_single_conversion",
		int(after["total"]) == logs_before - 1 and int(_plank_total()) == planks_before + 1,
		"logs=%d planks=%d before=%d+%d" % [int(after["total"]), int(_plank_total()),
			logs_before, planks_before])
	_check("single_claims_released",
		str(_controller.call("debug_claim_owner", owner_key)) == ""
			and str(_controller.call("debug_claim_owner", other_key)) == "",
		"owner=%s other=%s" % [str(_controller.call("debug_claim_owner", owner_key)),
			str(_controller.call("debug_claim_owner", other_key))])
	_check("single_no_order_charged_a_failure",
		int(_controller.call("debug_failures_for", owner_key)) == 0
			and int(_controller.call("debug_failures_for", other_key)) == 0,
		"owner=%d other=%d" % [
			int(_controller.call("debug_failures_for", owner_key)),
			int(_controller.call("debug_failures_for", other_key))])
	var stats_now: Dictionary = _controller.call("work_dispatch_stats") as Dictionary
	_check("single_cap_and_budget_unchanged",
		int(stats_now.get("production_candidate_cap", 0)) == 8
			and int(stats_now.get("max_path_attempts", 0)) == 6
			and int(stats_now.get("path_budget", 0)) == 12,
		"cap=%d attempts=%d budget=%d" % [
			int(stats_now.get("production_candidate_cap", 0)),
			int(stats_now.get("max_path_attempts", 0)),
			int(stats_now.get("path_budget", 0))])
	_check("single_pass_respected_path_budget",
		max_calls <= int(stats_now.get("path_budget", 0)),
		"max_pass_calls=%d budget=%d" % [max_calls,
			int(stats_now.get("path_budget", 0))])
	_controller.call("command_set_production", first_shop, false)
	_controller.call("command_set_production", second_shop, false)


## Two runnable benches, and the first one owns six blocked crates. Every crate
## of a bench shares the `produce:<bench>` key, so emitting them all in one pass
## packs the (priority, key) ordered candidate list with six identical keys --
## and a colonist only measures WORK_MAX_PATH_ATTEMPTS of them. The second
## bench's single reachable crate was pushed past that budget and never got a
## path search at all, even though the global cap of eight was never reached.
## One crate per bench per pass, rotated by _storages_in_pass_order, is what
## keeps the second bench measurable.
func _run_workshop_tail_window() -> void:
	_check("tail_world_started", await _prepare_world(TAIL_SLOT), "fresh world")
	var used: Array = []
	var first_bench: Dictionary = _place_bench(Rect2i(2, 4, 20, 10), used)
	_check("tail_first_workshop_placed", not first_bench.is_empty(),
		str(first_bench.get("id", "")))
	if first_bench.is_empty():
		return
	used.append(first_bench["origin"])
	var first_id: String = str(first_bench["id"])
	var blocked: Array = _place_crates_around(first_bench["origin"], 6, used)
	_check("tail_six_crates_placed", blocked.size() == 6,
		"placed=%d" % blocked.size())
	if blocked.size() != 6:
		return
	# The second bench lives in its own band, so walling off the first bench's
	# crate cells cannot take part in cutting its route.
	var second_bench: Dictionary = _place_bench(Rect2i(2, 28, 34, 8), used)
	_check("tail_second_workshop_placed", not second_bench.is_empty(),
		str(second_bench.get("id", "")))
	if second_bench.is_empty():
		return
	used.append(second_bench["origin"])
	var second_id: String = str(second_bench["id"])
	var second_crate: Dictionary = _place_crate_near(second_bench["origin"], used)
	_check("tail_second_crate_placed", not second_crate.is_empty(),
		str(second_crate.get("id", "")))
	if second_crate.is_empty():
		return
	var second_crate_id: String = str(second_crate["id"])
	var colony: Object = _controller.call("colony_object")
	_seed_crate(colony, second_crate_id, 1)
	var blocked_ids: Array = []
	for crate_v in blocked:
		var crate_id: String = str((crate_v as Dictionary)["id"])
		blocked_ids.append(crate_id)
		_seed_crate(colony, crate_id, 1)
		_controller.call("debug_block_tile", _interact_tile(crate_id))
	# Every crate must belong to exactly one bench, and the six blocked ones must
	# belong to the first one -- otherwise this test would be measuring "somebody
	# else's crate is blocked" instead of "this bench has a reachable crate".
	var benches: Array = [first_id, second_id]
	var first_owns_all: bool = true
	for crate_v in blocked_ids:
		if _nearest_bench(str(crate_v), benches) != first_id:
			first_owns_all = false
	_check("tail_blocked_crates_belong_to_the_first_bench", first_owns_all,
		"crates=%d" % blocked_ids.size())
	_check("tail_crate_ownership_is_unambiguous",
		_nearest_bench(second_crate_id, benches) == second_id,
		"%s vs %s" % [_nearest_bench(second_crate_id, benches), second_id])
	var unreachable: bool = true
	for crate_v in blocked_ids:
		if bool(_controller.call("is_tile_walkable", _interact_tile(str(crate_v)))):
			unreachable = false
	_check("tail_blocked_crate_routes_unreachable", unreachable,
		"blocked=%d" % blocked_ids.size())
	_check("tail_reachable_crate_route_open",
		bool(_controller.call("is_tile_walkable", _interact_tile(second_crate_id))),
		str(_interact_tile(second_crate_id)))
	# Both benches run, both colonists work: two runnable benches are well below
	# the measurement budget, so nothing here depends on the bench window.
	var order_on: bool = true
	for bench_v in benches:
		_controller.call("command_set_production", str(bench_v), true)
		if not bool(colony.call("production_enabled", str(bench_v))):
			order_on = false
	_check("tail_both_orders_enabled", order_on, "benches=%d" % benches.size())
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_set_priority(SECOND, WorkSettingsScript.JOB_PRODUCTION, 1)
	var first_key: String = "produce:%s" % first_id
	var second_key: String = "produce:%s" % second_id
	var logs_before: int = int((_totals())["total"])
	var planks_before: int = int(_plank_total())
	var carried_seen: bool = false
	var second_claimed: bool = false
	var first_claimed: bool = false
	var max_carried: int = 0
	var max_calls: int = 0
	var passes_used: int = 0
	var passes_before: int = int((_controller.call("work_dispatch_stats") as Dictionary)
		.get("passes", 0))
	for i in 9000:
		await get_tree().process_frame
		var stats: Dictionary = _controller.call("work_dispatch_stats") as Dictionary
		passes_used = int(stats.get("passes", 0)) - passes_before
		if passes_used > 0:
			max_calls = maxi(max_calls, int(stats.get("path_calls", 0)))
		var carried: int = int(_controller.call("carried_count_of", CARRIER)) \
			+ int(_controller.call("carried_count_of", SECOND))
		max_carried = maxi(max_carried, carried)
		if str(_controller.call("debug_claim_owner", second_key)) != "":
			second_claimed = true
		if str(_controller.call("debug_claim_owner", first_key)) != "":
			first_claimed = true
		if carried == 1:
			carried_seen = true
		if carried_seen and carried == 0 and int(_plank_total()) == planks_before + 1:
			break
	_check("tail_second_bench_fetched_its_crate", carried_seen and second_claimed,
		"carried=%s claimed=%s passes=%d" % [str(carried_seen), str(second_claimed),
			passes_used])
	_check("tail_first_bench_never_claimed", not first_claimed,
		"first_claimed=%s" % str(first_claimed))
	_check("tail_two_workers_never_raced", max_carried <= 1,
		"max_carried=%d" % max_carried)
	_check("tail_both_candidates_were_measured", max_calls >= 2,
		"max_pass_calls=%d" % max_calls)
	_check("tail_reachable_crate_paid_exactly_once",
		int(colony.call("storage_total", second_crate_id,
			ItemTypesScript.ID_WOOD_LOG)) == 0,
		"crate=%d" % int(colony.call("storage_total", second_crate_id,
			ItemTypesScript.ID_WOOD_LOG)))
	var untouched: bool = true
	for crate_v in blocked_ids:
		if int(colony.call("storage_total", str(crate_v),
				ItemTypesScript.ID_WOOD_LOG)) != 1:
			untouched = false
	_check("tail_blocked_crates_untouched", untouched,
		"crates=%d" % blocked_ids.size())
	var produced: bool = await _wait_until(func() -> bool:
		return int(_plank_total()) == planks_before + 1, 9000)
	_check("tail_produced_one_plank", produced,
		"planks=%d before=%d" % [int(_plank_total()), planks_before])
	var after: Dictionary = _totals()
	_check("tail_single_conversion",
		int(after["total"]) == logs_before - 1
			and int(_plank_total()) == planks_before + 1,
		"logs=%d planks=%d before=%d+%d" % [int(after["total"]),
			int(_plank_total()), logs_before, planks_before])
	_check("tail_no_duplicate_output",
		int(colony.call("storage_total_all", ItemTypesScript.ID_WOOD_PLANK)) == 0
			and int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_PLANK)) == 0,
		"stored=%d cargo=%d" % [
			int(colony.call("storage_total_all", ItemTypesScript.ID_WOOD_PLANK)),
			int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_PLANK))])
	_check("tail_claims_released",
		str(_controller.call("debug_claim_owner", first_key)) == ""
			and str(_controller.call("debug_claim_owner", second_key)) == "",
		"first=%s second=%s" % [
			str(_controller.call("debug_claim_owner", first_key)),
			str(_controller.call("debug_claim_owner", second_key))])
	_check("tail_no_order_charged_a_failure",
		int(_controller.call("debug_failures_for", first_key)) == 0
			and int(_controller.call("debug_failures_for", second_key)) == 0,
		"first=%d second=%d" % [
			int(_controller.call("debug_failures_for", first_key)),
			int(_controller.call("debug_failures_for", second_key))])
	var stats_now: Dictionary = _controller.call("work_dispatch_stats") as Dictionary
	_check("tail_cap_and_budget_unchanged",
		int(stats_now.get("production_candidate_cap", 0)) == 8
			and int(stats_now.get("max_path_attempts", 0)) == 6
			and int(stats_now.get("path_budget", 0)) == 12,
		"cap=%d attempts=%d budget=%d" % [
			int(stats_now.get("production_candidate_cap", 0)),
			int(stats_now.get("max_path_attempts", 0)),
			int(stats_now.get("path_budget", 0))])
	_check("tail_pass_respected_path_budget",
		max_calls <= int(stats_now.get("path_budget", 0)),
		"max_pass_calls=%d budget=%d" % [max_calls,
			int(stats_now.get("path_budget", 0))])
	for bench_v in benches:
		_controller.call("command_set_production", str(bench_v), false)


## Nine runnable workshops against a global cap of eight. The first eight own
## loaded crates whose single interaction cell is walled off; the ninth owns a
## reachable one. Candidates used to be a fixed stable-id prefix, so the ninth
## bench never entered the list -- and rotating the emitted list alone would not
## fix it either: rank_candidates() sorts by stable key again and the controller
## only measures the first WORK_MAX_PATH_ATTEMPTS candidates of a tier, so the
## lexicographically last bench would still never get a path search.
func _run_workshop_overflow() -> void:
	_check("overflow_world_started", await _prepare_world(OVERFLOW_SLOT), "fresh world")
	# Benches first, crates afterwards: production_ids() sorts building ids as
	# strings, so with ids 1..9 the ninth bench is also the last entry of that
	# list -- exactly the "fixed stable-id prefix" position this test has to
	# starve. Placing a crate between two benches would shift the numbers.
	var blocked: Array = []
	var used: Array = []
	for i in 8:
		var bench: Dictionary = _place_bench(Rect2i(2, 4, 34, 15), used)
		if bench.is_empty():
			break
		blocked.append(bench)
		used.append(bench["origin"])
	_check("overflow_eight_workshops_placed", blocked.size() == 8,
		"placed=%d" % blocked.size())
	if blocked.size() != 8:
		return
	# The ninth bench lives in its own band, far below the blocked corner, so
	# walling off eight crate cells cannot take part in cutting its route.
	var ninth: Dictionary = _place_bench(Rect2i(2, 26, 34, 10), used)
	_check("overflow_ninth_workshop_placed", not ninth.is_empty(),
		str(ninth.get("id", "")))
	if ninth.is_empty():
		return
	used.append(ninth["origin"])
	var ninth_id: String = str(ninth["id"])
	var colony: Object = _controller.call("colony_object")
	var production_order: Array = (colony.call("production_ids") as Array).duplicate()
	production_order.sort()
	_check("overflow_ninth_bench_is_last_in_production_order",
		production_order.size() == 9 and str(production_order[-1]) == ninth_id,
		"%s last=%s" % [ninth_id, str(production_order[-1])])
	var blocked_crates: Array = []
	var blocked_tiles: Array = []
	for bench_v in blocked:
		var crate: Dictionary = _place_crate_near((bench_v as Dictionary)["origin"], used)
		if crate.is_empty():
			break
		var crate_id: String = str(crate["id"])
		(bench_v as Dictionary)["crate"] = crate_id
		blocked_crates.append(crate_id)
		used.append(crate["origin"])
	_check("overflow_eight_blocked_crates_placed", blocked_crates.size() == 8,
		"placed=%d" % blocked_crates.size())
	if blocked_crates.size() != 8:
		return
	var ninth_crate: Dictionary = _place_crate_near(ninth["origin"], used)
	_check("overflow_ninth_crate_placed", not ninth_crate.is_empty(),
		str(ninth_crate.get("id", "")))
	if ninth_crate.is_empty():
		return
	var ninth_crate_id: String = str(ninth_crate["id"])
	_seed_crate(colony, ninth_crate_id, 1)
	for crate_v in blocked_crates:
		_seed_crate(colony, str(crate_v), 2)
		var tile: Vector2i = _interact_tile(str(crate_v))
		blocked_tiles.append(tile)
		_controller.call("debug_block_tile", tile)
	var routes_unreachable: bool = true
	for tile_v in blocked_tiles:
		if bool(_controller.call("is_tile_walkable", tile_v)):
			routes_unreachable = false
	_check("overflow_blocked_crate_routes_unreachable", routes_unreachable,
		"blocked=%d" % blocked_tiles.size())
	# Every bench is its own owner, so "unreachable" really means "this bench has
	# no reachable crate" rather than "somebody else's crate is blocked".
	var ninth_owner: String = _nearest_bench(ninth_crate_id,
		_collect_bench_ids(blocked, ninth_id))
	_check("overflow_ninth_crate_belongs_to_the_ninth_bench",
		ninth_owner == ninth_id, "%s vs %s" % [ninth_owner, ninth_id])
	var all_benches: Array = _collect_bench_ids(blocked, ninth_id)
	var keys: Array = []
	for bench_v in all_benches:
		keys.append("produce:%s" % str(bench_v))
	_controller.call("command_set_production", ninth_id, true)
	for pair_v in blocked:
		_controller.call("command_set_production", str((pair_v as Dictionary)["id"]), true)
	var enabled: bool = true
	for bench_v in all_benches:
		if not bool(colony.call("production_enabled", str(bench_v))):
			enabled = false
	_check("overflow_all_orders_enabled", enabled, "benches=%d" % all_benches.size())
	var logs_before: int = int((_totals())["total"])
	var planks_before: int = int(_plank_total())
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	var max_calls: int = 0
	var passes_used: int = 0
	var ninth_claimed: bool = false
	var prefix_claimed: bool = false
	var ninth_key: String = "produce:%s" % ninth_id
	var prefix_keys: Array = []
	for pair_v in blocked:
		prefix_keys.append("produce:%s" % str((pair_v as Dictionary)["id"]))
	var passes_before: int = int((_controller.call("work_dispatch_stats") as Dictionary).get("passes", 0))
	var fetched: bool = false
	for i in 9000:
		await get_tree().process_frame
		var stats: Dictionary = _controller.call("work_dispatch_stats") as Dictionary
		passes_used = int(stats.get("passes", 0)) - passes_before
		if passes_used > 0:
			max_calls = maxi(max_calls, int(stats.get("path_calls", 0)))
		if str(_controller.call("debug_claim_owner", ninth_key)) != "":
			ninth_claimed = true
		for key_v in prefix_keys:
			if str(_controller.call("debug_claim_owner", str(key_v))) != "":
				prefix_claimed = true
		if int(_controller.call("carried_count_of", CARRIER)) == 1:
			fetched = true
			break
	_check("overflow_ninth_bench_fetched_its_crate", fetched and ninth_claimed,
		"carried=%d claimed=%s passes=%d" % [
			int(_controller.call("carried_count_of", CARRIER)), str(ninth_claimed),
			passes_used])
	_check("overflow_needed_more_than_one_dispatch_pass", passes_used >= 2,
		"passes=%d" % passes_used)
	_check("overflow_unreachable_prefix_was_really_measured", max_calls >= 4,
		"max_pass_calls=%d" % max_calls)
	_check("overflow_ninth_crate_paid_exactly_one",
		int(colony.call("storage_total", ninth_crate_id,
			ItemTypesScript.ID_WOOD_LOG)) == 0,
		"crate=%d" % int(colony.call("storage_total", ninth_crate_id,
			ItemTypesScript.ID_WOOD_LOG)))
	var prefix_untouched: bool = true
	for crate_v in blocked_crates:
		if int(colony.call("storage_total", str(crate_v),
				ItemTypesScript.ID_WOOD_LOG)) != 2:
			prefix_untouched = false
	_check("overflow_blocked_crates_untouched", prefix_untouched,
		"crates=%d" % blocked_crates.size())
	_check("overflow_no_prefix_bench_ever_worked", not prefix_claimed,
		"prefix_claimed=%s" % str(prefix_claimed))
	_check("overflow_fetch_kept_item_count", int((_totals())["total"]) == logs_before,
		"%s before=%d" % [JSON.stringify(_totals()), logs_before])
	var produced: bool = await _wait_until(func() -> bool:
		return int(_plank_total()) == planks_before + 1, 9000)
	_check("overflow_produced_one_plank", produced,
		"planks=%d before=%d" % [int(_plank_total()), planks_before])
	var after: Dictionary = _totals()
	_check("overflow_single_conversion",
		int(after["total"]) == logs_before - 1
			and int(_plank_total()) == planks_before + 1,
		"logs=%d planks=%d before=%d+%d" % [int(after["total"]), int(_plank_total()),
			logs_before, planks_before])
	_check("overflow_no_duplicate_output",
		int(colony.call("storage_total_all", ItemTypesScript.ID_WOOD_PLANK)) == 0
			and int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_PLANK)) == 0,
		"stored=%d cargo=%d" % [
			int(colony.call("storage_total_all", ItemTypesScript.ID_WOOD_PLANK)),
			int(colony.call("cargo_total", ItemTypesScript.ID_WOOD_PLANK))])
	var claims_released: bool = true
	var failures_zero: bool = true
	for key_v in keys:
		if str(_controller.call("debug_claim_owner", str(key_v))) != "":
			claims_released = false
		if int(_controller.call("debug_failures_for", str(key_v))) != 0:
			failures_zero = false
	_check("overflow_claims_released", claims_released, "keys=%d" % keys.size())
	_check("overflow_failures_not_charged_for_unreachable_crates", failures_zero,
		"keys=%d" % keys.size())
	var stats_now: Dictionary = _controller.call("work_dispatch_stats") as Dictionary
	_check("overflow_candidate_cap_unchanged",
		int(stats_now.get("production_candidate_cap", 0)) == 8,
		"cap=%d" % int(stats_now.get("production_candidate_cap", 0)))
	_check("overflow_path_budget_limits_unchanged",
		int(stats_now.get("max_path_attempts", 0)) == 6
			and int(stats_now.get("path_budget", 0)) == 12,
		"attempts=%d budget=%d" % [int(stats_now.get("max_path_attempts", 0)),
			int(stats_now.get("path_budget", 0))])
	_check("overflow_pass_respected_path_budget",
		max_calls <= int(stats_now.get("path_budget", 0)),
		"max_pass_calls=%d budget=%d" % [max_calls,
			int(stats_now.get("path_budget", 0))])
	for bench_v in all_benches:
		_controller.call("command_set_production", str(bench_v), false)
	_unblock_site(blocked_tiles)


## Places one finished workshop on a legal site clear of everything already in
## `used`. Returns {"id", "origin"}, or an empty dictionary when the region has no
## room left. Scanning instead of a fixed table keeps the suite independent of
## how this seed generated its terrain.
func _place_bench(region: Rect2i, used: Array) -> Dictionary:
	for y in range(region.position.y, region.end.y):
		for x in range(region.position.x, region.end.x):
			var origin: Vector2i = Vector2i(x, y)
			if not _clear_of(origin, used, 5):
				continue
			var placed: Dictionary = _controller.call("place_building",
				BuildingTypesScript.TYPE_WOOD_WORKSHOP, origin)
			if bool(placed.get("ok", false)):
				return {"id": str(placed.get("id", "")), "origin": origin}
	return {}


## Places one finished crate a few cells from `bench_origin`, clear of `used`.
## The offsets stay small so the crate is unambiguously nearest to that bench.
func _place_crate_near(bench_origin: Vector2i, used: Array) -> Dictionary:
	for offset in [Vector2i(3, 0), Vector2i(-3, 0), Vector2i(3, 1),
			Vector2i(-3, 1), Vector2i(3, -1), Vector2i(-3, -1), Vector2i(0, 3)]:
		var origin: Vector2i = bench_origin + offset
		if not _clear_of(origin, used, 3):
			continue
		var placed: Dictionary = _controller.call("place_building",
			BuildingTypesScript.TYPE_WOOD_STORAGE, origin)
		if bool(placed.get("ok", false)):
			return {"id": str(placed.get("id", "")), "origin": origin}
	return {}


## Places up to `count` finished crates in rings around one bench. The rings keep
## every crate within a few cells of that bench, so the nearest-bench rule cannot
## hand one of them to a bench placed further away, and the three-cell spacing
## keeps each crate clear of the others' interaction cells.
func _place_crates_around(bench_origin: Vector2i, count: int, used: Array) -> Array:
	var out: Array = []
	for radius in range(3, 9):
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if out.size() >= count:
					return out
				if maxi(absi(dx), absi(dy)) != radius:
					continue
				var origin: Vector2i = bench_origin + Vector2i(dx, dy)
				if not _clear_of(origin, used, 3):
					continue
				var placed: Dictionary = _controller.call("place_building",
					BuildingTypesScript.TYPE_WOOD_STORAGE, origin)
				if not bool(placed.get("ok", false)):
					continue
				out.append({"id": str(placed.get("id", "")), "origin": origin})
				used.append(origin)
	return out


func _clear_of(origin: Vector2i, used: Array, spacing: int) -> bool:
	for used_v in used:
		var other: Vector2i = used_v
		if maxi(absi(origin.x - other.x), absi(origin.y - other.y)) < spacing:
			return false
	return true


func _manhattan(a: Vector2i, b: Vector2i) -> int:
	return absi(a.x - b.x) + absi(a.y - b.y)


## The bench the production code would pick for `crate`: nearest interaction
## cell, ties to the lower stable id. Mirrored here so a test can state "this
## crate belongs to that bench" without reading private state.
func _nearest_bench(crate: String, benches: Array) -> String:
	var crate_tile: Vector2i = _interact_tile(crate)
	var best: String = ""
	var best_distance: int = -1
	for bench_v in benches:
		var bench: String = str(bench_v)
		var distance: int = _manhattan(_interact_tile(bench), crate_tile)
		if best_distance < 0 or distance < best_distance \
				or (distance == best_distance and bench < best):
			best_distance = distance
			best = bench
	return best


func _collect_bench_ids(blocked: Array, ninth_id: String) -> Array:
	var out: Array = []
	for pair_v in blocked:
		out.append(str((pair_v as Dictionary)["id"]))
	out.append(ninth_id)
	out.sort()
	return out



## Workshop origin candidates for the second bench: far from the first bench and
## from every scattered crate, so blocking the first workshop's crate cells can
## never take part in cutting the second route.
func _far_workshop_origins(crate_origins: Array, away_from: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for y in range(18, 36):
		for x in range(2, 40):
			var origin: Vector2i = Vector2i(x, y)
			if maxi(absi(origin.x - away_from.x), absi(origin.y - away_from.y)) < 6:
				continue
			var clear: bool = true
			for origin_v in crate_origins:
				var crate: Vector2i = origin_v
				if maxi(absi(crate.x - origin.x), absi(crate.y - origin.y)) < 4:
					clear = false
					break
			if clear:
				out.append(origin)
	return out


## Places `count` finished crates on legal, well-spread tiles. A crate's
## interaction cell is the tile below it, so origins stay four cells apart: no
## crate stands in another's way and the blocked interaction cells cannot seal
## the tail crate. Scanning instead of a fixed table keeps the suite independent
## of how this seed generated its terrain.
func _scatter_storages(count: int, bench: Vector2i) -> Array:
	var out: Array = []
	for y in range(10, 30):
		for x in range(2, 30):
			if out.size() >= count:
				return out
			var origin: Vector2i = Vector2i(x, y)
			if maxi(absi(origin.x - bench.x), absi(origin.y - bench.y)) < 3:
				continue
			var crowded: bool = false
			for placed_v in out:
				var placed: Vector2i = placed_v
				if maxi(absi(placed.x - origin.x), absi(placed.y - origin.y)) < 4:
					crowded = true
					break
			if crowded:
				continue
			var placed_result: Dictionary = _controller.call("place_building",
				BuildingTypesScript.TYPE_WOOD_STORAGE, origin)
			if bool(placed_result.get("ok", false)):
				out.append(origin)
	return out


func _seed_crate(colony: Object, storage: String, count: int) -> void:
	colony.call("add_storage", storage, ItemTypesScript.ID_WOOD_LOG, count)


## The selected colonist card must say which production leg is running. Both
## legs share the "production" job id (HUD's Jobs line shows "crafting"), so a
## bare work_kind fallthrough would print only "Walking"/"Working".
func _run_colonist_label() -> void:
	_check("label_world_started", await _prepare_world(LABEL_SLOT), "fresh world")
	var workshop: String = _place_finished(BuildingTypesScript.TYPE_WOOD_WORKSHOP, WORKSHOP_ORIGINS)
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("label_buildings_placed", workshop != "" and storage != "",
		"%s / %s" % [workshop, storage])
	if workshop == "" or storage == "":
		return
	var colony: Object = _controller.call("colony_object")
	_seed_crate(colony, storage, 1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("select_colonist", 0)
	_controller.call("command_set_production", workshop, true)
	var saw_fetch: bool = false
	var saw_work: bool = false
	var fetch_text: String = ""
	var work_text: String = ""
	var generic_only: bool = false
	var fetch_word: String = tr("Fetching input for %s") % Text.building_name(
		BuildingTypesScript.TYPE_WOOD_WORKSHOP)
	var craft_word: String = tr("Crafting at %s") % Text.building_name(
		BuildingTypesScript.TYPE_WOOD_WORKSHOP)
	for i in 3600:
		await get_tree().process_frame
		var kind: String = str(_controller.call("colonist_work_kind", 0))
		if kind == "produce_fetch":
			saw_fetch = true
			fetch_text = _hud_colonist_text()
		elif kind == "produce":
			saw_work = true
			work_text = _hud_colonist_text()
		if fetch_text != "" and work_text != "":
			break
	_check("label_saw_both_production_legs", saw_fetch and saw_work,
		"fetch=%s work=%s" % [str(saw_fetch), str(saw_work)])
	_check("label_fetch_names_its_leg", fetch_text.contains(fetch_word),
		"%s | want=%s" % [fetch_text.replace("\n", " | "), fetch_word])
	_check("label_work_names_its_leg", work_text.contains(craft_word),
		"%s | want=%s" % [work_text.replace("\n", " | "), craft_word])
	generic_only = (fetch_text.contains(" - " + tr("Walking") + "\n")
		or fetch_text.contains(" - " + tr("Walking"))
		or work_text.contains(" - " + tr("Working")))
	_check("label_not_only_generic_walking_or_working", not generic_only,
		"fetch=%s work=%s" % [fetch_text.replace("\n", " | "),
			work_text.replace("\n", " | ")])
	var produced: bool = await _wait_until(func() -> bool:
		return int(_plank_total()) == 1, 3600)
	_check("label_production_still_finished", produced,
		"planks=%d" % int(_plank_total()))


func _hud_colonist_text() -> String:
	var hud: Object = _controller.get_node_or_null("HUD") as Object
	if hud == null:
		return ""
	if hud.has_method("refresh_now"):
		hud.call("refresh_now")
	return str(hud.call("_colonist_text"))


## A saved cargo owner is not part of the snapshot, so the only legal claim
## after autoload is one rebuilt by the live carrier.
func _carrier_snapshot(workshop: String, storage: String) -> Dictionary:
	var colony: Object = _controller.call("colony_object")
	var logs: Dictionary = _totals(ItemTypesScript.ID_WOOD_LOG)
	var planks: Dictionary = _totals(ItemTypesScript.ID_WOOD_PLANK)
	return {
		"slot": CARRIER_SLOT, "workshop": workshop, "storage": storage,
		"enabled": bool(colony.call("production_enabled", workshop)),
		"progress": float(colony.call("production_progress", workshop)),
		"stored_logs": int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_LOG)),
		"carried_first": int(_controller.call("carried_count_of", CARRIER)),
		"carried_second": int(_controller.call("carried_count_of", SECOND)),
		"logs_total": int(logs["total"]), "planks_total": int(planks["total"]),
		"claim_owner": str(_controller.call("debug_claim_owner", "produce:%s" % workshop)),
		"failed": int(_controller.call("debug_failures_for", "produce:%s" % workshop)),
	}


func _detour_tiles(away_from: Vector2i) -> Array:
	var candidates: Array[Vector2i] = [
		Vector2i(2, 2), Vector2i(30, 30), Vector2i(2, 30), Vector2i(30, 2),
		Vector2i(4, 24), Vector2i(24, 4),
	]
	var out: Array = []
	for tile in candidates:
		if not bool(_controller.call("is_tile_walkable", tile)):
			continue
		if absi(tile.x - away_from.x) + absi(tile.y - away_from.y) < 8:
			continue
		out.append(tile)
	if out.is_empty():
		out.append(_seed_tile_near(away_from))
	return out


func _issue_detour(tiles: Array, turn: int) -> bool:
	for offset in tiles.size():
		var tile: Vector2i = tiles[(turn + offset) % tiles.size()]
		if bool(_controller.call("command_selected_move", ExplorationScript.tile_center_world(tile))):
			return true
	return false


# ------------------------------------------------------------------- real GUI

func _run_gui() -> void:
	if DisplayServer.get_name() != "headless" and _requested_window != Vector2i.ZERO:
		DisplayServer.window_set_size(_requested_window)
	await _wait_frames(2)
	print("[HUD_WINDOW] screen=%s window=%s viewport=%s" % [
		str(DisplayServer.screen_get_size()),
		str(DisplayServer.window_get_size()),
		str(get_viewport().get_visible_rect().size)])
	_check("gui_viewport_matches_requested_size",
		DisplayServer.get_name() == "headless" or _requested_window == Vector2i.ZERO
		or get_viewport().get_visible_rect().size == Vector2(_requested_window),
		"viewport=%s requested=%s" % [str(get_viewport().get_visible_rect().size), str(_requested_window)])
	if DisplayServer.get_name() == "headless":
		return
	_check("gui_world_started", await _prepare_world(SLOT), "fresh world")
	var hud: Object = _controller.get_node_or_null("HUD") as Object
	if hud != null and bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	var storage: String = _place_finished(BuildingTypesScript.TYPE_WOOD_STORAGE, STORAGE_ORIGINS)
	_check("gui_storage_placed", storage != "", storage)
	if storage != "":
		_controller.call("colony_object").call("add_storage", storage,
			ItemTypesScript.ID_WOOD_LOG, GUI_STORAGE_SEED)
	# 1) Build the workshop through the real Build button, Architect menu, keys
	#    and a world click.
	var build_rect: Rect2 = hud.call("management_button_rect", "build")
	_check("gui_build_button_visible", build_rect.size.x > 0.0 and build_rect.size.y > 0.0,
		str(build_rect))
	# The HUD finishes laying out on the frame after the world starts, so a click
	# sent with the very first rect can land before the button accepts input.
	# Re-read the rect and retry once instead of weakening the assertion; the
	# detail records how many clicks it actually took.
	var status: Dictionary = {}
	var build_tries: int = 0
	for attempt in 2:
		build_tries = attempt + 1
		await _wait_frames(2)
		build_rect = hud.call("management_button_rect", "build")
		await _click_at(build_rect.get_center())
		status = _controller.call("architect_status")
		if bool(status.get("active", false)):
			break
	_check("gui_architect_opened_by_click", bool(status.get("active", false)),
		"tries=%d %s" % [build_tries, str(status)])
	# The menu is data driven, so the row that picks the workshop is derived
	# from the live row list instead of being hard-coded to "3".
	var type_index: int = await ArchitectInput.find_row(_controller, BuildingTypesScript.TYPE_WOOD_WORKSHOP, _press_key)
	_check("gui_workshop_is_in_the_menu", type_index >= 0, str(status))
	if type_index >= 0:
		await ArchitectInput.choose(_controller, type_index, _press_key)
	status = _controller.call("architect_status")
	_check("gui_workshop_selected_by_key",
		str(status.get("type_id", "")) == BuildingTypesScript.TYPE_WOOD_WORKSHOP, str(status))
	var origin: Vector2i = _pick_origin(WORKSHOP_ORIGINS)
	await _click_world_tile(origin)
	var workshop: String = ""
	for candidate_v in (_controller.call("building_ids") as Array):
		var candidate: String = str(candidate_v)
		if str((_controller.call("building_record", candidate) as Dictionary).get("type", "")) \
				== BuildingTypesScript.TYPE_WOOD_WORKSHOP:
			workshop = candidate
			break
	_check("gui_workshop_blueprint_placed",
		workshop != "" and str(_controller.call("building_state_of", workshop)) == "blueprint",
		workshop)
	await _focus(origin)
	await _shot("01_workshop_blueprint_placed")
	await _press_key(KEY_B)
	_check("gui_architect_closed_by_key",
		not bool((_controller.call("architect_status") as Dictionary).get("active", false)))
	if workshop == "":
		return
	# 2) Real hauling + construction finishes the site.
	var pile: Vector2i = _seed_tile_near(_origin_tile(workshop))
	_check("gui_material_pile_seeded", bool((await _seed(pile, GUI_PILE)).get("ok", false)), str(pile))
	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_CONSTRUCTION, 1)
	var completed: bool = await _wait_until(func() -> bool:
		return bool(_controller.call("is_building_complete", workshop)), 5400)
	_check("gui_workshop_completed_by_work", completed,
		"state=%s" % str(_controller.call("building_state_of", workshop)))
	# Hauling switches off now that the site is built, otherwise the existing
	# hauling job would carry the fresh plank away before the screenshot and the
	# production step could never be observed on the ground.
	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 0)
	await _focus(origin)
	await _shot("02_workshop_completed")
	# 3) Right click the workshop and start the order through the context menu.
	#    The click has to land on a cell the building occupies: a right click on
	#    the empty interaction cell is a move order, not a menu.
	await _click_world_tile(_origin_tile(workshop), MOUSE_BUTTON_RIGHT)
	await _wait_frames(2)
	var actions: Array = hud.call("context_menu_actions")
	var toggle_index: int = -1
	for i in actions.size():
		if str((actions[i] as Dictionary).get("id", "")) == "production_toggle":
			toggle_index = i
			break
	_check("gui_production_action_offered", toggle_index >= 0, JSON.stringify(actions))
	if toggle_index < 0:
		return
	await _shot("03_production_context_menu")
	var colony: Object = _controller.call("colony_object")
	# The menu lays out on the frame after it opens, so a single click can land
	# before the row accepts input. That is a frame race, not a broken action:
	# reopen the menu once and click again rather than loosening the assertion.
	var tries: int = 0
	for attempt in 2:
		tries = attempt + 1
		await _wait_frames(2)
		await _click_at((hud.call("context_menu_row_rect", toggle_index) as Rect2).get_center())
		if bool(colony.call("production_enabled", workshop)):
			break
		await _click_world_tile(_origin_tile(workshop), MOUSE_BUTTON_RIGHT)
		await _wait_frames(2)
		var reopened: Array = hud.call("context_menu_actions")
		for i in reopened.size():
			if str((reopened[i] as Dictionary).get("id", "")) == "production_toggle":
				toggle_index = i
				break
	_check("gui_order_started_by_menu", bool(colony.call("production_enabled", workshop)),
		"tries=%d" % tries)
	_controller.call("select_colonist", 0)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	# 4) Watch the two legs and the plank appear.
	var carried: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) == 1, 3600)
	_check("gui_worker_carrying_a_log", carried,
		"carried=%d" % int(_controller.call("carried_count_of", CARRIER)))
	await _focus(_interact_tile(workshop))
	await _shot("04_worker_carrying_log_to_workshop")
	# With exactly one seeded log the crate is empty while the carrier walks.
	# The old input_stored-first HUD called this "waiting for wood".
	var carrying_row: Dictionary = _report_row()
	var carrying_sites: String = str(hud.call("_sites_text"))
	var waiting_word: String = tr("waiting for %s") % Text.item_name(ItemTypesScript.ID_WOOD_LOG)
	_check("gui_hud_not_waiting_for_wood_while_carrying",
		str(carrying_row.get("status", "")) != "waiting for input" \
			and not carrying_sites.contains(waiting_word),
		carrying_sites.replace("\n", " | "))
	var carrying_status: bool = await _wait_until(func() -> bool:
		return str(_report_row().get("status", "")) == "carrying input", 900)
	_check("gui_hud_shows_carrying_input", carrying_status,
		str(hud.call("_sites_text")).replace("\n", " | "))
	var working_word: String = tr("working %.1f/%.1fs").split(" ")[0]
	var gui_working: bool = await _wait_until(func() -> bool:
		var report: Dictionary = _report_row()
		return str(report.get("status", "")) == "working" \
			and float(report.get("progress", 0.0)) > 0.0, 2400)
	_check("gui_hud_shows_working_progress",
		gui_working and str(hud.call("_sites_text")).contains(working_word),
		str(hud.call("_sites_text")).replace("\n", " | "))
	var produced: bool = await _wait_until(func() -> bool:
		return int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)) >= 1, 5400)
	_check("gui_plank_produced", produced, "planks=%d" % int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)))
	# The plank is not only data: the item layer has to be painting it on a tile
	# the player can see, or the output would be an invisible result. The layer
	# repaints on a timer, so give it a few frames before asking.
	var item_layer: Object = _controller.get_node_or_null("ItemLayer") as Object
	var painted_at: Vector2i = Vector2i(-1, -1)
	var painted_waits: int = 0
	for attempt in 60:
		painted_at = Vector2i(-1, -1)
		if item_layer != null:
			for tile_v in (item_layer.call("drawn_tiles") as Array):
				var tile: Vector2i = tile_v
				if (item_layer.call("items_at", tile) as Array).has(ItemTypesScript.ID_WOOD_PLANK):
					painted_at = tile
					break
		if painted_at != Vector2i(-1, -1):
			break
		painted_waits += 1
		await get_tree().process_frame
	_check("gui_plank_is_painted", painted_at != Vector2i(-1, -1),
		"tile=%s drawn=%s waits=%d" % [str(painted_at),
			str(item_layer.call("drawn_count")) if item_layer != null else "no layer",
			painted_waits])
	var sites_text: String = str(hud.call("_sites_text"))
	# The header is translated by the HUD itself, so the check follows the
	# localization table instead of hard-coding an English word.
	_check("gui_production_is_visible_in_the_hud",
		sites_text.contains(tr("PRODUCTION")) and sites_text.contains(
			"%s  #%s  " % [Text.building_name(BuildingTypesScript.TYPE_WOOD_WORKSHOP),
				workshop.trim_prefix("building:")]),
		sites_text.replace("\n", " | "))
	await _focus(origin)
	await _shot("05_plank_on_the_ground")
	# 5) Haul it back into the crate with the existing job.
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 0)
	_set_priority(CARRIER, WorkSettingsScript.JOB_HAULING, 1)
	var stored: bool = await _wait_until(func() -> bool:
		return int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_PLANK)) >= 1, 5400)
	_check("gui_plank_hauled_back_into_storage", stored,
		"stored=%d" % int(colony.call("storage_total", storage, ItemTypesScript.ID_WOOD_PLANK)))
	await _focus(_interact_tile(storage))
	await _shot("06_plank_in_storage")
	var totals: Dictionary = _totals()
	# The pile paid for the workshop and the test put its own logs in the crate.
	# One of those logs became the plank, so the total is unchanged: production
	# changes the shape of a unit, never how many units exist.
	var bill: int = int(BuildingTypesScript.build_materials(
		BuildingTypesScript.TYPE_WOOD_WORKSHOP).get(ItemTypesScript.ID_WOOD_LOG, 0))
	var expected_units: int = GUI_PILE - bill + GUI_STORAGE_SEED
	_check("gui_conserved",
		int(totals["total"]) + int(_plank_total()) == expected_units,
		"%s expected=%d" % [JSON.stringify(totals), expected_units])


# ------------------------------------------------------------------- helpers

func _colonist_id(index: int) -> String:
	var ids: Array = _controller.call("colonist_ids")
	if index < 0 or index >= ids.size():
		return ""
	return str(ids[index])


func _prepare_world(slot: String) -> bool:
	_clear_slot(slot)
	if not bool(_controller.call("start_new_world", slot)):
		return false
	await _wait_frames(24)
	for index in 2:
		_controller.call("set_colonist_work_period", index, WORK_PERIOD)
		for job in WorkSettingsScript.KNOWN_JOBS:
			_controller.call("set_work_priority", _colonist_id(index), str(job), 0)
	_controller.call("select_colonist", 0)
	return true


func _set_priority(colonist_id: String, job: String, value: int) -> void:
	_controller.call("set_work_priority", colonist_id, job, value)


func _place_finished(type_id: String, origins: Array[Vector2i]) -> String:
	for origin in origins:
		var placed: Dictionary = _controller.call("place_building", type_id, origin)
		if bool(placed.get("ok", false)):
			return str(placed.get("id", ""))
	return ""


## Places a site exactly like the Architect does (blueprint, not a finished
## building) and returns the origin alongside the id, because the saved record
## only knows the id and every later step needs the cells.
func _place_blueprint(type_id: String) -> Dictionary:
	var colony: Object = _controller.call("colony_object")
	for origin in WORKSHOP_ORIGINS:
		var placed: Dictionary = colony.call("place_blueprint", type_id, origin)
		if bool(placed.get("ok", false)):
			return {"ok": true, "id": str(placed.get("id", "")),
				"x": origin.x, "y": origin.y}
	return {"ok": false, "id": "", "x": 0, "y": 0, "error": "no legal site"}


func _pick_origin(origins: Array[Vector2i]) -> Vector2i:
	var colony: Object = _controller.call("colony_object")
	for origin in origins:
		var gate: Dictionary = colony.call("can_place",
			BuildingTypesScript.TYPE_WOOD_WORKSHOP, origin)
		if bool(gate.get("ok", false)):
			return origin
	return origins[0]


## Cycle the real Architect categories and return the requested row.
func _interact_tile(building_id: String) -> Vector2i:
	return _controller.call("colony_object").call("building_interact_tile", building_id)


func _origin_tile(building_id: String) -> Vector2i:
	var record: Dictionary = _controller.call("building_record", building_id)
	return Vector2i(int(record.get("x", 0)), int(record.get("y", 0)))


## A standable, unoccupied tile close to `origin`, for a test material pile. A
## fixed offset would sometimes land in a cliff or inside the footprint, which
## would make the suite depend on how the world happened to generate.
func _seed_tile_near(origin: Vector2i) -> Vector2i:
	for radius in range(1, 5):
		for dx in range(-radius, radius + 1):
			for dy in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dy)) != radius:
					continue
				var tile: Vector2i = origin + Vector2i(dx, dy)
				if not bool(_controller.call("is_tile_walkable", tile)):
					continue
				if not (_controller.call("building_at", tile) as Dictionary).is_empty():
					continue
				return tile
	return origin


func _near(record: Dictionary, offset: Vector2i) -> Vector2i:
	return Vector2i(int(record.get("x", 0)), int(record.get("y", 0))) + offset


## The context menu is opened from a building's own cells, exactly like a mouse
## hit: `building_at(tile)` is resolved through occupancy, so passing the
## interaction cell would return an empty target and hide every action.
func _context_for_building(building_id: String) -> Dictionary:
	var target: Dictionary = {
		"kind": "building", "tile": _origin_tile(building_id), "visible": true,
		"id": building_id,
	}
	return _controller.call("context_actions_for_target", target) as Dictionary


func _has_action(payload: Dictionary, action_id: String) -> bool:
	for action_v in (payload.get("actions", []) as Array):
		if str((action_v as Dictionary).get("id", "")) == action_id:
			return true
	return false


func _seed(tile: Vector2i, count: int, item: String = ItemTypesScript.ID_WOOD_LOG) -> Dictionary:
	var result: Dictionary = {}
	for attempt in 60:
		result = _controller.call("debug_add_ground_items", tile, item, count) as Dictionary
		if bool(result.get("ok", false)):
			return result
		await get_tree().process_frame
	return result


func _plank_total() -> int:
	return int(_ground_total(ItemTypesScript.ID_WOOD_PLANK)) \
		+ int((_controller.call("colony_object") as Object).call(
			"cargo_total", ItemTypesScript.ID_WOOD_PLANK)) \
		+ int((_controller.call("colony_object") as Object).call(
			"storage_total_all", ItemTypesScript.ID_WOOD_PLANK))


## Every authoritative owner of `item`, plus the delivered-only blueprint bills.
## A finished building's bill was consumed by construction, so it is reported
## separately instead of being counted as still-owned wood.
func _totals(item: String = ItemTypesScript.ID_WOOD_LOG) -> Dictionary:
	var colony: Object = _controller.call("colony_object")
	var ground: int = _ground_total(item)
	var carried: int = int(colony.call("cargo_total", item))
	var stored: int = int(colony.call("storage_total_all", item))
	var delivered: int = 0
	var consumed: int = 0
	for id_v in (_controller.call("building_ids") as Array):
		var building_id: String = str(id_v)
		var row: Dictionary = colony.call("delivered_of", building_id) as Dictionary
		if str(_controller.call("building_state_of", building_id)) == "blueprint":
			delivered += int(row.get(item, 0))
		else:
			consumed += int(row.get(item, 0))
	return {"ground": ground, "carried": carried, "stored": stored,
		"delivered": delivered, "consumed": consumed,
		"total": ground + carried + stored + delivered}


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
	var screen: Vector2 = get_viewport().get_canvas_transform() * world
	var back: Vector2 = _controller.call("screen_to_world", screen)
	_transform_checks += 1
	_check("gui_screen_transform_roundtrip_%d" % _transform_checks,
		back.distance_to(world) < 1.0,
		"world=%s screen=%s back=%s" % [str(world), str(screen), str(back)])
	return screen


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
	_check("shot_%s" % tag, err == OK, path)


func _parse_size(text: String) -> Vector2i:
	var parts: PackedStringArray = text.split("x")
	if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return Vector2i.ZERO
	return Vector2i(int(parts[0]), int(parts[1]))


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


func _read_report(path: String) -> Dictionary:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	return parsed as Dictionary if parsed is Dictionary else {}


func _write_report(path: String) -> void:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(_report, "  "))
	file.close()


func _slot_dir(slot: String) -> String:
	return "user://saves/%s" % slot


func _clear_slot(slot: String) -> void:
	var dir: String = _slot_dir(slot)
	if DirAccess.dir_exists_absolute(dir):
		var handle: DirAccess = DirAccess.open(dir)
		if handle != null:
			for file_name in handle.get_files():
				handle.remove(file_name)
	var path: String = "%s/world.json" % dir
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


## Four finite orders share the same worker budget. Storage routes remain open,
## but only the fourth workshop can be reached from its own crate.
func _run_workshop_onward_fair() -> void:
	var started := await _prepare_world("mvp05b_workshop_onward_fair")
	_check("onward_world_started", started)
	if not started:
		return
	var used: Array = []
	var benches: Array[String] = []
	var origins: Array[Vector2i] = []
	var crates: Array[String] = []
	var regions := [Rect2i(4, 4, 10, 7), Rect2i(14, 4, 10, 7),
		Rect2i(4, 17, 10, 7), Rect2i(16, 21, 12, 7)]
	for region: Rect2i in regions:
		var bench := _place_bench(region, used)
		if bench.is_empty():
			break
		benches.append(str(bench.id))
		origins.append(bench.origin)
		used.append(bench.origin)
	_check("onward_four_workshops_placed", benches.size() == 4, str(benches))
	if benches.size() != 4:
		return
	for origin in origins:
		var crate := _place_crate_near(origin, used)
		if crate.is_empty():
			break
		crates.append(str(crate.id))
		used.append(crate.origin)
	_check("onward_four_nearby_crates_placed", crates.size() == 4, str(crates))
	if crates.size() != 4:
		return

	var colony: Object = _controller.call("colony_object")
	var paths: Object = _controller.call("navigation_service")
	var item := ItemTypesScript.ID_WOOD_LOG
	var blocked: Array = []
	var ownership_ok := true
	var orders_ok := true
	for i in benches.size():
		ownership_ok = ownership_ok and _nearest_bench(crates[i], benches) == benches[i]
		var stock: Dictionary = colony.call("add_storage", crates[i], item, 1)
		var order: Dictionary = _controller.call("command_set_production", benches[i], true, 1)
		orders_ok = orders_ok and stock.ok and order.ok and colony.call("production_remaining", benches[i]) == 1
		if i < 3:
			var tile := _interact_tile(benches[i])
			blocked.append(tile)
			_controller.call("debug_block_tile", tile)
	_check("onward_ownership_and_one_log_each", ownership_ok and orders_ok)
	var reachability_ok := true
	var workers := _controller.get_node("Colonists")
	for i in benches.size():
		var start := _interact_tile(crates[i])
		for worker_index in 2:
			var worker_tile: Vector2i = workers.get_child(worker_index).call("world_tile")
			var leg: Dictionary = paths.call("find_path", worker_tile, start, 1024)
			reachability_ok = reachability_ok and leg.ok
		var onward: Dictionary = paths.call("find_path", start, _interact_tile(benches[i]), 1024)
		reachability_ok = reachability_ok and onward.ok == (i == 3)
	_check("onward_only_fourth_second_leg_is_open", reachability_ok)
	if not ownership_ok or not orders_ok or not reachability_ok:
		_unblock_site(blocked)
		return

	# The normal start shares a work identity; isolate the first worker's budget.
	_controller.call("debug_split_profiles")
	var separate_profiles: bool = _controller.call("work_profile_of", CARRIER) != _controller.call("work_profile_of", SECOND)
	_check("onward_worker_budgets_can_be_isolated", separate_profiles)
	if not separate_profiles:
		_unblock_site(blocked)
		return
	var first_three: Array[String] = []
	for i in 3:
		first_three.append("produce:%s" % benches[i])
	var fourth := "produce:%s" % benches[3]
	# debug_dispatch_now increments the counter; pass zero starts at the head.
	_controller.set("_dispatch_passes", -1)
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_controller.call("debug_dispatch_now")
	var stats: Dictionary = _controller.call("work_dispatch_stats")
	var first_calls: int = stats.path_calls
	var first_claims: Dictionary = _controller.call("work_claims")
	_check("onward_one_worker_first_pass_six_probes_no_claim", first_calls == 6 and first_claims.is_empty(),
		"calls=%d claims=%s" % [first_calls, first_claims])
	var first_blocked_claim := first_three.any(func(key): return first_claims.has(key))
	var first_cargo: int = colony.call("cargo_total", item)
	var chosen_in_pass := -1
	var max_calls := first_calls
	var blocked_claimed: bool = first_blocked_claim
	_set_priority(SECOND, WorkSettingsScript.JOB_PRODUCTION, 1)
	for pass_number in range(2, 5):
		_controller.call("debug_dispatch_now")
		stats = _controller.call("work_dispatch_stats")
		max_calls = maxi(max_calls, stats.path_calls)
		var claims: Dictionary = _controller.call("work_claims")
		blocked_claimed = blocked_claimed or first_three.any(func(key): return claims.has(key))
		if claims.has(fourth):
			chosen_in_pass = pass_number
			break
	_check("onward_fourth_claimed_within_four_passes", chosen_in_pass > 0 and not blocked_claimed,
		"pass=%d blocked_claim=%s" % [chosen_in_pass, blocked_claimed])
	_check("onward_path_budgets_unchanged", stats.max_path_attempts == 6 and stats.path_budget == 12
		and max_calls <= 12, "first=%d max_global=%d" % [first_calls, max_calls])
	_check("onward_no_input_before_worker_moves", first_cargo == 0 and colony.call("storage_total_all", item) == 4)
	if chosen_in_pass < 0 or blocked_claimed:
		_unblock_site(blocked)
		return

	var produced_condition := func() -> bool:
		return _ground_total(ItemTypesScript.ID_WOOD_PLANK) == 1 \
			and not colony.call("production_enabled", benches[3])
	var produced := await _wait_until(produced_condition, 5400)
	_check("onward_fourth_produced_exactly_one", produced and colony.call("storage_total", crates[3], item) == 0
		and colony.call("cargo_total", item) == 0)
	var untouched := true
	for i in 3:
		untouched = untouched and colony.call("storage_total", crates[i], item) == 1 \
			and _controller.call("debug_failures_for", first_three[i]) == 0 \
			and _controller.call("debug_claim_owner", first_three[i]) == "" \
			and colony.call("production_progress", benches[i]) == 0.0
	_check("onward_three_blocked_orders_never_take_stock_or_fail", untouched)
	_controller.call("debug_unblock_tile", blocked[0])
	var reopened_condition := func() -> bool:
		return _ground_total(ItemTypesScript.ID_WOOD_PLANK) == 2 \
			and not colony.call("production_enabled", benches[0])
	var reopened := await _wait_until(reopened_condition, 5400)
	_check("onward_reopened_workshop_consumes_one_and_resumes", reopened
		and colony.call("storage_total", crates[0], item) == 0
		and colony.call("storage_total", crates[1], item) == 1
		and colony.call("storage_total", crates[2], item) == 1)
	_unblock_site(blocked)



func _run_industrial_restock() -> void:
	var guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
	var home: String = guard.exact_home("uf-restock-")
	var saves := ProjectSettings.globalize_path("user://saves")
	if home.is_empty() or not guard.no_links(saves) or DirAccess.dir_exists_absolute(saves) or FileAccess.file_exists(saves):
		_check("restock_requires_isolated_fresh_profile", false)
		return
	var started := await _prepare_world("uf_industrial_restock")
	_check("restock_world", started)
	if not started:
		return
	_controller.call("debug_split_profiles")
	var smelter := _place_finished(BuildingTypesScript.TYPE_IRON_SMELTER, WORKSHOP_ORIGINS)
	var depot := _place_finished(BuildingTypesScript.TYPE_MINERAL_DEPOT, STORAGE_ORIGINS)
	_check("restock_finished_facilities", not smelter.is_empty() and not depot.is_empty())
	if smelter.is_empty() or depot.is_empty():
		return
	var colony: Object = _controller.call("colony_object")
	var ore := ItemTypesScript.ID_IRON_ORE
	var ingot := ItemTypesScript.ID_IRON_INGOT
	var first: Dictionary = colony.call("add_storage", depot, ore, 1)
	var accepted: Dictionary = _controller.call("command_set_production", smelter, true, 1)
	_check("restock_single_order_and_one_initial_ore", bool(first.get("ok", false))
		and bool(accepted.get("ok", false)) and int(_totals(ore).total) == 1)
	if not first.get("ok", false) or not accepted.get("ok", false):
		return
	_set_priority(CARRIER, WorkSettingsScript.JOB_PRODUCTION, 1)
	_set_priority(SECOND, WorkSettingsScript.JOB_HAULING, 1)
	var depot_tile: Vector2i = colony.call("building_interact_tile", depot)
	var shop_tile: Vector2i = colony.call("building_interact_tile", smelter)
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(shop_tile))
	var key := "produce:%s" % smelter
	await _wait_frames(90)
	var short: Dictionary = (_controller.call("production_report", smelter) as Array)[0]
	_check("restock_shortage_keeps_order_without_a_doomed_claim",
		short.status == "waiting for input" and int(short.input_stored) == 1
		and bool(short.enabled) and int(short.remaining) == 1 and float(short.progress) == 0.0
		and str(_controller.call("debug_claim_owner", key)).is_empty() and int(_totals(ore).total) == 1, str(short))
	var raw: Dictionary = await _seed(_seed_tile_near(_origin_tile(depot)), 1, ore)
	_check("restock_second_ore_is_ground_supply", bool(raw.get("ok", false)))
	if not raw.get("ok", false):
		return
	var brought := false
	var reserved := false
	var carried := false
	var stored_ingot := false
	var held_single_order := true
	for frame in 3600:
		await get_tree().process_frame
		if int(colony.call("storage_total", depot, ore)) == 2:
			brought = true
		var owner := str(_controller.call("debug_claim_owner", key))
		var assignments: Dictionary = _controller.get("_auto_assignments")
		var work: Dictionary = assignments.get(CARRIER, {})
		if (owner == CARRIER and work.get("key") == key and work.get("storage") == depot
				and work.get("item") == ore and work.get("tile") == depot_tile and int(work.get("reserved", 0)) == 2):
			reserved = true
		var cargo: Dictionary = colony.call("cargo_of", CARRIER)
		if owner == CARRIER and cargo.get("item_type_id") == ore and int(cargo.get("count", 0)) == 2:
			carried = true
		if int(colony.call("production_remaining", smelter)) > 0 and not bool(colony.call("production_enabled", smelter)):
			held_single_order = false
		if int(colony.call("storage_total", depot, ingot)) == 1 and not bool(colony.call("production_enabled", smelter)):
			stored_ingot = true
			break
	_check("restock_hauler_delivered_two_ore_in_depot", brought)
	_check("restock_producer_claimed_same_enabled_order_and_reserved_two", held_single_order and reserved)
	_check("restock_worker_carried_both_reserved_ore", carried)
	var total_ore := int(_totals(ore).total)
	var total_ingots := int(_totals(ingot).total)
	_check("restock_one_ingot_stored_no_duplicate_or_claim", stored_ingot and total_ore == 0 and total_ingots == 1
		and int(colony.call("production_remaining", smelter)) == 0
		and str(_controller.call("debug_claim_owner", key)).is_empty(),
		"ore=%d ingots=%d" % [total_ore, total_ingots])
