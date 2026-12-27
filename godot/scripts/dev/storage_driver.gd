extends Node

## MVP-05A verification driver: local storage and physical hauling.
##
## Modes (pass after "--"):
##   full     deterministic headless suite (ledger, transfers, faults, saves)
##   prepare  build a stored world, save it, write expectations, quit
##   verify   fresh process: --uf-autoload-save=<slot> reads that slot back
##   gui      real windowed mouse/keyboard walkthrough with screenshots
##   retrieve-menu  focused mixed-stock menu regression
##
## The invariant is the sum across every authoritative owner:
##   ground + cargo + storage + building.delivered + explicitly consumed
## For this slice there is no consumption and no production output, so the
## first four terms must stay equal across every transfer.

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")

const SLOT: String = "mvp05a_storage"
const ALT_SLOT: String = "mvp05a_storage_alt"
const SITE: Vector2i = Vector2i(6, 6)
const PILE: Vector2i = Vector2i(9, 6)
const CARRIER: String = "Colonist0"
const SECOND: String = "Colonist1"
const SEED: int = 10
const WORK_PERIOD: float = 0.12
const SHOT_ZOOM: float = 5.0
const RESTART_REPORT_PATH: String = "user://mvp05a_storage_restart_report.json"

var _controller: Node = null
var _mode: String = "full"
var _shot_prefix: String = ""
var _requested_window: Vector2i = Vector2i.ZERO
var _report: Dictionary = {"checks": {}, "ok": false}
var _transform_checks: int = 0


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		var text: String = str(arg)
		if text.begins_with("--uf-storage-mode="):
			_mode = text.trim_prefix("--uf-storage-mode=")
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
		"gui":
			await _run_gui()
		"retrieve-menu":
			await _run_retrieve_menu_checks()
		"mixed-pickup":
			await _run_mixed_pickup()
			await _run_retargeted_pickup()
		_:
			await _run_full()
	# A chunk generation still queued on the WorkerThreadPool blocks engine
	# shutdown: quitting immediately after an autoload load hangs the process on
	# Windows. Drain the queue first (same rule the ground-item driver uses).
	await _wait_frames(60)
	_report["ok"] = _all_checks_ok()
	var code: int = RegressionResultScript.finish(
		(_report["checks"] as Dictionary).size(), _passed_count(),
		(_report["checks"] as Dictionary).size() - _passed_count(), bool(_report["ok"]))
	get_tree().quit(code)


# ------------------------------------------------------------------ headless

func _run_full() -> void:
	_run_config_and_ledger_checks()
	await _run_inbound_checks()
	await _run_mixed_pickup()
	await _run_retargeted_pickup()
	await _run_capacity_checks()
	await _run_fault_checks()
	await _run_retrieval_checks()
	await _run_retrieve_menu_checks()
	await _run_invalidation_checks()
	await _run_persistence_checks()
	await _run_chunk_and_slot_checks()
	await _run_blueprint_separation_checks()


