extends Node

## MVP-03-C verification driver: a supplied blueprint becomes a building.
##
## Modes (pass with `-- --uf-build-mode=`):
##   full     in-scene suite: construction, pause/resume, walls and doors,
##            the finished bench, persistence, legacy migration, one real chain
##   prepare  write a half-built site and record what it should look like
##   verify   separate process: --uf-autoload-save reads that slot back
##   (default is full)
##
## The rule under test is the same one B was built on: progress lives in
## ColonyState, not in the colonist's head. Everything here that looks like a
## pause, an interruption or a reload is really the same assertion - the site
## keeps the seconds it already earned and never gets them from anywhere else.

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const ResearchTreeScript = preload("res://scripts/world/research_tree.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")

const SLOT: String = "mvp03c_build"
const PERSIST_SLOT: String = "mvp03c_build_restart"
const CHAIN_SLOT: String = "mvp03c_build_chain"

const WALL_SITE: Vector2i = Vector2i(6, 6)
const DOOR_SITE: Vector2i = Vector2i(9, 6)
const BENCH_SITE: Vector2i = Vector2i(12, 9)
const CHAIN_SITE: Vector2i = Vector2i(6, 6)
const CHAIN_PILE: Vector2i = Vector2i(9, 6)
const BENCH_INTERACT: Vector2i = Vector2i(12, 10)

const WORK_PERIOD: float = 0.2
const CARRIER: String = "Colonist0"
const WALL_BILL: int = 2
const DOOR_BILL: int = 3
const BENCH_BILL: int = 6
const CHAIN_SEED: int = 6
const RESTART_REPORT_PATH: String = "user://mvp03c_build_restart_report.json"

var _controller: Node = null
var _mode: String = "full"
var _shot_prefix: String = ""
var _report: Dictionary = {"checks": {}, "ok": false}


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-build-mode="):
			_mode = str(arg.trim_prefix("--uf-build-mode="))
		elif arg.begins_with("--uf-build-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-build-shot-prefix="))
	_report["mode"] = _mode
	_controller = get_parent()
	call_deferred("_dispatch")


func _dispatch() -> void:
	match _mode:
		"prepare":
			await _run_prepare()
		"verify":
			await _run_verify()
		_:
			await _run_full()


# --------------------------------------------------------------------- suite

func _run_full() -> void:
	await _run_wall_checks()
	await _run_pause_checks()
	await _run_door_checks()
	await _run_bench_checks()
	await _run_persistence_checks()
	_run_migration_checks()
	await _run_chain_checks()

	_report["ok"] = _all_checks_ok()
	_print_summary("MVP03C_BUILD")
	get_tree().quit(0 if bool(_report["ok"]) else 2)


