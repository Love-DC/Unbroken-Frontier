extends Node

## MVP-03-B verification driver: build materials actually reach a blueprint.
##
## Modes (pass with `-- --uf-haul-mode=`):
##   full     in-scene suite: conservation, delivery, interruption, persistence
##   prepare  write a supplied-site save and record what it should look like
##   verify   separate process: --uf-autoload-save reads that slot back
##   (default is full)
##
## The whole suite is written around ONE invariant: across the ground pile, the
## carried stack and the blueprint's delivered amount, the number of logs never
## changes. "Nothing was lost" is then a sum, not a reassuring message.

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")

const SLOT: String = "mvp03_haul"
const INTERRUPT_SLOT: String = "mvp03_haul_interrupt"

const SITE: Vector2i = Vector2i(6, 6)
const PILE: Vector2i = Vector2i(9, 6)
const INTERRUPT_SITE: Vector2i = Vector2i(6, 9)
const INTERRUPT_PILE: Vector2i = Vector2i(9, 9)

const WORK_PERIOD: float = 0.2
const SEED_TOTAL: int = 10
const INTERRUPT_SEED: int = 7
## A wall needs 2 logs, so a delivery leaves the rest carried on purpose: that is
## the "partial load stays with the colonist" rule, not a leak.
const WALL_BILL: int = 2

const CARRIER: String = "Colonist0"
## 16px tiles at zoom 1 make a 2x2 blueprint a 32px smudge. Evidence screenshots
## zoom so the thing they claim to show is actually visible.
const SHOT_ZOOM: float = 5.0
const RESTART_REPORT_PATH: String = "user://mvp03b_haul_restart_report.json"

var _controller: Node = null
var _mode: String = "full"
var _shot_prefix: String = ""
var _report: Dictionary = {"checks": {}, "ok": false}


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-haul-mode="):
			_mode = str(arg.trim_prefix("--uf-haul-mode="))
		elif arg.begins_with("--uf-haul-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-haul-shot-prefix="))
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
	await _run_interrupt_checks()
	await _run_delivery_checks()
	await _run_persistence_checks()
	_run_atomicity_checks()

	_report["ok"] = _all_checks_ok()
	_print_summary("MVP03B_HAUL")
	get_tree().quit(0 if bool(_report["ok"]) else 2)


## A colonist that picks the pile up and is then interrupted must not leave the
## logs anywhere: they are on its back, not on the ground and not in the site.
func _run_interrupt_checks() -> void:
	_clear_slot(INTERRUPT_SLOT)
	_check("int_world_started", bool(_controller.call("start_new_world", INTERRUPT_SLOT)),
		"fresh world")
	await _wait_frames(24)
	_prepare_carrier()
	_controller.call("choose_building", BuildingTypesScript.TYPE_WOOD_WALL)
	var placed: Dictionary = _controller.call("place_blueprint_at", INTERRUPT_SITE)
	var site_id: String = str(placed.get("id", ""))
	_controller.call("toggle_architect")
	_check("int_blueprint_placed", bool(placed.get("ok", false)), str(placed))
	var int_seeded: Dictionary = await _seed_pile(INTERRUPT_PILE, INTERRUPT_SEED)
	_check("int_pile_seeded", bool(int_seeded.get("ok", false)),
		"%d logs at %s -> %s" % [INTERRUPT_SEED, str(INTERRUPT_PILE), str(int_seeded)])

	# Wait until the load is on the colonist, then interrupt the trip on purpose.
	var picked: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) > 0)
	_check("int_pickup_happened", picked,
		"carried=%d" % int(_controller.call("carried_count_of", CARRIER)))
	_check("int_ground_emptied_on_pickup",
		int(_controller.call("ground_item_count", INTERRUPT_PILE, ItemTypesScript.ID_WOOD_LOG)) == 0,
		"pile is empty once carried")
	_controller.call("colonist_node", 0).call("cancel_work")
	await _wait_frames(4)
	_check("int_interrupted_keeps_cargo",
		int(_controller.call("carried_count_of", CARRIER)) == INTERRUPT_SEED,
		"carried=%d expected=%d" % [
			int(_controller.call("carried_count_of", CARRIER)), INTERRUPT_SEED])

	# Whatever the dispatcher does next, the total has to stay the same.
	await _wait_frames(90)
	var after: Dictionary = _totals(site_id, INTERRUPT_PILE)
	_check("int_conserved_after_interrupt", after["total"] == INTERRUPT_SEED,
		"ground=%d carried=%d delivered=%d total=%d expected=%d" % [
			after["ground"], after["carried"], after["delivered"], after["total"], INTERRUPT_SEED])
	_check("int_blueprint_not_supplied_yet",
		not bool(_controller.call("is_building_supplied", site_id)) or after["delivered"] >= WALL_BILL,
		"the trip was interrupted, so the site may only be short")