## Pure data: the central prototype configuration and the strict ledger rules.
func _run_config_and_ledger_checks() -> void:
	_check("type_is_placeable", BuildingTypesScript.is_placeable(BuildingTypesScript.TYPE_WOOD_STORAGE))
	_check("type_is_storage", BuildingTypesScript.is_storage_type(BuildingTypesScript.TYPE_WOOD_STORAGE))
	# MVP-05B extends the accepted set with the workshop's output; the capacity
	# number itself is unchanged.
	_check("accepted_set_is_log_and_plank",
		BuildingTypesScript.storage_accepted_items(BuildingTypesScript.TYPE_WOOD_STORAGE)
			== [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK])
	_check("capacity_counts_units",
		BuildingTypesScript.storage_capacity(BuildingTypesScript.TYPE_WOOD_STORAGE) >= 60
		and BuildingTypesScript.storage_capacity(BuildingTypesScript.TYPE_WOOD_STORAGE) <= 255)
	_check("storehouse_is_placeable_storage",
		BuildingTypesScript.is_placeable(BuildingTypesScript.TYPE_WOOD_STOREHOUSE)
		and BuildingTypesScript.is_storage_type(BuildingTypesScript.TYPE_WOOD_STOREHOUSE))
	_check("storehouse_capacity_is_better_per_tile",
		BuildingTypesScript.footprint(BuildingTypesScript.TYPE_WOOD_STOREHOUSE) == Vector2i(2, 1)
		and BuildingTypesScript.storage_capacity(BuildingTypesScript.TYPE_WOOD_STOREHOUSE) == 200
		and BuildingTypesScript.storage_capacity(BuildingTypesScript.TYPE_WOOD_STOREHOUSE) / 2
			> BuildingTypesScript.storage_capacity(BuildingTypesScript.TYPE_WOOD_STORAGE))
	_check("storehouse_bill_is_four_planks",
		int(BuildingTypesScript.build_materials(BuildingTypesScript.TYPE_WOOD_STOREHOUSE)
			.get(ItemTypesScript.ID_WOOD_PLANK, 0)) == 4)
	_check("storehouse_accepts_logs_and_planks",
		BuildingTypesScript.storage_accepted_items(BuildingTypesScript.TYPE_WOOD_STOREHOUSE)
			== [ItemTypesScript.ID_WOOD_LOG, ItemTypesScript.ID_WOOD_PLANK])
	var storehouse_colony: Object = ColonyStateScript.new()
	var storehouse_placed: Dictionary = storehouse_colony.call("place_building",
		BuildingTypesScript.TYPE_WOOD_STOREHOUSE, SITE + Vector2i(4, 0))
	var storehouse_id: String = str(storehouse_placed.get("id", ""))
	_check("storehouse_ledger_created",
		bool(storehouse_placed.get("ok", false))
		and bool(storehouse_colony.call("is_storage_building", storehouse_id)))
	var storehouse_stocked: Dictionary = storehouse_colony.call("add_storage",
		storehouse_id, ItemTypesScript.ID_WOOD_PLANK, 3)
	_check("storehouse_accepts_planks",
		bool(storehouse_stocked.get("ok", false))
		and int(storehouse_colony.call("storage_total", storehouse_id, ItemTypesScript.ID_WOOD_PLANK)) == 3)
	var storehouse_filled: Dictionary = storehouse_colony.call("add_storage",
		storehouse_id, ItemTypesScript.ID_WOOD_LOG, 999)
	_check("storehouse_clamps_at_200_units",
		bool(storehouse_filled.get("ok", false))
		and int(storehouse_filled.get("accepted", 0)) == 197
		and int(storehouse_colony.call("storage_total", storehouse_id)) == 200)
	var storehouse_payload: Dictionary = storehouse_colony.call("serialize")
	var storehouse_probe: Object = ColonyStateScript.new()
	_check("storehouse_uses_existing_save_schema",
		bool(storehouse_probe.call("deserialize", storehouse_payload)),
		str(storehouse_probe.get("last_error")))
	_check("storehouse_plank_inventory_roundtrips",
		int(storehouse_probe.call("storage_total", storehouse_id, ItemTypesScript.ID_WOOD_PLANK)) == 3
		and int(storehouse_probe.call("storage_capacity", storehouse_id)) == 200)

	var colony: Object = ColonyStateScript.new()
	var placed: Dictionary = colony.call("place_building",
		BuildingTypesScript.TYPE_WOOD_STORAGE, SITE)
	var id: String = str(placed.get("id", ""))
	_check("ledger_placed", bool(placed.get("ok", false)) and id == "building:1", str(placed))
	_check("ledger_empty_by_default",
		int(colony.call("storage_total", id)) == 0
		and int(colony.call("storage_capacity", id)) > 0)
	_check("ledger_rejects_unknown_item",
		not bool((colony.call("add_storage", id, ItemTypesScript.ID_IRON_ORE, 1) as Dictionary).get("ok", false)))
	_check("ledger_rejects_zero",
		not bool((colony.call("add_storage", id, ItemTypesScript.ID_WOOD_LOG, 0) as Dictionary).get("ok", false)))
	_check("ledger_rejects_negative",
		not bool((colony.call("add_storage", id, ItemTypesScript.ID_WOOD_LOG, -1) as Dictionary).get("ok", false)))
	_check("ledger_rejects_unknown_building",
		not bool((colony.call("add_storage", "building:99", ItemTypesScript.ID_WOOD_LOG, 1) as Dictionary).get("ok", false)))
	var accepted: Dictionary = colony.call("add_storage", id, ItemTypesScript.ID_WOOD_LOG, 7)
	_check("ledger_accepts_wood", bool(accepted.get("ok", false)) and int(accepted.get("accepted", 0)) == 7)
	_check("ledger_reports_capacity",
		int(colony.call("storage_remaining", id))
			== BuildingTypesScript.storage_capacity(BuildingTypesScript.TYPE_WOOD_STORAGE) - 7)
	var over: Dictionary = colony.call("add_storage", id, ItemTypesScript.ID_WOOD_LOG, 999)
	_check("ledger_clamps_to_capacity",
		bool(over.get("ok", false)) and int(over.get("accepted", 0)) == 73
		and int(colony.call("storage_total", id)) == 80, str(over))
	var empty: Dictionary = colony.call("remove_storage", id, ItemTypesScript.ID_WOOD_LOG, 80)
	_check("ledger_removes_all", bool(empty.get("ok", false)) and int(empty.get("removed", 0)) == 80)
	_check("ledger_removal_refuses_overdraw",
		not bool((colony.call("remove_storage", id, ItemTypesScript.ID_WOOD_LOG, 1) as Dictionary).get("ok", false)))
	_check("stocked_storage_cannot_be_demolished",
		bool((colony.call("add_storage", id, ItemTypesScript.ID_WOOD_LOG, 3) as Dictionary).get("ok", false))
		and not bool(colony.call("remove_building", id)))

	# Strict load validation: unknown owners, duplicate owners, bad counts and
	# a smuggled pre-v6 field are all corruption rather than a silent reset.
	var payload: Dictionary = colony.call("serialize")
	var probe: Object = ColonyStateScript.new()
	_check("v6_roundtrip", bool(probe.call("deserialize", payload)), str(probe.get("last_error")))
	# The accepted-item gate must not disturb a legitimate wood.log row.
	_check("v6_roundtrip_keeps_wood",
		int(probe.call("storage_total", id, ItemTypesScript.ID_WOOD_LOG)) == 3,
		"stored=%d" % int(probe.call("storage_total", id)))
	var unknown: Dictionary = payload.duplicate(true)
	((unknown["storage"] as Dictionary)["entries"] as Array)[0][0] = "building:404"
	var p1: Object = ColonyStateScript.new()
	_check("unknown_building_owner_rejected",
		not bool(p1.call("deserialize", unknown)) and str(p1.get("last_error")).contains("unknown building"))
	var bad_count: Dictionary = payload.duplicate(true)
	var bad_items: Array = (((bad_count["storage"] as Dictionary)["entries"] as Array)[0] as Array)[1] as Array
	bad_items[0][1] = -1
	var p2: Object = ColonyStateScript.new()
	_check("negative_count_rejected", not bool(p2.call("deserialize", bad_count)))
	var duplicate: Dictionary = payload.duplicate(true)
	var entries: Array = (duplicate["storage"] as Dictionary)["entries"] as Array
	entries.append((entries[0] as Array).duplicate(true))
	var p3: Object = ColonyStateScript.new()
	_check("duplicate_owner_rejected", not bool(p3.call("deserialize", duplicate)))
	# A globally valid id that the container does not accept is corruption too:
	# add_storage() refuses it at runtime and can_remove_storage() would then
	# refuse to hand it back, so such a row could never come from normal play.
	for item_id in [ItemTypesScript.ID_IRON_ORE, ItemTypesScript.ID_FOOD_BERRY]:
		var unaccepted: Dictionary = payload.duplicate(true)
		var unaccepted_rows: Array = (((unaccepted["storage"] as Dictionary)["entries"] as Array)[0] as Array)[1] as Array
		unaccepted_rows[0][0] = str(item_id)
		var p_unaccepted: Object = ColonyStateScript.new()
		_check("unaccepted_%s_rejected" % str(item_id).replace(".", "_"),
			not bool(p_unaccepted.call("deserialize", unaccepted))
			and str(p_unaccepted.get("last_error")).contains("does not accept"),
			str(p_unaccepted.get("last_error")))
	# A rejected decode must not half-apply: an instance that already holds a
	# valid colony comes out of the failed load byte-identical.
	var polluted: Object = ColonyStateScript.new()
	_check("pollution_probe_seeded", bool(polluted.call("deserialize", payload)), str(polluted.get("last_error")))
	var before_text: String = var_to_str(polluted.call("serialize"))
	var polluted_bad: Dictionary = payload.duplicate(true)
	var polluted_rows: Array = (((polluted_bad["storage"] as Dictionary)["entries"] as Array)[0] as Array)[1] as Array
	polluted_rows[0][0] = ItemTypesScript.ID_IRON_ORE
	_check("pollution_decode_rejected", not bool(polluted.call("deserialize", polluted_bad)), str(polluted.get("last_error")))
	_check("pollution_state_unchanged",
		var_to_str(polluted.call("serialize")) == before_text
		and int(polluted.call("storage_total", id)) == 3,
		str(polluted.get("last_error")))
	var smuggled: Dictionary = payload.duplicate(true)
	smuggled["schema_version"] = 5
	var p4: Object = ColonyStateScript.new()
	_check("v5_with_storage_rejected", not bool(p4.call("deserialize", smuggled)))

	# A real v5 save migrates by adding empty storage and changing nothing else.
	var v5: Dictionary = payload.duplicate(true)
	v5["schema_version"] = 5
	v5.erase("storage")
	v5.erase("production")
	v5.erase("health")
	v5.erase("scanner_states")
	v5.erase("frontier_threats")
	var migrated: Object = ColonyStateScript.new()
	_check("v5_migrates", bool(migrated.call("deserialize", v5)), str(migrated.get("last_error")))
	_check("v5_migration_adds_empty_storage",
		migrated.call("storage_ids") == [id] and int(migrated.call("storage_total", id)) == 0)
	_check("v5_migration_keeps_other_state",
		int(migrated.call("storage_total", id)) == 0
		and int(migrated.get("next_building_id")) == int(colony.get("next_building_id"))
		and migrated.call("building_ids") == colony.call("building_ids"))