## A wall, from "the colony owes me two logs" to "you cannot walk here".
func _run_wall_checks() -> void:
	_clear_slot(SLOT)
	_check("wall_world_started", bool(_controller.call("start_new_world", SLOT)), "fresh world")
	await _wait_frames(24)
	_prepare_builder()
	_controller.call("choose_building", BuildingTypesScript.TYPE_WOOD_WALL)
	var placed: Dictionary = _controller.call("place_blueprint_at", WALL_SITE)
	_wall = str(placed.get("id", ""))
	_controller.call("toggle_architect")
	_check("wall_blueprint_placed", bool(placed.get("ok", false)) and _wall == "building:1",
		str(placed))
	_check("wall_starts_waiting_for_materials",
		_status(_wall) == "waiting for materials", _status(_wall))

	# Construction is gated by the bill, not by enthusiasm: a colonist that
	# arrives at a site nobody supplied gets nothing but a refusal.
	var early: Dictionary = _colony().call("advance_construction", _wall, 5.0)
	_check("wall_refused_without_materials", not bool(early.get("ok", false))
		and str(early.get("error", "")).contains("missing materials"), str(early))
	_check("wall_progress_still_zero", _fraction(_wall) == 0.0, "%.3f" % _fraction(_wall))
	# And no builder is dispatched to it: the candidate list only holds supplied
	# sites, so the pass never spends a path search on a site it cannot build.
	await _wait_frames(30)
	_check("wall_not_assigned_while_unsupplied", _builder(_wall) == "",
		"builder=%s" % _builder(_wall))
	_check("wall_has_no_eager_progress", _fraction(_wall) == 0.0,
		"%.3f after 30 frames" % _fraction(_wall))

	var filled: Dictionary = _supply(_wall, ItemTypesScript.ID_WOOD_LOG, WALL_BILL)
	_check("wall_supplied", bool(filled.get("ok", false)), str(filled))
	_check("wall_ready_to_build", _status(_wall) == "ready to build", _status(_wall))

	# Evidence screenshot: a supplied site with the builder on its way.
	_focus(WALL_SITE)
	await _wait_frames(12)
	await _shot("01_wall_ready_to_build")

	var staffed: bool = await _wait_until(func() -> bool:
		return _status(_wall) == "building", 600)
	_check("wall_gets_a_builder", staffed, "status=%s builder=%s" % [_status(_wall), _builder(_wall)])
	_check("wall_builder_is_the_colonist", _builder(_wall) == CARRIER, _builder(_wall))

	var started: float = _fraction(_wall)
	var sim_before: float = float(_controller.call("simulation_time"))
	var grew: bool = await _wait_until(func() -> bool:
		return _fraction(_wall) > started, 600)
	var sim_after: float = float(_controller.call("simulation_time"))
	_check("wall_progress_grows", grew, "from %.3f" % started)
	# Credit cannot exceed the clock it happened in. This is the "one simulated
	# time" rule stated as an inequality, so it stays true at any speed.
	# The slack is one work period, because a cycle in flight when the sample was
	# taken may not have landed yet: progress can never exceed the clock plus the
	# one cycle that was already running.
	_check("wall_progress_within_simulated_time",
		_fraction(_wall) * BuildingTypesScript.build_seconds(BuildingTypesScript.TYPE_WOOD_WALL)
			<= (sim_after - sim_before) + WORK_PERIOD * 1.5,
		"progress=%.2fs sim=%.2fs" % [
			_fraction(_wall) * BuildingTypesScript.build_seconds(BuildingTypesScript.TYPE_WOOD_WALL),
			sim_after - sim_before])

	var finished: bool = await _wait_until(func() -> bool:
		return bool(_controller.call("is_building_complete", _wall)), 2400)
	_check("wall_completes", finished, "fraction=%.3f" % _fraction(_wall))
	_check("wall_state_is_complete", _status(_wall) == "complete", _status(_wall))
	_check("wall_fraction_is_one", _fraction(_wall) == 1.0, "%.3f" % _fraction(_wall))
	_check("wall_id_did_not_change", _wall == "building:1", _wall)
	_check("wall_blocks_movement",
		bool(_colony().call("blocks_movement_at", WALL_SITE)), "blocks_movement_at")
	_check("wall_tile_is_not_walkable",
		not bool(_controller.call("is_tile_walkable", WALL_SITE)), "is_tile_walkable")
	var blocked: Dictionary = _controller.call("find_path", WALL_SITE + Vector2i(-1, 0), WALL_SITE)
	_check("wall_blocks_pathing", not bool(blocked.get("ok", false)),
		str(blocked.get("reason", "")))
	# Evidence screenshot: a finished wall, drawn as a building and not a ghost.
	_focus(WALL_SITE)
	await _wait_frames(12)
	await _shot("02_wall_finished")