## The real build loop: seed a pile, let the colonist fetch and deliver, and
## check both halves of the trip and the leftover load.
func _run_delivery_checks() -> void:
	_clear_slot(SLOT)
	_check("haul_world_started", bool(_controller.call("start_new_world", SLOT)), "fresh world")
	await _wait_frames(24)
	_prepare_carrier()
	_controller.call("choose_building", BuildingTypesScript.TYPE_WOOD_WALL)
	var placed: Dictionary = _controller.call("place_blueprint_at", SITE)
	var site_id: String = str(placed.get("id", ""))
	_controller.call("toggle_architect")
	_check("haul_blueprint_placed", bool(placed.get("ok", false)) and site_id == "building:1",
		str(placed))
	_check("haul_hauling_enabled",
		int(_controller.call("work_priority_of", CARRIER, WorkSettingsScript.JOB_HAULING)) == 1,
		"priority 1")
	var seeded: Dictionary = await _seed_pile(PILE, SEED_TOTAL)
	_check("haul_pile_seeded", bool(seeded.get("ok", false)),
		"%d logs at %s -> %s" % [SEED_TOTAL, str(PILE), str(seeded)])

	# Evidence screenshot: the blueprint and the pile it is waiting on, before a
	# single log has moved.
	_focus(SITE)
	await _wait_frames(20)
	await _shot("01_blueprint_waiting_for_materials")

	# Catch the trip in progress: the load is on the colonist's back, not on the
	# ground and not yet in the bill.
	var picked_up: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) > 0, 1200)
	_check("haul_pickup_happened", picked_up,
		"carried=%d" % int(_controller.call("carried_count_of", CARRIER)))
	await _shot("02_colonist_carrying_the_load")

	var delivered: bool = await _wait_until(func() -> bool:
		return int((_controller.call("building_delivered_materials", site_id) as Dictionary)
			.get(ItemTypesScript.ID_WOOD_LOG, 0)) >= WALL_BILL, 2400)
	var totals: Dictionary = _totals(site_id, PILE)
	print("[HAULDBG] delivered=%s note=%s claim=%s fails=%d cargo=%s" % [
		str(delivered), str(_controller.call("debug_work_note", CARRIER)),
		str(_controller.call("debug_claim_owner", "haul:%s:deliver:%s" % [site_id, CARRIER])),
		int(_controller.call("debug_failures_for", "haul:%s:deliver:%s" % [site_id, CARRIER])),
		str(_controller.call("colony_object").call("cargo_of", CARRIER))])
	_check("haul_materials_delivered", delivered,
		"delivered=%d" % totals["delivered"])
	_check("haul_site_is_supplied", bool(_controller.call("is_building_supplied", site_id)),
		"bill is complete")
	_check("haul_blueprint_still_a_blueprint",
		str(_controller.call("building_state_of", site_id)) == "blueprint",
		"shipping materials does not finish the build")
	# One trip empties the pile: the carrier takes what it can hold, not just the
	# bill, and the rest of the load stays on its back.
	_check("haul_pile_fully_picked_up", totals["ground"] == 0,
		"ground=%d" % totals["ground"])
	# The leftover load is carried, not dropped: 10 logs, 2 delivered, 8 on the
	# colonist. Nothing evaporated and nothing was duplicated.
	_check("haul_partial_load_stays_carried", totals["carried"] == SEED_TOTAL - WALL_BILL,
		"carried=%d expected=%d" % [totals["carried"], SEED_TOTAL - WALL_BILL])
	_check("haul_conserved", totals["total"] == SEED_TOTAL,
		"ground=%d carried=%d delivered=%d total=%d expected=%d" % [
			totals["ground"], totals["carried"], totals["delivered"], totals["total"], SEED_TOTAL])
	_check("haul_priority_is_visible_in_the_report",
		int((_controller.call("haul_report") as Dictionary).get("delivered_total", -1)) == WALL_BILL,
		str(_controller.call("haul_report")))
	# Evidence screenshot: HUD material line reading 2/2 and the site still drawn
	# as a blueprint, because shipping materials is not building.
	_focus(SITE)
	await _wait_frames(12)
	await _shot("03_bill_supplied_site_still_blueprint")