func _prepare_world(slot: String) -> bool:
	_clear_slot(slot)
	if not bool(_controller.call("start_new_world", slot)):
		return false
	await _wait_frames(24)
	for index in 2:
		_controller.call("set_colonist_work_period", index, WORK_PERIOD)
		_controller.call("set_work_priority", _colonist_id(index), WorkSettingsScript.JOB_MINING, 0)
		_controller.call("set_work_priority", _colonist_id(index), WorkSettingsScript.JOB_RESEARCH, 0)
		_controller.call("set_work_priority", _colonist_id(index), WorkSettingsScript.JOB_CHOPPING, 0)
		_controller.call("set_work_priority", _colonist_id(index), WorkSettingsScript.JOB_CONSTRUCTION, 0)
		_controller.call("set_work_priority", _colonist_id(index), WorkSettingsScript.JOB_HAULING, 1)
	_controller.call("select_colonist", 0)
	return true


func _place_storage() -> String:
	var placed: Dictionary = _controller.call("place_building",
		BuildingTypesScript.TYPE_WOOD_STORAGE, SITE)
	return str(placed.get("id", ""))


func _seed(tile: Vector2i, count: int, item: String = ItemTypesScript.ID_WOOD_LOG) -> Dictionary:
	var result: Dictionary = {}
	for attempt in 60:
		result = _controller.call("debug_add_ground_items", tile, item, count) as Dictionary
		if bool(result.get("ok", false)):
			return result
		await get_tree().process_frame
	return result


## Only blueprint deliveries are still physically owned wood. Once a building is
## complete its bill has been consumed by construction, so counting it again
## would inflate every total by the storage's own 4 logs. `consumed` is reported
## for transparency but is deliberately outside the conserved sum.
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


## Real dispatch: a colonist must physically pick up the pile and walk it into
## the completed storage. No direct cargo or storage write is used here.
func _run_inbound_checks() -> void:
	_check("inbound_world_started", await _prepare_world(SLOT), "fresh world")
	var id: String = _place_storage()
	_check("inbound_storage_placed", id == "building:1", id)
	var seeded: Dictionary = await _seed(PILE, SEED)
	_check("inbound_pile_seeded", bool(seeded.get("ok", false)), str(seeded))
	var picked: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) > 0, 2400)
	_check("inbound_pickup_happened", picked,
		"carried=%d" % int(_controller.call("carried_count_of", CARRIER)))
	var stored: bool = await _wait_until(func() -> bool:
		return int((_controller.call("colony_object") as Object).call("storage_total", id)) >= SEED, 2400)
	_check("inbound_deposit_happened", stored,
		"stored=%d" % int((_controller.call("colony_object") as Object).call("storage_total", id)))
	var totals: Dictionary = _totals()
	_check("inbound_conserved", int(totals["total"]) == SEED, JSON.stringify(totals))
	_check("inbound_ground_emptied", int(totals["ground"]) == 0, JSON.stringify(totals))
	_check("inbound_blueprint_ledger_untouched",
		int((_controller.call("haul_report") as Dictionary).get("delivered_total", -1)) == 0)
	var report: Dictionary = (_controller.call("storage_report") as Array)[0] as Dictionary
	_check("inbound_capacity_visible",
		int(report["stored"]) == SEED and int(report["capacity"]) > SEED
		and int(report["free"]) == int(report["capacity"]) - SEED, JSON.stringify(report))