## Pause, interrupt and resume are three names for "the seconds stay put".
func _run_pause_checks() -> void:
	_clear_slot(SLOT)
	_check("pause_world_started", bool(_controller.call("start_new_world", SLOT)), "fresh world")
	await _wait_frames(24)
	_prepare_builder()
	_controller.call("choose_building", BuildingTypesScript.TYPE_WOOD_WALL)
	var placed: Dictionary = _controller.call("place_blueprint_at", WALL_SITE)
	_pause_site = str(placed.get("id", ""))
	_controller.call("toggle_architect")
	_check("pause_blueprint_placed", bool(placed.get("ok", false)), str(placed))
	_supply(_pause_site, ItemTypesScript.ID_WOOD_LOG, WALL_BILL)

	var building: bool = await _wait_until(func() -> bool:
		return _fraction(_pause_site) > 0.2, 900)
	_check("pause_progress_happened", building, "fraction=%.3f" % _fraction(_pause_site))

	# Pause = turn the job off. The controller stops the running cycle and the
	# site keeps its progress; nothing is reset, nothing continues.
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_CONSTRUCTION, 0)
	await _wait_frames(6)
	var paused_at: float = _fraction(_pause_site)
	_check("pause_status_is_paused",
		_status(_pause_site) == "paused" or _status(_pause_site) == "complete",
		_status(_pause_site))
	await _wait_frames(60)
	var still: float = _fraction(_pause_site)
	_check("pause_froze_progress", is_equal_approx(still, paused_at),
		"was %.4f now %.4f" % [paused_at, still])
	_check("pause_kept_the_progress", still > 0.0, "%.4f" % still)
	# Evidence screenshot: the HUD says "paused" while the bar stays where it was.
	_focus(WALL_SITE)
	await _wait_frames(12)
	await _shot("03_wall_paused_at_progress")

	# The world clock frozen freezes it too: a pause is not a background build.
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_CONSTRUCTION, 1)
	var resumed: bool = await _wait_until(func() -> bool:
		return _fraction(_pause_site) > still, 900)
	_check("resume_continues_from_where_it_stopped", resumed,
		"from %.4f to %.4f" % [still, _fraction(_pause_site)])

	_controller.call("set_simulation_paused", true)
	await _wait_frames(4)
	var frozen_at: float = _fraction(_pause_site)
	await _wait_frames(40)
	var after_freeze: float = _fraction(_pause_site)
	_check("simulation_pause_freezes_construction",
		is_equal_approx(frozen_at, after_freeze) or bool(_controller.call("is_building_complete", _pause_site)),
		"%.4f -> %.4f" % [frozen_at, after_freeze])
	_controller.call("set_simulation_paused", false)
	var thawed: bool = await _wait_until(func() -> bool:
		return _fraction(_pause_site) > after_freeze, 900)
	_check("simulation_resume_continues", thawed,
		"%.4f -> %.4f" % [after_freeze, _fraction(_pause_site)])

	# Int: cancel the colonist's cycle outright. Progress belongs to the site.
	_controller.call("colonist_node", 0).call("cancel_work")
	var interrupted_at: float = _fraction(_pause_site)
	await _wait_frames(30)
	# Cancelling the cycle must never rewind the clock. It is not "no further
	# progress": the dispatcher will re-assign the site, which is a resume.
	_check("interrupt_never_rewinds_progress",
		_fraction(_pause_site) >= interrupted_at, "%.4f -> %.4f" % [
			interrupted_at, _fraction(_pause_site)])