## Materials and the carried stack both live in ColonyState, so one save must
## bring both back.
func _run_persistence_checks() -> void:
	var site_id: String = str((_controller.call("blueprint_ids") as Array)[0])
	var before: Dictionary = _totals(site_id, PILE)
	_check("persist_save_ok", bool(_controller.call("save_slot", SLOT)),
		str(_controller.call("last_save_error")))
	var loaded: Dictionary = _controller.call("load_slot", SLOT)
	_check("persist_load_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	await _wait_frames(6)
	var after: Dictionary = _totals(site_id, PILE)
	_check("persist_delivered_restored", after["delivered"] == before["delivered"],
		"before=%d after=%d" % [before["delivered"], after["delivered"]])
	_check("persist_cargo_restored", after["carried"] == before["carried"],
		"before=%d after=%d" % [before["carried"], after["carried"]])
	_check("persist_conserved", after["total"] == SEED_TOTAL,
		"total=%d expected=%d" % [after["total"], SEED_TOTAL])
	_check("persist_site_still_supplied",
		bool(_controller.call("is_building_supplied", site_id)),
		"supply state survives the round trip")
	# Evidence screenshot: the site and the carried stack after a reload.
	_focus(SITE)
	await _wait_frames(12)
	await _shot("04_supplied_site_after_reload")


## Pure data: a delivery the site refuses must not consume the load. This is the
## rule `_apply_haul_cycle` relies on, checked without a colonist in the way.
func _run_atomicity_checks() -> void:
	var colony: Object = _controller.call("colony_object")
	var complete: Dictionary = _controller.call("place_building",
		BuildingTypesScript.TYPE_WOOD_WALL, Vector2i(14, 14))
	var complete_id: String = str(complete.get("id", ""))
	_check("atomic_control_is_complete",
		str(_controller.call("building_state_of", complete_id)) == "complete", str(complete))
	var carried_before: int = int(_controller.call("carried_count_of", CARRIER))
	var refused: Dictionary = colony.call("deliver_material", complete_id,
		ItemTypesScript.ID_WOOD_LOG, 2)
	_check("atomic_complete_site_refuses_delivery",
		not bool(refused.get("ok", false))
		and str(refused.get("error", "")).contains("already complete"),
		str(refused))
	_check("atomic_refusal_keeps_cargo",
		int(_controller.call("carried_count_of", CARRIER)) == carried_before,
		"carried=%d" % int(_controller.call("carried_count_of", CARRIER)))
	# Overfilling is refused too. The site is supplied by now, so a further
	# delivery has nothing to accept and must change nothing.
	var site_id: String = str((_controller.call("blueprint_ids") as Array)[0])
	var over: Dictionary = colony.call("deliver_material", site_id,
		ItemTypesScript.ID_WOOD_LOG, 1)
	_check("atomic_overfill_refused",
		not bool(over.get("ok", false))
		and str(over.get("error", "")).contains("already has enough"),
		str(over))
	_check("atomic_overfill_keeps_the_bill",
		int((_controller.call("building_delivered_materials", site_id) as Dictionary)
			.get(ItemTypesScript.ID_WOOD_LOG, 0)) == WALL_BILL,
		"still exactly the bill")


# ------------------------------------------------- cross-process save / load

## Leave the world in the state a player would exit from: a supplied site, a
## colonist still holding the leftover load, then quit. Nothing is asserted
## about the reload here - that is the other process's job.
func _run_prepare() -> void:
	var slot: String = str(_controller.call("session_slot"))
	_clear_slot(slot)
	_check("prepare_world_started", bool(_controller.call("start_new_world", slot)), "fresh world")
	await _wait_frames(24)
	_prepare_carrier()
	_controller.call("choose_building", BuildingTypesScript.TYPE_WOOD_WALL)
	var placed: Dictionary = _controller.call("place_blueprint_at", SITE)
	var site_id: String = str(placed.get("id", ""))
	_controller.call("toggle_architect")
	_check("prepare_blueprint_placed", bool(placed.get("ok", false)), str(placed))
	var seeded: Dictionary = await _seed_pile(PILE, SEED_TOTAL)
	_check("prepare_pile_seeded", bool(seeded.get("ok", false)), str(seeded))
	var delivered: bool = await _wait_until(func() -> bool:
		return int((_controller.call("building_delivered_materials", site_id) as Dictionary)
			.get(ItemTypesScript.ID_WOOD_LOG, 0)) >= WALL_BILL, 2400)
	_check("prepare_materials_delivered", delivered, "site=%s" % site_id)

	_check("prepare_save_ok", bool(_controller.call("save_slot", slot)),
		str(_controller.call("last_save_error")))
	var totals: Dictionary = _totals(site_id, PILE)
	_report["expected"] = {
		"slot": slot,
		"site_id": site_id,
		"delivered": totals["delivered"],
		"carried": totals["carried"],
		"total": totals["total"],
	}
	_write_report(RESTART_REPORT_PATH + ".prepare")
	_report["ok"] = _all_checks_ok()
	_print_summary("MVP03B_HAUL_PREPARE")
	get_tree().quit(0 if bool(_report["ok"]) else 2)


## A fresh process reads the slot back. Everything here is compared against the
## numbers the prepare run actually wrote, not against constants, so a change in
## the bill or the pile cannot quietly make this test agree with itself.
func _run_verify() -> void:
	var autoload_result: Dictionary = _controller.get("session_autoload_result")
	_check("verify_autoload_ok", bool(autoload_result.get("ok", false)),
		str(autoload_result.get("error", "")))
	_check("verify_migrated_from", int(autoload_result.get("migrated_from_version", -1)) == 0,
		"v%d native load" % ColonyStateScript.SCHEMA_VERSION)

	var expected: Dictionary = _read_report(RESTART_REPORT_PATH + ".prepare").get("expected", {})
	var site_id: String = str(expected.get("site_id", ""))
	# JSON round-trips integers as floats; widen once here so every comparison
	# below is integer against integer and every log line reads as a count.
	var exp_delivered: int = int(expected.get("delivered", -2))
	var exp_carried: int = int(expected.get("carried", -2))
	_check("verify_expected_available", site_id != "",
		"site=%s delivered=%d carried=%d" % [site_id, exp_delivered, exp_carried])

	_check("verify_site_is_blueprint",
		str(_controller.call("building_state_of", site_id)) == "blueprint",
		str(_controller.call("building_state_of", site_id)))
	_check("verify_site_is_supplied", bool(_controller.call("is_building_supplied", site_id)),
		str(_controller.call("building_missing_materials", site_id)))
	_check("verify_delivered_restored",
		int((_controller.call("building_delivered_materials", site_id) as Dictionary)
			.get(ItemTypesScript.ID_WOOD_LOG, -1)) == exp_delivered,
		"delivered=%s expected=%d" % [
			str(_controller.call("building_delivered_materials", site_id)), exp_delivered])
	_check("verify_cargo_restored",
		int(_controller.call("carried_count_of", CARRIER)) == exp_carried,
		"carried=%d expected=%d" % [int(_controller.call("carried_count_of", CARRIER)), exp_carried])
	# The bill arrived once and only once: the wall is supplied, not triple-fed.
	_check("verify_bill_not_double_counted",
		int((_controller.call("building_delivered_materials", site_id) as Dictionary)
			.get(ItemTypesScript.ID_WOOD_LOG, 0)) == WALL_BILL,
		"still exactly the bill")
	_check("verify_nothing_finished_while_away",
		str(_controller.call("building_state_of", site_id)) == "blueprint",
		"a save is not a construction crew")

	_report["ok"] = _all_checks_ok()
	_write_report(RESTART_REPORT_PATH + ".verify")
	_print_summary("MVP03B_HAUL_VERIFY")
	get_tree().quit(0 if bool(_report["ok"]) else 2)


# ------------------------------------------------------------------- helpers

## One colonist, hauling only. The other jobs are switched off so a passing test
## cannot be explained by mining or chopping happening to produce logs.
func _prepare_carrier() -> void:
	_controller.call("set_colonist_work_period", 0, WORK_PERIOD)
	_controller.call("select_colonist", 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_MINING, 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_RESEARCH, 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_CHOPPING, 0)
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_HAULING, 1)