## The ground source can contain both a meal and a larger pile of timber. A
## food-only store should get its own selected type; manual pickup still uses
## the largest group. Exercise real hauling rather than writing to the ledger.
func _run_mixed_pickup() -> void:
	if not await _prepare_world(SLOT):
		_check("mixed_pickup_world_started", false)
		return
	var meal := ItemTypesScript.ID_FOOD_MEAL
	var wood := ItemTypesScript.ID_WOOD_LOG
	var placed: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_WOOD_FOOD_BIN, SITE)
	var bin: String = str(placed.get("id", ""))
	var wood_seed: Dictionary = await _seed(PILE, 5, wood)
	var meal_seed: Dictionary = await _seed(PILE, 1, meal)
	var setup := not bin.is_empty() and bool(wood_seed.get("ok", false)) and bool(meal_seed.get("ok", false))
	_check("mixed_pickup_setup", setup)
	if not setup:
		return
	_check("mixed_manual_choice_still_prefers_larger_group",
		_controller.call("pickup_item_type_at", PILE) == wood)
	var colony: Object = _controller.call("colony_object")
	var arrived := await _wait_until(func() -> bool:
		return int(colony.call("storage_total", bin, meal)) == 1, 900)
	_check("mixed_food_haul_deposits_its_selected_type", arrived,
		str({"meal": _totals(meal), "wood": _totals(wood)}))
	_check("mixed_food_haul_never_takes_unselected_timber",
		_ground_total(wood) == 5 and int(colony.call("cargo_total", wood)) == 0)
	_check("mixed_food_haul_conserves_both_items",
		int(_totals(wood).total) == 5 and int(_totals(meal).total) == 1)


## If the planned meal is gone by arrival, another type on that tile is not
## a fallback. A new source should still be eligible for the same food bin.
func _run_retargeted_pickup() -> void:
	if not await _prepare_world(ALT_SLOT):
		_check("retargeted_pickup_world_started", false)
		return
	var meal := ItemTypesScript.ID_FOOD_MEAL
	var wood := ItemTypesScript.ID_WOOD_LOG
	var placed: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_WOOD_FOOD_BIN, SITE)
	var bin: String = str(placed.get("id", ""))
	var key := "haulstore:%s:pickup:%s" % [bin, meal]
	var wood_seed: Dictionary = await _seed(PILE, 5, wood)
	var meal_seed: Dictionary = await _seed(PILE, 1, meal)
	var setup := not bin.is_empty() and bool(wood_seed.get("ok", false)) and bool(meal_seed.get("ok", false))
	_check("retargeted_pickup_setup", setup)
	if not setup:
		return
	var claim := func() -> String: return str(_controller.call("debug_claim_owner", key))
	var claimed := await _wait_until(func() -> bool: return not claim.call().is_empty(), 180)
	_check("retargeted_pickup_real_reservation", claimed)
	if not claimed:
		return
	var removed: Dictionary = _controller.call("debug_remove_ground_items", PILE, meal, 1)
	_check("retargeted_pickup_original_source_removed", bool(removed.get("ok", false)))
	var released := await _wait_until(func() -> bool: return claim.call().is_empty(), 260)
	var colony: Object = _controller.call("colony_object")
	_check("retargeted_pickup_does_not_take_other_type_or_blacklist_order",
		released and _ground_total(wood) == 5 and int(colony.call("cargo_total", wood)) == 0
		and int(_controller.call("debug_failures_for", key)) == 0)
	var new_source: Dictionary = await _seed(PILE + Vector2i(-1, 0), 1, meal)
	var stored := await _wait_until(func() -> bool:
		return int(colony.call("storage_total", bin, meal)) == 1, 420)
	_check("retargeted_pickup_can_use_new_source_without_reset",
		bool(new_source.get("ok", false)) and stored and int(_totals(meal).total) == 1)


## Commit-time revalidation: capacity is shared, never reserved. The second
## carrier keeps the unaccepted amount instead of losing it.
func _run_capacity_checks() -> void:
	_check("capacity_world_started", await _prepare_world(SLOT), "fresh world")
	var id: String = _place_storage()
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", id, ItemTypesScript.ID_WOOD_LOG, 70)
	colony.call("add_cargo", CARRIER, ItemTypesScript.ID_WOOD_LOG, 60)
	var node: Object = _controller.call("colonist_node", 0)
	node.set("global_position", ExplorationScript.tile_center_world(
		colony.call("building_interact_tile", id)))
	_controller.call("debug_deposit_to_storage", id, CARRIER)
	var totals: Dictionary = _totals()
	_check("capacity_partial_accept",
		int(totals["stored"]) == 80 and int(totals["carried"]) == 50, JSON.stringify(totals))
	_check("capacity_conserved", int(totals["total"]) == 130, JSON.stringify(totals))
	colony.call("add_cargo", SECOND, ItemTypesScript.ID_WOOD_LOG, 5)
	_controller.call("debug_deposit_to_storage", id, SECOND)
	var full: Dictionary = _totals()
	_check("full_storage_rejects_and_keeps_cargo",
		int(full["stored"]) == 80 and int(full["carried"]) == 55, JSON.stringify(full))
	_check("full_conserved", int(full["total"]) == 135, JSON.stringify(full))