## A door is the one structure that must stay passable - otherwise the wall it
## exists for is a prison.
func _run_door_checks() -> void:
	_clear_slot(SLOT)
	_check("door_world_started", bool(_controller.call("start_new_world", SLOT)), "fresh world")
	await _wait_frames(24)
	_prepare_builder()
	_controller.call("choose_building", BuildingTypesScript.TYPE_WOOD_DOOR)
	var placed: Dictionary = _controller.call("place_blueprint_at", DOOR_SITE)
	_door = str(placed.get("id", ""))
	_controller.call("toggle_architect")
	_check("door_blueprint_placed", bool(placed.get("ok", false)) and _door == "building:1",
		str(placed))
	_check("door_blueprint_is_walkable_while_planned",
		bool(_controller.call("is_tile_walkable", DOOR_SITE)), "a blueprint blocks nothing")
	_supply(_door, ItemTypesScript.ID_WOOD_LOG, DOOR_BILL)
	var finished: bool = await _wait_until(func() -> bool:
		return bool(_controller.call("is_building_complete", _door)), 2400)
	_check("door_completes", finished, "fraction=%.3f" % _fraction(_door))
	_check("door_does_not_block",
		not bool(_colony().call("blocks_movement_at", DOOR_SITE)), "blocks_movement_at")
	_check("door_stays_walkable",
		bool(_controller.call("is_tile_walkable", DOOR_SITE)), "is_tile_walkable")
	var through: Dictionary = _controller.call("find_path", DOOR_SITE + Vector2i(-1, 0), DOOR_SITE)
	_check("door_can_be_walked_through", bool(through.get("ok", false)),
		str(through.get("reason", "")))