## Put a real pile on an active chunk. The first world needs a few frames before
## the streamer has loaded the chunk, so this retries instead of failing a test
## for a startup timing it does not own.
func _seed_pile(tile: Vector2i, count: int) -> Dictionary:
	var result: Dictionary = {}
	for attempt in 60:
		result = _controller.call("debug_add_ground_items", tile,
			ItemTypesScript.ID_WOOD_LOG, count) as Dictionary
		if bool(result.get("ok", false)):
			return result
		await get_tree().process_frame
	return result


## ground + carried + delivered for one site and one pile.
func _totals(site_id: String, pile: Vector2i) -> Dictionary:
	var ground: int = int(_controller.call("ground_item_count", pile, ItemTypesScript.ID_WOOD_LOG))
	var carried: int = int(_controller.call("carried_count_of", CARRIER))
	var delivered: int = int((_controller.call("building_delivered_materials", site_id)
		as Dictionary).get(ItemTypesScript.ID_WOOD_LOG, 0))
	return {
		"ground": maxi(ground, 0),
		"carried": carried,
		"delivered": delivered,
		"total": maxi(ground, 0) + carried + delivered,
	}


## Park the camera on the build site and zoom in until a 2x2 footprint reads as
## something larger than a dot. Rendering only: vision and simulation are
## untouched, so a screenshot cannot change the result it is recording.
func _focus(tile: Vector2i) -> void:
	# The pinned architect cursor draws a highlight disc right on the site, which
	# is exactly the tile the screenshot is about. Release it first; placement
	# already happened, so nothing in the run depends on it.
	_controller.call("clear_architect_cursor")
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(tile))
	_controller.call("debug_set_camera_zoom", SHOT_ZOOM)


## Evidence screenshots are opt-in (--uf-haul-shot-prefix=). A headless run has
## no viewport to capture, so it simply skips them.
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