## Both halves of deposit and retrieval have fault-injection rollback checks.
func _run_fault_checks() -> void:
	var colony: Object = null
	var id: String = ""
	var node: Object = null
	for kind in ["cargo_remove", "storage_add"]:
		_check("fault_%s_world_started" % kind, await _prepare_world(SLOT), "fresh world")
		id = _place_storage()
		colony = _controller.call("colony_object")
		colony.call("add_cargo", CARRIER, ItemTypesScript.ID_WOOD_LOG, 5)
		node = _controller.call("colonist_node", 0)
		node.set("global_position", ExplorationScript.tile_center_world(
			colony.call("building_interact_tile", id)))
		var before_cargo: Dictionary = colony.call("cargo_of", CARRIER)
		var next_id := int(colony.get("next_cargo_id"))
		var before_storage: Dictionary = colony.call("storage_of", id)
		_controller.call("debug_inject_transfer_fault", kind)
		_controller.call("debug_deposit_to_storage", id, CARRIER)
		var after: Dictionary = _totals()
		var actual: Dictionary = colony.call("cargo_of", CARRIER)
		_check("fault_%s_keeps_cargo" % kind,
			int(after["carried"]) == 5 and int(after["stored"]) == 0
			and actual == before_cargo and int(colony.get("next_cargo_id")) == next_id
			and colony.call("storage_of", id) == before_storage,
			"before=%s after=%s totals=%s" % [before_cargo, actual, JSON.stringify(after)])
		_check("fault_%s_conserved" % kind, int(after["total"]) == 5, JSON.stringify(after))
		_controller.call("debug_clear_transfer_fault")

	_check("fault_retrieve_world_started", await _prepare_world(SLOT), "fresh world")
	id = _place_storage()
	colony = _controller.call("colony_object")
	colony.call("add_storage", id, ItemTypesScript.ID_WOOD_LOG, 6)
	node = _controller.call("colonist_node", 0)
	node.set("global_position", ExplorationScript.tile_center_world(
		colony.call("building_interact_tile", id)))
	_controller.call("debug_inject_transfer_fault", "cargo_add")
	_controller.call("debug_take_from_storage", id, CARRIER, ItemTypesScript.ID_WOOD_LOG)
	var retrieval: Dictionary = _totals()
	_check("fault_retrieve_restores_storage",
		int(retrieval["stored"]) == 6 and int(retrieval["carried"]) == 0, JSON.stringify(retrieval))
	_check("fault_retrieve_conserved", int(retrieval["total"]) == 6, JSON.stringify(retrieval))
	_controller.call("debug_clear_transfer_fault")


func _run_retrieval_checks() -> void:
	_check("retrieve_world_started", await _prepare_world(SLOT), "fresh world")
	var id: String = _place_storage()
	var seeded: Dictionary = await _seed(PILE, SEED)
	_check("retrieve_pile_seeded", bool(seeded.get("ok", false)), str(seeded))
	var stored: bool = await _wait_until(func() -> bool:
		return int((_controller.call("colony_object") as Object).call("storage_total", id)) >= SEED, 2400)
	_check("retrieve_source_ready", stored, "storage filled by a real haul")
	_controller.call("select_colonist", 0)
	var order: Dictionary = _controller.call("command_retrieve_from_storage", id, 1)
	_check("retrieve_order_accepted", bool(order.get("ok", false)), str(order))
	var took: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) > 0, 1800)
	_check("retrieve_physical_pickup", took,
		"carried=%d" % int(_controller.call("carried_count_of", CARRIER)))
	_check("retrieve_storage_decreased",
		int((_controller.call("colony_object") as Object).call("storage_total", id)) == SEED - 1)
	var dropped: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) == 0 \
			and int(_ground_total(ItemTypesScript.ID_WOOD_LOG)) == 1, 1800)
	_check("retrieve_physical_drop", dropped, "ground=%d" % int(_ground_total(ItemTypesScript.ID_WOOD_LOG)))
	var totals: Dictionary = _totals()
	_check("retrieve_conserved", int(totals["total"]) == SEED, JSON.stringify(totals))
	_check("retrieve_claim_released",
		str(_controller.call("debug_claim_owner", "retrieve:%s:%s" % [id, CARRIER])) == "")


func _run_retrieve_menu_checks() -> void:
	var started := await _prepare_world(SLOT)
	_check("retrieve_menu_world_started", started)
	if not started:
		return
	var id := _place_storage()
	_check("retrieve_menu_storage_placed", not id.is_empty())
	if id.is_empty():
		return
	var colony: Object = _controller.call("colony_object")
	var log_item := ItemTypesScript.ID_WOOD_LOG
	var plank_item := ItemTypesScript.ID_WOOD_PLANK
	colony.call("add_storage", id, log_item, 1)
	colony.call("add_storage", id, plank_item, 2)
	var previous_locale := TranslationServer.get_locale()
	TranslationServer.set_locale("en")
	var screen := get_viewport().get_canvas_transform() * ExplorationScript.tile_center_world(SITE)
	var original := _retrieve_menu_label(screen)
	_check("retrieve_menu_names_first_mixed_item",
		original == "Retrieve 1 × wood", original)
	# A construction pickup can change the stock while the menu stays open.
	colony.call("remove_storage", id, log_item, 1)
	var stale: Dictionary = _controller.call("execute_context_action", "retrieve")
	_check("retrieve_menu_rejects_changed_item",
		not bool(stale.get("ok", false))
		and str(stale.get("error", "")) == "Storage contents changed. Open the menu again.", str(stale))
	_check("retrieve_menu_stale_preserves_other_item",
		int(colony.call("storage_total", id, plank_item)) == 2
		and int(_controller.call("carried_count_of", CARRIER)) == 0)
	var fresh := _retrieve_menu_label(screen)
	_check("retrieve_menu_reopen_names_current_item",
		fresh == "Retrieve 1 × plank", fresh)
	var accepted: Dictionary = _controller.call("execute_context_action", "retrieve")
	_check("retrieve_menu_fresh_action_is_accepted", bool(accepted.get("ok", false)), str(accepted))
	TranslationServer.set_locale(previous_locale)


func _retrieve_menu_label(screen: Vector2) -> String:
	var payload: Dictionary = _controller.call("context_actions_at_screen", screen)
	for action: Dictionary in (payload.get("actions", []) as Array):
		if str(action.get("id", "")) == "retrieve":
			return str(action.get("label", ""))
	return ""