## The bench keeps its 03A rule, but now the other side of it exists: it becomes
## usable the moment construction finishes, and not one cycle earlier.
func _run_bench_checks() -> void:
	_clear_slot(SLOT)
	_check("bench_world_started", bool(_controller.call("start_new_world", SLOT)), "fresh world")
	await _wait_frames(24)
	_prepare_builder()
	_controller.call("select_colonist", 0)
	_controller.call("choose_building", BuildingTypesScript.TYPE_RESEARCH_BENCH)
	var placed: Dictionary = _controller.call("place_blueprint_at", BENCH_SITE)
	_bench = str(placed.get("id", ""))
	_controller.call("toggle_architect")
	_check("bench_blueprint_placed", bool(placed.get("ok", false)), str(placed))
	var early: Dictionary = _controller.call("command_selected_research", _bench,
		ResearchTreeScript.TECH_DEEP_DRILLING)
	_check("bench_blueprint_not_usable", not bool(early.get("ok", false))
		and str(early.get("error", "")).contains("not finished yet"), str(early))
	_supply(_bench, ItemTypesScript.ID_WOOD_LOG, BENCH_BILL)
	var finished: bool = await _wait_until(func() -> bool:
		return bool(_controller.call("is_building_complete", _bench)), 2400)
	_check("bench_completes", finished, "fraction=%.3f" % _fraction(_bench))
	_check("bench_interact_tile_is_derived",
		_controller.call("building_interact", _bench) == BENCH_INTERACT,
		str(_controller.call("building_interact", _bench)))
	var now: Dictionary = _controller.call("command_selected_research", _bench,
		ResearchTreeScript.TECH_DEEP_DRILLING)
	_check("bench_usable_after_completion", bool(now.get("ok", false)), str(now))
	var progressed: bool = await _wait_until(func() -> bool:
		return float(_controller.call("research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING)) > 0.0,
		1200)
	_check("bench_actually_researches", progressed,
		"seconds=%.3f" % float(_controller.call("research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING)))


## A half-built site and a finished one both have to survive a round trip.
func _run_persistence_checks() -> void:
	_clear_slot(PERSIST_SLOT)
	_check("persist_world_started", bool(_controller.call("start_new_world", PERSIST_SLOT)), "fresh world")
	await _wait_frames(24)
	_prepare_builder()
	_controller.call("choose_building", BuildingTypesScript.TYPE_WOOD_WALL)
	var placed: Dictionary = _controller.call("place_blueprint_at", WALL_SITE)
	var site: String = str(placed.get("id", ""))
	_controller.call("toggle_architect")
	_check("persist_blueprint_placed", bool(placed.get("ok", false)), str(placed))
	_supply(site, ItemTypesScript.ID_WOOD_LOG, WALL_BILL)
	var building: bool = await _wait_until(func() -> bool:
		return _fraction(site) > 0.3, 900)
	_check("persist_progress_happened", building, "%.3f" % _fraction(site))
	# Freeze the builder first: the save must record a stopped site, not a race
	# between the file and the next cycle.
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_CONSTRUCTION, 0)
	await _wait_frames(4)
	var before: float = _fraction(site)
	_check("persist_save_ok", bool(_controller.call("save_slot", PERSIST_SLOT)),
		str(_controller.call("last_save_error")))
	var loaded: Dictionary = _controller.call("load_slot", PERSIST_SLOT)
	_check("persist_load_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	await _wait_frames(6)
	_check("persist_progress_restored", absf(_fraction(site) - before) < 0.0001,
		"before=%.4f after=%.4f" % [before, _fraction(site)])
	_check("persist_material_restored",
		int((_controller.call("building_delivered_materials", site) as Dictionary)
			.get(ItemTypesScript.ID_WOOD_LOG, -1)) == WALL_BILL,
		str(_controller.call("building_delivered_materials", site)))
	_check("persist_status_restored", _status(site) == "paused", _status(site))
	_check("persist_still_not_finished", not bool(_controller.call("is_building_complete", site)),
		"half a wall is still half a wall")


## A save written before the lifecycle existed has finished buildings in it. The
## bench in that save must be usable the moment it loads, not "almost usable".
func _run_migration_checks() -> void:
	var legacy: Dictionary = _legacy_payload()
	var probe: Object = ColonyStateScript.new()
	_check("legacy_payload_accepted", bool(probe.call("deserialize", legacy)),
		str(probe.get("last_error")))
	_check("legacy_bench_is_complete",
		bool(probe.call("is_complete", "building:1")), str(probe.call("building_state", "building:1")))
	_check("legacy_bench_is_supplied", bool(probe.call("is_supplied", "building:1")),
		str(probe.call("missing_materials", "building:1")))
	_check("legacy_bench_progress_is_full",
		float(probe.call("construction_fraction", "building:1")) == 1.0,
		"%.3f" % float(probe.call("construction_fraction", "building:1")))
	# The same payload straight into the live colony: the interact tile answers,
	# which is what the research command and the dispatcher both consult.
	var live: Object = _colony()
	_check("legacy_into_live_colony", bool(live.call("deserialize", legacy)),
		str(live.get("last_error")))
	_check("legacy_live_bench_complete",
		str(_controller.call("building_state_of", "building:1")) == "complete",
		str(_controller.call("building_state_of", "building:1")))
	_check("legacy_live_bench_answers_at_its_interact_tile",
		str(live.call("building_working_at", BENCH_INTERACT)) == "building:1",
		str(live.call("building_working_at", BENCH_INTERACT)))


## The whole phase in one line: a pile on the ground becomes a wall nobody can
## walk through, with nobody stepping in to help.
func _run_chain_checks() -> void:
	_clear_slot(CHAIN_SLOT)
	_check("chain_world_started", bool(_controller.call("start_new_world", CHAIN_SLOT)), "fresh world")
	await _wait_frames(24)
	_prepare_carrier()
	_controller.call("choose_building", BuildingTypesScript.TYPE_WOOD_WALL)
	var placed: Dictionary = _controller.call("place_blueprint_at", CHAIN_SITE)
	var site: String = str(placed.get("id", ""))
	_controller.call("toggle_architect")
	_check("chain_blueprint_placed", bool(placed.get("ok", false)), str(placed))
	var seeded: Dictionary = await _seed_pile(CHAIN_PILE, CHAIN_SEED)
	_check("chain_pile_seeded", bool(seeded.get("ok", false)), str(seeded))

	var built: bool = await _wait_until(func() -> bool:
		return bool(_controller.call("is_building_complete", site)), 6000)
	_check("chain_wall_built_end_to_end", built,
		"status=%s fraction=%.3f" % [_status(site), _fraction(site)])
	var ground: int = maxi(int(_controller.call("ground_item_count", CHAIN_PILE,
		ItemTypesScript.ID_WOOD_LOG)), 0)
	var carried: int = int(_colony().call("carried_count", CARRIER))
	var delivered: int = int((_controller.call("building_delivered_materials", site) as Dictionary)
		.get(ItemTypesScript.ID_WOOD_LOG, 0))
	_check("chain_conserved", ground + carried + delivered == CHAIN_SEED,
		"ground=%d carried=%d delivered=%d expected=%d" % [ground, carried, delivered, CHAIN_SEED])
	_check("chain_wall_now_blocks",
		bool(_colony().call("blocks_movement_at", CHAIN_SITE)), "blocks_movement_at")


# ------------------------------------------------------------------- helpers

var _wall: String = ""
var _pause_site: String = ""
var _door: String = ""
var _bench: String = ""


func _colony() -> Object:
	return _controller.call("colony_object")


func _status(building_id: String) -> String:
	return str(_controller.call("building_construction_status", building_id))


func _builder(building_id: String) -> String:
	for entry_v in (_controller.call("construction_report") as Array):
		var entry: Dictionary = entry_v as Dictionary
		if str(entry.get("id", "")) == building_id:
			return str(entry.get("builder", ""))
	return ""


func _fraction(building_id: String) -> float:
	return float(_controller.call("building_construction_fraction", building_id))


## A colonist that only builds. Everything else is off, so a passing test cannot
## be explained by mining or hauling happening to deliver the bill.
func _prepare_builder() -> void:
	_controller.call("set_colonist_work_period", 0, WORK_PERIOD)
	_controller.call("select_colonist", 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_MINING, 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_RESEARCH, 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_CHOPPING, 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_HAULING, 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_CONSTRUCTION, 1)


## Both jobs on: the chain test is about the hand-off between hauling and
## building, so it needs one colonist who can do either.
func _prepare_carrier() -> void:
	_prepare_builder()
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_HAULING, 1)


## Hand the site its bill directly. Hauling from a pile is B's job and is proven
## there; here the interesting question is what happens after the logs arrive.
func _supply(building_id: String, item_type_id: String, count: int) -> Dictionary:
	return _colony().call("deliver_material", building_id, item_type_id, count)


func _seed_pile(tile: Vector2i, count: int) -> Dictionary:
	var result: Dictionary = {}
	for attempt in 60:
		result = _controller.call("debug_add_ground_items", tile,
			ItemTypesScript.ID_WOOD_LOG, count) as Dictionary
		if bool(result.get("ok", false)):
			return result
		await get_tree().process_frame
	return result


## A version 1 colony: no lifecycle fields anywhere, no cargo ledger, one
## research bench. This is exactly what a save from before MVP-03-A looks like.
func _legacy_payload() -> Dictionary:
	var colony: Object = ColonyStateScript.new()
	colony.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH_SITE)
	var payload: Dictionary = colony.call("serialize")
	payload["schema_version"] = ColonyStateScript.LEGACY_SCHEMA_VERSION
	payload.erase("cargo")
	# A pre-MVP-04A save has no food ledger; keeping the field would smuggle a
	# schema 4 key into a schema 3 payload. The same holds for the MVP-04B energy
	# ledger, which only exists from schema 5 on.
	payload.erase("food")
	payload.erase("energy")
	# MVP-05A storage is schema 6; a v1 file must not carry the field.
	payload.erase("storage")
	# MVP-05B production is schema 7.
	payload.erase("production")
	payload.erase("health")
	payload.erase("scanner_states")
	payload.erase("frontier_threats")
	var buildings: Array = []
	for record_v in (payload["buildings"] as Array):
		var record: Dictionary = (record_v as Dictionary).duplicate(true)
		record.erase("state")
		record.erase("delivered")
		record.erase("progress")
		buildings.append(record)
	payload["buildings"] = buildings
	return payload


## Park the camera on the site and zoom until a 1x1 structure reads as a
## structure. Rendering only: nothing in the run depends on the view.
func _focus(tile: Vector2i) -> void:
	_controller.call("clear_architect_cursor")
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(tile))
	_controller.call("debug_set_camera_zoom", 5.0)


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
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed as Dictionary if parsed is Dictionary else {}


func _write_report(path: String) -> void:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(_report, "  "))
	f.close()


# ------------------------------------------------- cross-process save / load

## Leave a half-built site behind and quit. The other process checks that the
## seconds it already earned came back with it.
func _run_prepare() -> void:
	var slot: String = str(_controller.call("session_slot"))
	_clear_slot(slot)
	_check("prepare_world_started", bool(_controller.call("start_new_world", slot)), "fresh world")
	await _wait_frames(24)
	_prepare_builder()
	_controller.call("choose_building", BuildingTypesScript.TYPE_WOOD_WALL)
	var placed: Dictionary = _controller.call("place_blueprint_at", WALL_SITE)
	var site: String = str(placed.get("id", ""))
	_controller.call("toggle_architect")
	_check("prepare_blueprint_placed", bool(placed.get("ok", false)), str(placed))
	_supply(site, ItemTypesScript.ID_WOOD_LOG, WALL_BILL)
	var building: bool = await _wait_until(func() -> bool:
		return _fraction(site) > 0.4, 900)
	_check("prepare_progress_happened", building, "%.3f" % _fraction(site))
	# Stop the builder so the saved progress is stable between save and quit.
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_CONSTRUCTION, 0)
	await _wait_frames(4)
	_check("prepare_save_ok", bool(_controller.call("save_slot", slot)),
		str(_controller.call("last_save_error")))
	_report["expected"] = {
		"slot": slot,
		"site_id": site,
		"fraction": _fraction(site),
		"status": _status(site),
		"delivered": int((_controller.call("building_delivered_materials", site) as Dictionary)
			.get(ItemTypesScript.ID_WOOD_LOG, 0)),
	}
	_write_report(RESTART_REPORT_PATH + ".prepare")
	_report["ok"] = _all_checks_ok()
	_print_summary("MVP03C_BUILD_PREPARE")
	get_tree().quit(0 if bool(_report["ok"]) else 2)