func _run_invalidation_checks() -> void:
	_check("invalid_world_started", await _prepare_world(SLOT), "fresh world")
	var id: String = _place_storage()
	var colony: Object = _controller.call("colony_object")
	colony.call("add_cargo", CARRIER, ItemTypesScript.ID_WOOD_LOG, 4)
	var node: Object = _controller.call("colonist_node", 0)
	node.set("global_position", ExplorationScript.tile_center_world(
		colony.call("building_interact_tile", id)))
	bool(colony.call("remove_building", id))
	_controller.call("debug_deposit_to_storage", id, CARRIER)
	var after: Dictionary = _totals()
	_check("invalid_storage_keeps_cargo",
		int(after["carried"]) == 4 and int(after["stored"]) == 0, JSON.stringify(after))
	_check("invalid_storage_conserved", int(after["total"]) == 4, JSON.stringify(after))

	# An unreachable target is not a reason to teleport items into storage.
	_check("unreachable_world_started", await _prepare_world(SLOT), "fresh world")
	id = _place_storage()
	colony = _controller.call("colony_object")
	colony.call("add_storage", id, ItemTypesScript.ID_WOOD_LOG, 1)
	var interact: Vector2i = colony.call("building_interact_tile", id)
	# Earlier checks parked a colonist next to this tile. A path of length zero
	# would look "reachable" even when every approach cell is blocked, so move
	# the carrier away before sealing the ring.
	var moved: Object = _controller.call("colonist_node", 0)
	moved.set("global_position", ExplorationScript.tile_center_world(Vector2i(2, 2)))
	await _wait_frames(2)
	for offset in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
			Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]:
		_controller.call("debug_block_tile", interact + offset)
	_controller.call("select_colonist", 0)
	var order: Dictionary = _controller.call("command_retrieve_from_storage", id, 1)
	_check("unreachable_storage_refuses_order", not bool(order.get("ok", false)), str(order))
	_controller.call("debug_reset_dynamic_blocks")


func _run_persistence_checks() -> void:
	_check("persist_world_started", await _prepare_world(SLOT), "fresh world")
	var id: String = _place_storage()
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", id, ItemTypesScript.ID_WOOD_LOG, 9)
	colony.call("add_cargo", CARRIER, ItemTypesScript.ID_WOOD_LOG, 3)
	var before: Dictionary = _totals()
	_check("persist_save_ok", bool(_controller.call("save_slot", SLOT)),
		str(_controller.call("last_save_error")))
	var loaded: Dictionary = _controller.call("load_slot", SLOT)
	_check("persist_load_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	await _wait_frames(6)
	var after: Dictionary = _totals()
	_check("persist_storage_restored",
		int(after["stored"]) + int(after["carried"]) == 12, JSON.stringify(after))
	_check("persist_conserved", int(after["total"]) == int(before["total"]), JSON.stringify(after))


func _run_chunk_and_slot_checks() -> void:
	_check("chunk_world_started", await _prepare_world(SLOT), "fresh world")
	# This check is about chunk persistence, not hauling: keep the fixture
	# pile intact while testing actor pins and the subsequent chunk eviction.
	for index in 2:
		_controller.call("set_work_priority", _colonist_id(index),
			WorkSettingsScript.JOB_HAULING, 0)
	var source_key := ChunkCoordsScript.chunk_key(Vector2i.ZERO)
	var id: String = _place_storage()
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", id, ItemTypesScript.ID_WOOD_LOG, 5)
	var seeded: Dictionary = await _seed(PILE, 4)
	_check("chunk_pile_seeded", bool(seeded.get("ok", false)), str(seeded))
	_controller.call("debug_move_camera", Vector2(30000.0, 30000.0))
	await _wait_frames(12)
	# The live colonists still stand in the origin chunk. A distant camera
	# cannot evict a chunk pinned by a standing actor, even if hauling is off.
	_check("chunk_stays_active_while_actor_pinned",
		(_controller.call("pinned_chunk_keys") as Array).has(source_key)
		and bool(_controller.call("chunk_active", Vector2i.ZERO)))
	# Move only fixture actors into the adjoining chunk and clear old work or
	# movement targets. This releases the source pin without disabling pins.
	for index in 2:
		var actor: Node2D = _controller.call("colonist_node", index) as Node2D
		actor.call("stop")
		var parked := Vector2i(ChunkCoordsScript.CHUNK_SIZE + 10 + index, SITE.y)
		actor.global_position = ExplorationScript.tile_center_world(parked)
	var unpinned: bool = await _wait_until(func() -> bool:
		return not (_controller.call("pinned_chunk_keys") as Array).has(source_key), 60)
	_check("chunk_source_pin_released_by_actor_relocation", unpinned)
	var left: bool = await _wait_until(func() -> bool:
		return not bool(_controller.call("chunk_active", Vector2i.ZERO)), 600)
	_check("chunk_unloaded", left, "ground=%d" % int(_ground_total(ItemTypesScript.ID_WOOD_LOG)))
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(SITE))
	var back: bool = await _wait_until(func() -> bool:
		return bool(_controller.call("chunk_active", Vector2i.ZERO)), 600)
	_check("chunk_reloaded", back, "ground=%d" % int(_ground_total(ItemTypesScript.ID_WOOD_LOG)))
	var totals: Dictionary = _totals()
	_check("chunk_roundtrip_conserved",
		int(totals["stored"]) == 5 and int(totals["ground"]) == 4
		and int(totals["total"]) == 9, JSON.stringify(totals))
	_check("chunk_slot_saved", bool(_controller.call("save_slot", SLOT)),
		str(_controller.call("last_save_error")))

	# A different slot has an independent ledger; switching back restores ours.
	_check("alt_world_started", await _prepare_world(ALT_SLOT), "second slot")
	var alt_id: String = _place_storage()
	_controller.call("colony_object").call("add_storage", alt_id, ItemTypesScript.ID_WOOD_LOG, 2)
	_check("alt_slot_saved", bool(_controller.call("save_slot", ALT_SLOT)),
		str(_controller.call("last_save_error")))
	var switched: Dictionary = _controller.call("load_slot", SLOT)
	_check("switch_back_ok", bool(switched.get("ok", false)), str(switched.get("error", "")))
	await _wait_frames(6)
	var restored: Dictionary = _totals()
	_check("slot_isolation", int(restored["stored"]) == 5, JSON.stringify(restored))


func _run_blueprint_separation_checks() -> void:
	_check("blueprint_separation_world_started", await _prepare_world(SLOT), "fresh world")
	var colony: Object = _controller.call("colony_object")
	var ids: Array = _controller.call("colonist_ids")
	for id_v in ids:
		_controller.call("set_work_priority", str(id_v), WorkSettingsScript.JOB_HAULING, 0)
	var storage_placed: Dictionary = colony.call("place_building",
		BuildingTypesScript.TYPE_WOOD_STORAGE, SITE)
	var storage_id: String = str(storage_placed.get("id", ""))
	# place_building() is the legacy instant-finished path. The storage is
	# only a working haul destination here; it does not need a material bill or
	# a second construction transition.
	_check("separation_storage_ready",
		bool(storage_placed.get("ok", false))
		and bool(colony.call("is_complete", storage_id))
		and bool(colony.call("is_storage_building", storage_id)),
		"storage=%s placement=%s complete=%s" % [
			storage_id, str(storage_placed), str(colony.call("is_complete", storage_id))])

	var placed: Dictionary = colony.call("place_blueprint",
		BuildingTypesScript.TYPE_WOOD_WALL, Vector2i(14, 14))
	var blueprint_id: String = str(placed.get("id", ""))
	var blueprint_tile: Vector2i = Vector2i(13, 14)
	var surplus_tile: Vector2i = Vector2i(7, 7)
	var blueprint_seeded: Dictionary = await _seed(blueprint_tile, 2)
	var surplus_seeded: Dictionary = await _seed(surplus_tile, 3)
	_check("blueprint_and_surplus_stacks_seeded",
		bool(blueprint_seeded.get("ok", false)) and bool(surplus_seeded.get("ok", false)),
		"blueprint=%s surplus=%s" % [str(blueprint_seeded), str(surplus_seeded)])

	var candidates: Array = _controller.call("_haul_candidates", ids)
	var blueprint_pickup: Dictionary = {}
	var storage_pickup: Dictionary = {}
	for candidate_v in candidates:
		var candidate: Dictionary = candidate_v as Dictionary
		if str(candidate.get("building", "")) == blueprint_id \
				and str(candidate.get("work_kind", "")) == "pickup":
			blueprint_pickup = candidate
		if str(candidate.get("building", "")) == storage_id \
				and str(candidate.get("work_kind", "")) == "pickup":
			storage_pickup = candidate
	_check("blueprint_claims_its_nearest_build_stack",
		blueprint_pickup.get("tile", Vector2i.ZERO) == blueprint_tile,
		str(blueprint_pickup))
	_check("storehouse_can_fetch_other_stack_of_same_item",
		storage_pickup.get("tile", Vector2i.ZERO) == surplus_tile,
		str(storage_pickup))

	# A carrier actively assigned to a blueprint remains protected, but a
	# different carrier whose blueprint target has exhausted its retry budget
	# can still deliver its surplus cargo to the storehouse.
	colony.call("add_cargo", CARRIER, ItemTypesScript.ID_WOOD_LOG, 1)
	colony.call("add_cargo", SECOND, ItemTypesScript.ID_WOOD_LOG, 1)
	var failed_targets: Dictionary = _controller.get("_failed_targets")
	failed_targets["haul:%s:deliver:%s" % [blueprint_id, SECOND]] = 100
	candidates = _controller.call("_haul_candidates", ids)
	var blueprint_carrier_offered: bool = false
	var reserved_carrier_sent_to_storage: bool = false
	var surplus_carrier_sent_to_storage: bool = false
	for candidate_v in candidates:
		var delivery_candidate: Dictionary = candidate_v as Dictionary
		if str(delivery_candidate.get("key", "")) == "haul:%s:deliver:%s" % [blueprint_id, CARRIER]:
			blueprint_carrier_offered = true
		if str(delivery_candidate.get("key", "")) == "haulstore:%s:deliver:%s" % [storage_id, CARRIER]:
			reserved_carrier_sent_to_storage = true
		if str(delivery_candidate.get("key", "")) == "haulstore:%s:deliver:%s" % [storage_id, SECOND]:
			surplus_carrier_sent_to_storage = true
	_check("blueprint_carrier_stays_reserved_for_material_delivery", blueprint_carrier_offered
		and not reserved_carrier_sent_to_storage)
	_check("unreserved_same_type_carrier_can_deliver_to_storage",
		surplus_carrier_sent_to_storage)

	var separate: Dictionary = colony.call("place_blueprint",
		BuildingTypesScript.TYPE_WOOD_WALL, Vector2i(20, 14))
	var separate_id: String = str(separate.get("id", ""))
	var delivered: Dictionary = colony.call("deliver_material", separate_id,
		ItemTypesScript.ID_WOOD_LOG, 2)
	_check("blueprint_delivery_still_works",
		bool(delivered.get("ok", false)) and int(delivered.get("accepted", 0)) == 2)
	_check("blueprint_material_is_not_storage",
		int(colony.call("storage_total", separate_id)) == 0
		and not bool(colony.call("is_storage_building", separate_id)))
	_check("blueprint_ledger_is_separate",
		int((colony.call("delivered_of", separate_id) as Dictionary).get(ItemTypesScript.ID_WOOD_LOG, 0)) == 2)


# ------------------------------------------------- cross-process save / load

func _run_prepare() -> void:
	_check("prepare_world_started", await _prepare_world(SLOT), "fresh world")
	var id: String = _place_storage()
	var colony: Object = _controller.call("colony_object")
	colony.call("add_storage", id, ItemTypesScript.ID_WOOD_LOG, 11)
	colony.call("add_cargo", CARRIER, ItemTypesScript.ID_WOOD_LOG, 4)
	_check("prepare_save_ok", bool(_controller.call("save_slot", SLOT)),
		str(_controller.call("last_save_error")))
	_report["expected"] = {
		"slot": SLOT, "building": id, "stored": 11, "carried": 4, "total": 15,
	}
	_write_report(RESTART_REPORT_PATH + ".prepare")