func _run_verify() -> void:
	var autoload_result: Dictionary = _controller.get("session_autoload_result")
	_check("verify_autoload_ok", bool(autoload_result.get("ok", false)),
		str(autoload_result.get("error", "")))
	var expected: Dictionary = _read_report(RESTART_REPORT_PATH + ".prepare").get("expected", {})
	var site: String = str(expected.get("site_id", ""))
	var exp_fraction: float = float(expected.get("fraction", -1.0))
	_check("verify_expected_available", site != "",
		"site=%s fraction=%.4f status=%s" % [site, exp_fraction, str(expected.get("status", ""))])
	_check("verify_site_still_a_blueprint",
		str(_controller.call("building_state_of", site)) == "blueprint",
		str(_controller.call("building_state_of", site)))
	_check("verify_progress_restored", absf(_fraction(site) - exp_fraction) < 0.0001,
		"%.4f vs %.4f" % [_fraction(site), exp_fraction])
	_check("verify_status_restored", _status(site) == "paused", _status(site))
	_check("verify_bill_restored",
		int((_controller.call("building_delivered_materials", site) as Dictionary)
			.get(ItemTypesScript.ID_WOOD_LOG, 0)) == int(expected.get("delivered", -1)),
		str(_controller.call("building_delivered_materials", site)))
	_check("verify_not_finished_while_away",
		not bool(_controller.call("is_building_complete", site)),
		"a save is not a construction crew")

	_report["ok"] = _all_checks_ok()
	_write_report(RESTART_REPORT_PATH + ".verify")
	_print_summary("MVP03C_BUILD_VERIFY")
	get_tree().quit(0 if bool(_report["ok"]) else 2)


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