func _run_verify() -> void:
	var autoload: Dictionary = _controller.get("session_autoload_result")
	_check("verify_autoload_ok", bool(autoload.get("ok", false)), str(autoload.get("error", "")))
	_check("verify_native_schema", int(autoload.get("migrated_from_version", -1)) == 0,
		"native v%d" % ColonyStateScript.SCHEMA_VERSION)
	var expected: Dictionary = _read_report(RESTART_REPORT_PATH + ".prepare").get("expected", {})
	var id: String = str(expected.get("building", ""))
	_check("verify_expected_available", id != "", str(expected))
	var colony: Object = _controller.call("colony_object")
	_check("verify_storage_restored",
		int(colony.call("storage_total", id)) == int(expected.get("stored", -1)),
		"stored=%s" % str(colony.call("storage_total", id)))
	_check("verify_cargo_restored",
		int(_controller.call("carried_count_of", CARRIER)) == int(expected.get("carried", -1)))
	_check("verify_conserved", int((_totals())["total"]) == int(expected.get("total", -1)))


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
	# 1) Build through the real Build button, Architect menu and mouse click.
	var build_rect: Rect2 = hud.call("management_button_rect", "build")
	_check("gui_build_button_visible", build_rect.size.x > 0.0 and build_rect.size.y > 0.0, str(build_rect))
	await _click_at(build_rect.get_center())
	var status: Dictionary = _controller.call("architect_status")
	_check("gui_architect_opened_by_click", bool(status.get("active", false)), str(status))
	await _press_key(KEY_TAB)
	await _press_key(KEY_2)
	status = _controller.call("architect_status")
	_check("gui_storage_selected_by_key",
		str(status.get("type_id", "")) == BuildingTypesScript.TYPE_WOOD_STORAGE, str(status))
	await _click_world_tile(SITE)
	var id: String = ""
	for candidate_v in (_controller.call("building_ids") as Array):
		var candidate: String = str(candidate_v)
		var record: Dictionary = _controller.call("building_record", candidate)
		if str(record.get("type", "")) == BuildingTypesScript.TYPE_WOOD_STORAGE:
			id = candidate
			break
	_check("gui_storage_blueprint_placed",
		id != "" and str(_controller.call("building_state_of", id)) == "blueprint", id)
	await _focus(SITE)
	await _shot("01_storage_blueprint_placed")
	# Leave Architect mode with the real key: while it is placing, a right click
	# cancels the placement instead of opening the building context menu.
	await _press_key(KEY_B)
	_check("gui_architect_closed_by_key",
		not bool((_controller.call("architect_status") as Dictionary).get("active", false)),
		str(_controller.call("architect_status")))

	# 2) Real hauling/construction completes the building; no test API writes it.
	_controller.call("set_work_priority", CARRIER, WorkSettingsScript.JOB_CONSTRUCTION, 1)
	var seeded: Dictionary = await _seed(PILE, 12)
	_check("gui_material_pile_seeded", bool(seeded.get("ok", false)), str(seeded))
	var paused: bool = bool(_controller.call("is_simulation_paused"))
	var scale: float = float(_controller.get("simulation_scale"))
	_check("gui_simulation_running", not paused and is_equal_approx(scale, 1.0),
		"paused=%s scale=%s" % [str(paused), str(scale)])
	var completed: bool = await _wait_until(func() -> bool:
		return id != "" and bool(_controller.call("is_building_complete", id)), 3600)
	_check("gui_storage_completed_by_work", completed,
		"state=%s" % str(_controller.call("building_state_of", id)))
	await _focus(SITE)
	await _shot("02_storage_completed")

	# 3) Ground logs are physically hauled into the visible storage.
	var hauled: bool = await _wait_until(func() -> bool:
		return int((_controller.call("colony_object") as Object).call("storage_total", id)) > 0, 3600)
	_check("gui_logs_hauled_into_storage", hauled,
		"stored=%s" % str((_controller.call("colony_object") as Object).call("storage_total", id)))
	var sites_text: String = str(hud.call("_sites_text"))
	var capacity: int = int((_controller.call("colony_object") as Object).call(
		"storage_capacity", id))
	_check("gui_capacity_is_visible",
		sites_text.contains(id) and sites_text.contains(str(capacity)),
		sites_text.replace("\n", " | "))
	await _focus(SITE)
	await _shot("03_storage_contents_and_capacity")

	# 4) Right click the crate, choose the one retrieval action, watch both legs.
	await _click_world_tile(SITE, MOUSE_BUTTON_RIGHT)
	await _wait_frames(2)
	var actions: Array = hud.call("context_menu_actions")
	var retrieve_index: int = -1
	for i in actions.size():
		if str((actions[i] as Dictionary).get("id", "")) == "retrieve":
			retrieve_index = i
			break
	_check("gui_retrieve_action_offered", retrieve_index >= 0, JSON.stringify(actions))
	if retrieve_index < 0:
		return
	await _shot("04_retrieve_context_menu")
	var row_rect: Rect2 = hud.call("context_menu_row_rect", retrieve_index)
	await _click_at(row_rect.get_center())
	var before: int = int((_controller.call("colony_object") as Object).call("storage_total", id))
	var picked: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) > 0, 1800)
	_check("gui_retrieval_picked_up", picked, "carried=%d" % int(_controller.call("carried_count_of", CARRIER)))
	await _shot("05_colonist_carrying_retrieved_log")
	var placed: bool = await _wait_until(func() -> bool:
		return int(_controller.call("carried_count_of", CARRIER)) == 0 \
			and int((_controller.call("colony_object") as Object).call("storage_total", id)) < before, 1800)
	_check("gui_retrieval_placed_on_ground", placed,
		"stored=%s" % str((_controller.call("colony_object") as Object).call("storage_total", id)))
	await _focus(SITE)
	await _shot("06_retrieved_log_on_ground")
	var totals: Dictionary = _totals()
	# 12 logs were seeded; the storage's own 4-log bill was consumed by
	# construction and is reported separately, so it is added back here.
	_check("gui_conserved",
		int(totals["total"]) + int(totals["consumed"]) == 12
		and int(totals["ground"]) >= 1, JSON.stringify(totals))


# ------------------------------------------------------------------- helpers

func _colonist_id(index: int) -> String:
	var ids: Array = _controller.call("colonist_ids")
	if index < 0 or index >= ids.size():
		return ""
	return str(ids[index])


func _world_to_screen(tile: Vector2i) -> Vector2:
	var world: Vector2 = ExplorationScript.tile_center_world(tile)
	var screen: Vector2 = get_viewport().get_canvas_transform() * world
	var back: Vector2 = _controller.call("screen_to_world", screen)
	# Numbered so every click site keeps its own result instead of one name
	# overwriting another in the report.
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
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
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
