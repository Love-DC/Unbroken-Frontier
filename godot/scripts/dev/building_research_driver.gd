extends Node

const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")

## MVP-02C-A test driver: buildings + research + colony_state + save v3.
##
## Modes (selected with --uf-02c-mode=):
##   full          in-scene suite: registry, placement, demolition, research,
##                 colony validation, persistence, v1/v2 -> v3 migration, save
##                 failure dirty retention
##   prepare       build a colony, research one node, mine one surface ore unit,
##                 then write the restart slot
##   verify        separate process: --uf-autoload-save reads that slot back
##   broken-start  pre-write a corrupt v3 slot before the controller boots
##
## Every check prints a [PASS]/[FAIL] line and lands in a JSON report, so a run
## can be audited without trusting the summary line.

const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const ChunkGeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const PlayerLocaleScript = preload("res://scripts/ui/player_locale.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ArchitectModeScript = preload("res://scripts/world/architect_mode.gd")
const ResearchTreeScript = preload("res://scripts/world/research_tree.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")

const FULL_SLOT: String = "mvp02c_a"
const RESTART_SLOT: String = "mvp02c_a_restart"
const BROKEN_SLOT: String = "mvp02c_a_broken"
const RECOVERED_SLOT: String = "mvp02c_a_recovered"
const MIGRATE_SLOT: String = "mvp02c_a_migrate"
const LEGACY_SLOT: String = "mvp02c_a_legacy"
const FAIL_SLOT: String = "mvp02c_a_fail"
## Mid-session corrupt load: proves a refused slot cannot damage the world the
## player is already in.
const REJECT_SLOT: String = "mvp02c_a_reject"
## Two slots built to be indistinguishable to the old view signature: same id, same
## counter, same count, different coordinates.
const VIEW_A_SLOT: String = "mvp02c_a_view_a"
const VIEW_B_SLOT: String = "mvp02c_a_view_b"
## MVP-03-A: a throwaway world for the build loop, so the architect checks cannot
## inherit benches from the persistence section.
const ARCH_SLOT: String = "mvp02c_a_arch"
const ARCH_START_TILE: Vector2i = Vector2i(6, 6)
const ARCH_OVERLAP_TILE: Vector2i = Vector2i(6, 6)
const ARCH_FINISHED_TILE: Vector2i = Vector2i(9, 9)
const ARCH_BENCH_TILE: Vector2i = Vector2i(12, 6)

const REPORT_PATH: String = "user://mvp02c_a_report.json"
const RESTART_REPORT_PATH: String = "user://mvp02c_a_restart_report.json"
const BROKEN_REPORT_PREFIX: String = "user://mvp02c_a_broken_report_"

const IRON_TILE: Vector2i = Vector2i(2, 3)
const BENCH_A_ORIGIN: Vector2i = Vector2i(10, 10)
const BENCH_B_ORIGIN: Vector2i = Vector2i(14, 10)
const BENCH_A_INTERACT: Vector2i = Vector2i(10, 11)
const BENCH_B_INTERACT: Vector2i = Vector2i(14, 11)
const WORK_PERIOD: float = 0.2

## Each broken kind must fail for its own reason, not just "something is wrong".
## A generic rejection would pass the tests while telling a player nothing.
const BROKEN_ERROR_HINT: Dictionary = {
	"missing-colony": "missing colony_state",
	"duplicate-building": "duplicate building id",
	"overlap": "overlaps",
	"bad-research": "without its prerequisite",
	"id-rollback": "not ahead of the highest used id",
	"deposits": "invalid underground discovery ledger",
	"missing-progress": "research.progress is missing",
	"locked-full-progress": "has full progress but is not unlocked",
	"locked-partial-progress": "has progress but its prerequisite is not unlocked",
}

var _mode: String = "full"
var _broken_kind: String = "missing-colony"
var _shot_prefix: String = ""
var _report: Dictionary = {"checks": {}, "ok": false}
var _controller: Node = null

var _bench_a: String = ""
var _bench_b: String = ""
var _broken_hash: String = ""


func _ready() -> void:
	# Issue #32: the HUD and menu labels are localized now, and this suite
	# asserts the English wording table. A zh_CN host must not change it.
	PlayerLocaleScript.set_locale(PlayerLocaleScript.EN, false)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-02c-mode="):
			_mode = str(arg.trim_prefix("--uf-02c-mode="))
		elif arg.begins_with("--uf-02c-broken="):
			_broken_kind = str(arg.trim_prefix("--uf-02c-broken="))
		elif arg.begins_with("--uf-02c-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-02c-shot-prefix="))
	_report["mode"] = _mode
	_report["broken_kind"] = _broken_kind
	_controller = get_parent()
	if _mode == "broken-start":
		# Runs before the parent controller's _ready(), i.e. before the autoload.
		_prepare_broken_slot()
	call_deferred("_dispatch")


func _dispatch() -> void:
	match _mode:
		"prepare":
			await _run_prepare()
		"verify":
			await _run_verify()
		"broken-start":
			await _run_broken_start()
		"registry":
			_run_registry_checks()
			await _wait_frames(60)
			_report["ok"] = _all_checks_ok()
			_write_report(REPORT_PATH)
			_print_summary("MVP02C_A")
			get_tree().quit(int(_report.get("_runner_exit_code", 1)))
		_:
			await _run_full()


# ---------------------------------------------------------------- full suite

func _run_full() -> void:
	_run_registry_checks()
	_run_floor_layer_checks()
	_run_batch_build_checks()
	_run_room_checks()
	_run_dining_checks()
	_run_population_identity_checks()
	await _run_placement_checks()
	_run_demolition_checks()
	await _run_research_checks()
	_run_colony_validation_checks()
	await _run_surface_coexistence_checks()
	_run_persistence_checks()
	_run_rejected_load_checks()
	_run_migration_checks()
	_run_save_failure_checks()
	await _run_architect_checks()
	await _run_architect_mouse_event_checks()
	await _run_view_switch_checks()

	_report["ok"] = _all_checks_ok()
	_write_report(REPORT_PATH)
	_print_summary("MVP02C_A")
	get_tree().quit(int(_report.get("_runner_exit_code", 1)))


## A floor is built with the existing lifecycle, but it never occupies the
## furniture layer. Exercise real serialized records, not a second floor model.
func _run_floor_layer_checks() -> void:
	var ledger: Object = ColonyStateScript.new()
	var tile := Vector2i(4, 4)
	var placed: Dictionary = ledger.call("place_blueprint", BuildingTypesScript.TYPE_WOOD_FLOOR, tile)
	_check("floor_blueprint_placed", bool(placed.get("ok", false)), str(placed))
	if not bool(placed.get("ok", false)):
		return
	var id: String = str(placed["id"])
	_check("floor_blueprint_not_walkability_blocker", not bool(ledger.call("blocks_movement_at", tile)), id)
	_check("unfinished_floor_shares_furniture_not_walls",
		bool(ledger.call("can_place", BuildingTypesScript.TYPE_WOOD_BED, tile).get("ok", false))
		and not bool(ledger.call("can_place", BuildingTypesScript.TYPE_WOOD_WALL, tile).get("ok", false)), id)
	_check("floor_cannot_overlap_floor", not bool(ledger.call("can_place", BuildingTypesScript.TYPE_WOOD_FLOOR, tile).get("ok", false)), id)
	var delivered: Dictionary = ledger.call("deliver_material", id, "wood.log", 1)
	var advanced: Dictionary = ledger.call("advance_construction", id, 2.0)
	_check("floor_requires_real_construction", bool(delivered.get("ok", false)) and bool(advanced.get("completed", false)), str(advanced))
	_check("floor_is_separate_layer", ledger.call("building_at_tile", tile).is_empty() and str(ledger.call("floor_at_tile", tile).get("id", "")) == id, id)
	var bed: Dictionary = ledger.call("place_building", BuildingTypesScript.TYPE_WOOD_BED, tile)
	_check("bed_can_overlap_finished_floor", bool(bed.get("ok", false)), str(bed))
	if not bool(bed.get("ok", false)):
		return
	var bed_id: String = str(bed["id"])
	var restored: Object = ColonyStateScript.new()
	_check("floor_and_bed_roundtrip", bool(restored.call("deserialize", ledger.call("serialize"))), str(restored.get("last_error")))
	_check("restored_layers_independent", str(restored.call("floor_at_tile", tile).get("id", "")) == id and str(restored.call("building_at_tile", tile).get("id", "")) == bed_id, id)
	_check("remove_bed_preserves_floor", bool(restored.call("remove_building", bed_id)) and str(restored.call("floor_at_tile", tile).get("id", "")) == id and restored.call("building_at_tile", tile).is_empty(), id)
	var wall: Dictionary = restored.call("place_building", BuildingTypesScript.TYPE_WOOD_WALL, tile)
	_check("floor_does_not_mask_wall_collision", bool(wall.get("ok", false)) and bool(restored.call("blocks_movement_at", tile)), str(wall))
	if bool(wall.get("ok", false)):
		_check("remove_floor_preserves_wall", bool(restored.call("remove_building", id)) and restored.call("floor_at_tile", tile).is_empty() and bool(restored.call("blocks_movement_at", tile)), id)


func _run_batch_build_checks() -> void:
	var ledger: Object = ColonyStateScript.new()
	var mode = ArchitectModeScript.new()
	mode.set_colony(ledger)
	mode.choose_type(BuildingTypesScript.TYPE_WOOD_FLOOR)
	ledger.place_building(BuildingTypesScript.TYPE_WOOD_WALL, Vector2i(5, 5))
	_check("floor_drag_starts", mode.begin_drag(Vector2i(4, 4)), "")
	mode.set_origin(Vector2i(6, 5))
	var preview: Dictionary = mode.preview()
	_check("floor_drag_preview_marks_obstacle", preview.get("cells", []).size() == 6 and preview.get("allowed_cells", []).size() == 5, str(preview))
	_check("drag_preview_is_read_only", ledger.building_count() == 1, "")
	var result: Dictionary = mode.finish_drag(Vector2i(6, 5))
	_check("floor_drag_commits_only_legal_cells", result.get("placed") == 5 and result.get("skipped") == 1 and ledger.building_count() == 6, str(result))
	_check("batch_floor_is_blueprint", ledger.floor_at_tile(Vector2i(4, 4)).get("state") == "blueprint", "")
	mode.begin_drag(Vector2i(20, 20))
	mode.set_origin(Vector2i(100, 100))
	_check("floor_drag_clamped", mode.drag_cells().size() == 144, "")
	mode.cancel_drag()
	_check("cancel_drag_does_not_build", ledger.building_count() == 6 and not mode.dragging(), "")
	mode.choose_type(BuildingTypesScript.TYPE_WOOD_WALL)
	mode.begin_drag(Vector2i(10, 10))
	mode.set_origin(Vector2i(7, 11))
	_check("wall_drag_snaps_axis", mode.drag_cells() == [Vector2i(10, 10), Vector2i(9, 10), Vector2i(8, 10), Vector2i(7, 10)], str(mode.drag_cells()))
	result = mode.finish_drag(Vector2i(7, 11))
	_check("wall_drag_places_four_blueprints", result.get("placed") == 4 and ledger.building_count() == 10, str(result))
	mode.begin_drag(Vector2i(20, 20))
	mode.back_to_menu()
	_check("menu_exit_cancels_drag", not mode.dragging() and ledger.building_count() == 10, "")


func _run_room_checks() -> void:
	var ledger: Object = ColonyStateScript.new()
	var center := Vector2i(11, 11)
	_check("open_space_is_not_room", not bool(ledger.call("room_at", center).get("enclosed", false)), "")
	for y in range(10, 15):
		for x in range(10, 15):
			if x == 10 or x == 14 or y == 10 or y == 14:
				if Vector2i(x, y) == Vector2i(12, 10):
					continue
				ledger.call("place_building", BuildingTypesScript.TYPE_WOOD_WALL, Vector2i(x, y))
	var doorway := Vector2i(12, 10)
	var door: Dictionary = ledger.call("place_blueprint", BuildingTypesScript.TYPE_WOOD_DOOR, doorway)
	_check("blueprint_door_does_not_enclose", not bool(ledger.call("room_at", center).get("enclosed", false)), "")
	var door_id: String = str(door.get("id", ""))
	ledger.call("deliver_material", door_id, "wood.log", 3)
	ledger.call("advance_construction", door_id, 5.0)
	var room: Dictionary = ledger.call("room_at", center)
	_check("finished_door_encloses_nine_tiles", room.get("enclosed") == true and room.get("area") == 9 and room.get("doors") == 1, str(room))
	_check("door_still_walkable", not bool(ledger.call("blocks_movement_at", doorway)), "")
	ledger.call("place_building", BuildingTypesScript.TYPE_WOOD_FLOOR, center)
	ledger.call("place_building", BuildingTypesScript.TYPE_WOOD_BED, center)
	room = ledger.call("room_at", center)
	_check("bedroom_derived_once_per_bed", room.get("role") == "bedroom" and room.get("beds") == 1 and room.get("floor_count") == 1, str(room))
	ledger.call("place_building", BuildingTypesScript.TYPE_WOOD_FOOD_BIN, Vector2i(13, 12))
	room = ledger.call("room_at", Vector2i(12, 12))
	_check("mixed_room_has_same_area", room.get("role") == "mixed" and room.get("area") == 9 and room.get("storage") == 1, str(room))
	_check("unroofed_room_not_sheltered", not bool(room.get("sheltered", false)), str(room))
	_check("open_ground_cannot_be_roofed", not bool(ledger.call("can_place", BuildingTypesScript.TYPE_WOOD_ROOF, Vector2i(20, 20)).get("ok", false)), "")
	var roof: Dictionary = ledger.call("place_blueprint", BuildingTypesScript.TYPE_WOOD_ROOF, center)
	_check("roof_blueprint_over_bed", bool(roof.get("ok", false)), str(roof))
	_check("roof_blueprint_not_cover", ledger.call("room_at", center).get("roof_count") == 0, "")
	var roof_id: String = str(roof.get("id", ""))
	ledger.call("deliver_material", roof_id, "wood.log", 1)
	ledger.call("advance_construction", roof_id, 3.0)
	_check("roof_requires_construction", ledger.call("room_at", center).get("roof_count") == 1, "")
	for y in range(11, 14):
		for x in range(11, 14):
			if Vector2i(x, y) != center:
				ledger.call("place_building", BuildingTypesScript.TYPE_WOOD_ROOF, Vector2i(x, y))
	room = ledger.call("room_at", center)
	_check("complete_roof_shelters_room", room.get("roof_count") == 9 and room.get("sheltered") == true, str(room))
	_check("roof_does_not_hide_bed", ledger.call("building_at_tile", center).get("type") == BuildingTypesScript.TYPE_WOOD_BED, "")
	var restored: Object = ColonyStateScript.new()
	_check("room_save_restores_from_buildings", bool(restored.call("deserialize", ledger.call("serialize"))) and restored.call("room_at", center) == room, str(restored.get("last_error")))
	_check("roof_demolition_removes_shelter", bool(restored.call("remove_building", roof_id)) and not bool(restored.call("room_at", center).get("sheltered", false)), "")
	ledger.call("remove_building", door_id)
	_check("demolished_door_opens_room", not bool(ledger.call("room_at", center).get("enclosed", false)), "")


func _run_dining_checks() -> void:
	var ledger: Object = ColonyStateScript.new()
	var seat := Vector2i(5, 5)
	var chair: Dictionary = ledger.call("place_building", BuildingTypesScript.TYPE_WOOD_CHAIR, seat)
	_check("chair_without_table_not_dining_seat", bool(chair.get("ok", false)) and not bool(ledger.call("is_dining_seat", seat)), str(chair))
	var table: Dictionary = ledger.call("place_blueprint", BuildingTypesScript.TYPE_WOOD_TABLE, seat + Vector2i.RIGHT)
	var table_id: String = str(table.get("id", ""))
	_check("unfinished_table_not_dining_seat", not bool(ledger.call("is_dining_seat", seat)), str(table))
	ledger.call("deliver_material", table_id, "wood.log", 3)
	ledger.call("advance_construction", table_id, 4.0)
	_check("completed_table_enables_seat", bool(ledger.call("is_dining_seat", seat)), table_id)
	_check("chair_walkable_table_blocks", not bool(ledger.call("blocks_movement_at", seat)) and bool(ledger.call("blocks_movement_at", seat + Vector2i.RIGHT)), "")
	var restored: Object = ColonyStateScript.new()
	_check("dining_furniture_save_roundtrip", bool(restored.call("deserialize", ledger.call("serialize"))) and bool(restored.call("is_dining_seat", seat)), str(restored.get("last_error")))
	_check("table_removal_disables_seat", bool(restored.call("remove_building", table_id)) and not bool(restored.call("is_dining_seat", seat)), "")


func _run_population_identity_checks() -> void:
	var ledger: Object = ColonyStateScript.new()
	_check("population_starts_without_generated_members", ledger.call("population_ids").is_empty(), "")
	_check("founder_identity_registered", bool(ledger.call("ensure_founder_identity", "founder_a", "Ada")), "")
	_check("founder_registration_idempotent", bool(ledger.call("ensure_founder_identity", "founder_a", "Other")) and ledger.call("population_ids").size() == 1 and ledger.call("population_member", "founder_a").get("name") == "Ada", "")
	var snapshot: Dictionary = ledger.call("serialize")
	var restored: Object = ColonyStateScript.new()
	_check("population_identity_roundtrip", bool(restored.call("deserialize", snapshot)) and restored.call("population_member", "founder_a") == ledger.call("population_member", "founder_a"), "")
	var bad: Dictionary = snapshot.duplicate(true)
	bad["population"].append(bad["population"][0].duplicate(true))
	_check("duplicate_population_rejected_atomically", not bool(restored.call("deserialize", bad)) and restored.call("population_ids").size() == 1, str(restored.get("last_error")))
	snapshot.erase("population")
	_check("old_population_payload_loads", bool(restored.call("deserialize", snapshot)) and restored.call("population_ids").is_empty(), "")
	_check("legacy_founder_migration", bool(restored.call("ensure_founder_identity", "founder_a", "Ada")) and restored.call("population_ids") == ["founder_a"], "")


func _run_registry_checks() -> void:
	var placeable: Array = BuildingTypesScript.placeable_types()
	# Exact built-in registry on this fresh, unmodded fixture. Keep additions
	# explicit: the previous list predated the copper, reinforced and fence/roof types.
	_check("registry_placeable_list",
		placeable == [BuildingTypesScript.TYPE_BASIC_GENERATOR, BuildingTypesScript.TYPE_COPPER_ISOLATOR,
			BuildingTypesScript.TYPE_COPPER_SAWBENCH, BuildingTypesScript.TYPE_COPPER_WORK_LAMP,
			BuildingTypesScript.TYPE_DEEP_DRILLER, BuildingTypesScript.TYPE_IRON_SMELTER,
			BuildingTypesScript.TYPE_MINERAL_DEPOT, BuildingTypesScript.TYPE_POWER_CONDUIT,
			BuildingTypesScript.TYPE_REINFORCED_DOOR, BuildingTypesScript.TYPE_REINFORCED_STOREHOUSE,
			BuildingTypesScript.TYPE_REINFORCED_WALL, BuildingTypesScript.TYPE_RESEARCH_BENCH,
			BuildingTypesScript.TYPE_THATCH_ROOF, BuildingTypesScript.TYPE_UNDERGROUND_SCANNER,
			BuildingTypesScript.TYPE_WOOD_BED, BuildingTypesScript.TYPE_WOOD_CHAIR,
			BuildingTypesScript.TYPE_WOOD_COOKSTOVE, BuildingTypesScript.TYPE_WOOD_DOOR,
			BuildingTypesScript.TYPE_WOOD_FLOOR, BuildingTypesScript.TYPE_WOOD_FOOD_BIN,
			BuildingTypesScript.TYPE_WOOD_ROOF, BuildingTypesScript.TYPE_WOOD_STORAGE,
			BuildingTypesScript.TYPE_WOOD_STOREHOUSE, BuildingTypesScript.TYPE_WOOD_TABLE,
			BuildingTypesScript.TYPE_WOOD_WALL, BuildingTypesScript.TYPE_WOOD_WORKSHOP,
			BuildingTypesScript.TYPE_WOVEN_FENCE], str(placeable))
	_check("registry_categories",
		BuildingTypesScript.CATEGORIES == ["structure", "function"]
		and BuildingTypesScript.types_in_category(BuildingTypesScript.CATEGORY_STRUCTURE) == [
			BuildingTypesScript.TYPE_COPPER_ISOLATOR, BuildingTypesScript.TYPE_POWER_CONDUIT,
			BuildingTypesScript.TYPE_REINFORCED_DOOR, BuildingTypesScript.TYPE_REINFORCED_WALL,
			BuildingTypesScript.TYPE_THATCH_ROOF, BuildingTypesScript.TYPE_WOOD_DOOR,
			BuildingTypesScript.TYPE_WOOD_FLOOR, BuildingTypesScript.TYPE_WOOD_ROOF,
			BuildingTypesScript.TYPE_WOOD_WALL, BuildingTypesScript.TYPE_WOVEN_FENCE]
		and BuildingTypesScript.types_in_category(BuildingTypesScript.CATEGORY_FUNCTION) == [
			BuildingTypesScript.TYPE_BASIC_GENERATOR, BuildingTypesScript.TYPE_COPPER_SAWBENCH,
			BuildingTypesScript.TYPE_COPPER_WORK_LAMP, BuildingTypesScript.TYPE_DEEP_DRILLER,
			BuildingTypesScript.TYPE_IRON_SMELTER, BuildingTypesScript.TYPE_MINERAL_DEPOT,
			BuildingTypesScript.TYPE_REINFORCED_STOREHOUSE, BuildingTypesScript.TYPE_RESEARCH_BENCH,
			BuildingTypesScript.TYPE_UNDERGROUND_SCANNER, BuildingTypesScript.TYPE_WOOD_BED,
			BuildingTypesScript.TYPE_WOOD_CHAIR, BuildingTypesScript.TYPE_WOOD_COOKSTOVE,
			BuildingTypesScript.TYPE_WOOD_FOOD_BIN, BuildingTypesScript.TYPE_WOOD_STORAGE,
			BuildingTypesScript.TYPE_WOOD_STOREHOUSE, BuildingTypesScript.TYPE_WOOD_TABLE,
			BuildingTypesScript.TYPE_WOOD_WORKSHOP]
		and BuildingTypesScript.types_in_category("nonsense").is_empty(),
		"structure=%s function=%s" % [
			str(BuildingTypesScript.types_in_category(BuildingTypesScript.CATEGORY_STRUCTURE)),
			str(BuildingTypesScript.types_in_category(BuildingTypesScript.CATEGORY_FUNCTION))])
	_check("registry_wall_blocks_door_does_not",
		BuildingTypesScript.blocks_movement(BuildingTypesScript.TYPE_WOOD_WALL)
		and not BuildingTypesScript.blocks_movement(BuildingTypesScript.TYPE_WOOD_DOOR),
		"wall blocks, door passes")
	_check("registry_costs_are_positive",
		int(BuildingTypesScript.build_materials(BuildingTypesScript.TYPE_WOOD_WALL).get("wood.log", 0)) == 2
		and int(BuildingTypesScript.build_materials(BuildingTypesScript.TYPE_WOOD_DOOR).get("wood.log", 0)) == 3
		and int(BuildingTypesScript.build_materials(BuildingTypesScript.TYPE_RESEARCH_BENCH).get("wood.log", 0)) == 6
		and int(BuildingTypesScript.build_materials(BuildingTypesScript.TYPE_WOOD_STORAGE).get("wood.log", 0)) == 4
		and int(BuildingTypesScript.build_materials(BuildingTypesScript.TYPE_WOOD_STOREHOUSE).get("wood.plank", 0)) == 4
		and BuildingTypesScript.footprint(BuildingTypesScript.TYPE_WOOD_STOREHOUSE) == Vector2i(2, 1)
		and BuildingTypesScript.storage_capacity(BuildingTypesScript.TYPE_WOOD_STOREHOUSE) == 200
		and BuildingTypesScript.build_seconds(BuildingTypesScript.TYPE_WOOD_WALL) > 0.0
		and BuildingTypesScript.build_seconds(BuildingTypesScript.TYPE_RESEARCH_BENCH) > BuildingTypesScript.build_seconds(BuildingTypesScript.TYPE_WOOD_WALL),
		"wall 2, door 3, bench 6")
	_check("registry_power_types_configured",
		BuildingTypesScript.is_known(BuildingTypesScript.TYPE_BASIC_GENERATOR)
		and BuildingTypesScript.is_placeable(BuildingTypesScript.TYPE_BASIC_GENERATOR)
		and BuildingTypesScript.power_supply(BuildingTypesScript.TYPE_BASIC_GENERATOR) == 12
		and BuildingTypesScript.power_demand(BuildingTypesScript.TYPE_UNDERGROUND_SCANNER) == 6,
		"12 supply / 6 scanner load")
	_check("registry_unknown_type", not BuildingTypesScript.is_known("castle"), "unknown")
	_check("registry_bench_footprint", BuildingTypesScript.footprint(BuildingTypesScript.TYPE_RESEARCH_BENCH) == Vector2i(2, 1), str(BuildingTypesScript.footprint(BuildingTypesScript.TYPE_RESEARCH_BENCH)))
	_check("registry_bench_interact", BuildingTypesScript.interact_tile(BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH_A_ORIGIN) == BENCH_A_INTERACT, str(BuildingTypesScript.interact_tile(BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH_A_ORIGIN)))
	_check("registry_no_unlock_required", BuildingTypesScript.required_tech(BuildingTypesScript.TYPE_RESEARCH_BENCH) == "", "no tech gate")

	var techs: Array = ResearchTreeScript.all_ids()
	_check("research_ids", techs == [ResearchTreeScript.TECH_DEEP_DRILLING, ResearchTreeScript.TECH_SCANNER, ResearchTreeScript.TECH_STOCK_PLANNING], str(techs))
	_check("research_prereq_chain", ResearchTreeScript.prereqs(ResearchTreeScript.TECH_DEEP_DRILLING).is_empty() and ResearchTreeScript.prereqs(ResearchTreeScript.TECH_SCANNER) == [ResearchTreeScript.TECH_DEEP_DRILLING], "deep drilling first")
	_check("research_seconds_config", ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_DEEP_DRILLING) == 100.0 and ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_SCANNER) == 150.0 and ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_STOCK_PLANNING) == 50.0, "100 / 150 / 50")


func _run_placement_checks() -> void:
	# Evidence frame: an empty colony, so "0 buildings" is visible next to the HUD.
	_move_camera(BENCH_A_INTERACT)
	await _wait_frames(10)
	await _shot("00_empty_colony")

	_check("place_colony_present", bool(_controller.call("colony_present")), "colony state")
	_check("place_initial_empty", int(_controller.call("building_count")) == 0 and int(_controller.call("next_building_id")) == 1, "empty")

	var first: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH_A_ORIGIN)
	_bench_a = str(first.get("id", ""))
	_check("place_first_ok", bool(first.get("ok", false)) and _bench_a == "building:1", str(first))
	_check("place_counter_advanced", int(_controller.call("next_building_id")) == 2, "next=%d" % int(_controller.call("next_building_id")))
	_check("place_covers_both_cells", str((_controller.call("building_at", BENCH_A_ORIGIN) as Dictionary).get("id", "")) == _bench_a and str((_controller.call("building_at", Vector2i(11, 10)) as Dictionary).get("id", "")) == _bench_a, "footprint 2x1")
	_check("place_interact_cell_empty", (_controller.call("building_at", BENCH_A_INTERACT) as Dictionary).is_empty(), "interaction cell is not part of the footprint")
	_check("place_interact_tile_reported", (_controller.call("building_interact", _bench_a) as Vector2i) == BENCH_A_INTERACT, str(_controller.call("building_interact", _bench_a)))
	_check("place_marks_colony_dirty", bool(_controller.call("colony_modified")), "dirty")

	var overlap: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, Vector2i(11, 10))
	_check("place_overlap_rejected", not bool(overlap.get("ok", false)) and str(overlap.get("error", "")).contains("overlaps"), str(overlap))
	_check("place_overlap_keeps_counter", int(_controller.call("next_building_id")) == 2 and int(_controller.call("building_count")) == 1, "no id burned on rejection")

	var placement_colony: Object = _controller.call("colony_object")
	var generator: Dictionary = placement_colony.call("place_blueprint", BuildingTypesScript.TYPE_BASIC_GENERATOR, Vector2i(18, 10))
	var generator_id: String = str(generator.get("id", ""))
	_check("place_generator_paid_blueprint", bool(generator.get("ok", false)) and generator_id == "building:2"
		and str(_controller.call("building_state_of", generator_id)) == "blueprint"
		and placement_colony.call("build_materials", generator_id) == {"wood.plank": 4}, str(generator))
	_check("remove_generator_keeps_id_monotonic", bool(_controller.call("demolish_building", generator_id))
		and int(_controller.call("next_building_id")) == 3, str(_controller.call("next_building_id")))
	var unknown: Dictionary = _controller.call("place_building", "castle", Vector2i(18, 10))
	_check("place_unknown_rejected", not bool(unknown.get("ok", false)) and str(unknown.get("error", "")).contains("unknown"), str(unknown))

	var second: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH_B_ORIGIN)
	_bench_b = str(second.get("id", ""))
	_check("place_second_ok", bool(second.get("ok", false)) and _bench_b == "building:3", str(second))
	_check("place_buildings_of_type", (_controller.call("building_ids") as Array).size() == 2, str(_controller.call("building_ids")))
	await _wait_frames(3)
	_check("place_view_draws_both", int(_controller.call("drawn_building_count")) == 2, "drawn=%d" % int(_controller.call("drawn_building_count")))
	# Evidence frame: both benches drawn by BuildingView, HUD shows 2 buildings.
	await _shot("01_two_benches_placed")


func _run_demolition_checks() -> void:
	_check("demolish_unknown_false", not bool(_controller.call("demolish_building", "building:999")), "missing id")
	_check("demolish_ok", bool(_controller.call("demolish_building", _bench_b)), "removed")
	_check("demolish_frees_footprint", (_controller.call("building_at", BENCH_B_ORIGIN) as Dictionary).is_empty() and (_controller.call("building_at", Vector2i(15, 10)) as Dictionary).is_empty(), "cells free")
	_check("demolish_keeps_other", int(_controller.call("building_count")) == 1 and str((_controller.call("building_at", BENCH_A_ORIGIN) as Dictionary).get("id", "")) == _bench_a, "bench A intact")

	# Re-placing must not reuse the old id: ids are monotonic for the whole slot.
	var replaced: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH_B_ORIGIN)
	_bench_b = str(replaced.get("id", ""))
	_check("demolish_no_id_reuse", bool(replaced.get("ok", false)) and _bench_b == "building:4", str(replaced))
	_check("demolish_next_id", int(_controller.call("next_building_id")) == 5, "next=%d" % int(_controller.call("next_building_id")))


func _run_research_checks() -> void:
	var available: Array = _controller.call("research_available")
	_check("research_initial_available", available.size() == 1 and str(available[0]) == ResearchTreeScript.TECH_DEEP_DRILLING, str(available))
	_check("research_scanner_gated", not (_controller.call("research_available") as Array).has(ResearchTreeScript.TECH_SCANNER), "prerequisite enforced")

	_controller.call("set_colonist_work_period", 0, WORK_PERIOD)
	_controller.call("select_colonist", 0)
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(BENCH_A_INTERACT))
	await _wait_frames(2)

	var denied: Dictionary = _controller.call("command_selected_research", _bench_a, ResearchTreeScript.TECH_SCANNER)
	_check("research_command_prereq_denied", not bool(denied.get("ok", false)) and str(denied.get("error", "")).contains("not available"), str(denied))

	var command: Dictionary = _controller.call("command_selected_research", _bench_a, ResearchTreeScript.TECH_DEEP_DRILLING)
	_check("research_command_ok", bool(command.get("ok", false)) and (command.get("tile") as Vector2i) == BENCH_A_INTERACT, str(command))
	_check("research_work_kind", str(_controller.call("colonist_work_kind", 0)) == "research", str(_controller.call("colonist_work_kind", 0)))

	var started: bool = await _wait_until(func(): return float(_controller.call("research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING)) > 0.0, 1200)
	var credited: float = float(_controller.call("research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING))
	var cycles: float = credited / WORK_PERIOD
	_check("research_cycle_credits_period", started and credited > 0.0 and absf(cycles - round(cycles)) < 0.0001, "credited=%f cycles=%.2f" % [credited, cycles])
	_check("research_not_unlocked_early", not (_controller.call("research_unlocked") as Array).has(ResearchTreeScript.TECH_DEEP_DRILLING), "still in progress")
	# Evidence frame: colonist anchored at the bench, HUD showing live progress.
	_move_camera(BENCH_A_INTERACT)
	await _wait_frames(10)
	await _shot("02_research_in_progress")

	# Walking away cancels the command; accumulated progress is kept, not reset.
	var before_leave: float = float(_controller.call("research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING))
	_controller.call("command_selected_move", ExplorationScript.tile_center_world(Vector2i(30, 30)))
	await _wait_frames(20)
	_check("research_leave_cancels", str(_controller.call("colonist_work_kind", 0)) == "" and not bool((_controller.call("colonist_research_target", 0) as Dictionary).get("has_target", true)), "command cleared")
	_check("research_progress_kept", absf(float(_controller.call("research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING)) - before_leave) < 0.0001, "%.3f kept" % before_leave)

	# Finish the node through the same state API the cycle uses.
	var remaining: float = ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_DEEP_DRILLING) - float(_controller.call("research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING))
	var finished: Dictionary = _controller.call("debug_credit_research", ResearchTreeScript.TECH_DEEP_DRILLING, remaining)
	_check("research_completion_reported", bool(finished.get("ok", false)) and bool(finished.get("completed", false)), str(finished))
	_check("research_unlocked", (_controller.call("research_unlocked") as Array) == [ResearchTreeScript.TECH_DEEP_DRILLING], str(_controller.call("research_unlocked")))
	_check("research_progress_clamped", absf(float(_controller.call("research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING)) - ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_DEEP_DRILLING)) < 0.0001, "clamped to required")
	_check("research_scanner_now_available", (_controller.call("research_available") as Array) == [ResearchTreeScript.TECH_SCANNER], str(_controller.call("research_available")))

	var repeat: Dictionary = _controller.call("command_selected_research", _bench_a, ResearchTreeScript.TECH_DEEP_DRILLING)
	_check("research_repeat_rejected", not bool(repeat.get("ok", false)), str(repeat))

	# Second colonist, second bench, second node: the same machinery, one tech.
	_controller.call("set_colonist_work_period", 1, WORK_PERIOD)
	_controller.call("select_colonist", 1)
	_controller.call("teleport_colonist", 1, ExplorationScript.tile_center_world(BENCH_B_INTERACT))
	await _wait_frames(2)
	var scanner_cmd: Dictionary = _controller.call("command_selected_research", _bench_b, ResearchTreeScript.TECH_SCANNER)
	_check("research_scanner_command_ok", bool(scanner_cmd.get("ok", false)), str(scanner_cmd))
	var scanner_started: bool = await _wait_until(func(): return float(_controller.call("research_seconds", ResearchTreeScript.TECH_SCANNER)) > 0.0, 1200)
	_check("research_scanner_cycle_credits", scanner_started, "progress=%.3f" % float(_controller.call("research_seconds", ResearchTreeScript.TECH_SCANNER)))
	var scanner_left: float = ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_SCANNER) - float(_controller.call("research_seconds", ResearchTreeScript.TECH_SCANNER))
	_controller.call("debug_credit_research", ResearchTreeScript.TECH_SCANNER, scanner_left)
	var unlocked: Array = _controller.call("research_unlocked")
	_check("research_both_unlocked", unlocked.size() == 2 and str(unlocked[0]) == ResearchTreeScript.TECH_DEEP_DRILLING and str(unlocked[1]) == ResearchTreeScript.TECH_SCANNER, str(unlocked))
	_check("research_none_left", (_controller.call("research_available") as Array).is_empty(), str(_controller.call("research_available")))

	# Demolition must not roll research back.
	_controller.call("demolish_building", _bench_b)
	_check("research_survives_demolition", (_controller.call("research_unlocked") as Array).size() == 2, "unlocked kept")
	_controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH_B_ORIGIN)
	_bench_b = str((_controller.call("building_at", BENCH_B_ORIGIN) as Dictionary).get("id", ""))
	_check("research_bench_replaced_new_id", _bench_b == "building:5", _bench_b)

	# Evidence screenshot: bench, colonist and the HUD research readout together.
	_move_camera(BENCH_A_INTERACT)
	await _wait_frames(20)
	await _shot("03_both_research_unlocked")


func _run_colony_validation_checks() -> void:
	var base: Dictionary = _valid_colony_payload()
	var probe: Object = ColonyStateScript.new()
	_check("colony_valid_payload_accepted", bool(probe.call("deserialize", base)), "baseline")

	_check("colony_missing_schema_rejected", not _colony_accepts(_mutated(base, "schema_version", null)))
	# The unsupported case is expressed relative to the constant: a literal would
	# silently become a positive test after the next schema bump, which has
	# already happened twice (cargo, then the MVP-03-A lifecycle).
	_check("colony_bad_schema_rejected", not _colony_accepts(_mutated(base, "schema_version", ColonyStateScript.SCHEMA_VERSION + 1)))
	_check("colony_current_schema_accepted", _colony_accepts(base), "v%d is the current version" % ColonyStateScript.SCHEMA_VERSION)
	_check("colony_string_schema_rejected", not _colony_accepts(_mutated(base, "schema_version", "1")))
	_check("colony_zero_next_id_rejected", not _colony_accepts(_mutated(base, "next_building_id", 0)))
	_check("colony_string_next_id_rejected", not _colony_accepts(_mutated(base, "next_building_id", "2")))
	_check("colony_id_rollback_rejected", not _colony_accepts(_mutated(base, "next_building_id", 1)), "counter must stay ahead of used ids")
	_check("colony_duplicate_id_rejected", not _colony_accepts(_mutated(base, "buildings", _buildings_two_same_id())))
	_check("colony_overlap_rejected", not _colony_accepts(_mutated(base, "buildings", _buildings_overlap())))
	_check("colony_unknown_type_rejected", not _colony_accepts(_mutated(base, "buildings", [{"id": "building:1", "type": "castle", "x": 0, "y": 0}])))
	_check("colony_bad_id_format_rejected", not _colony_accepts(_mutated(base, "buildings", [{"id": "bench-1", "type": BuildingTypesScript.TYPE_RESEARCH_BENCH, "x": 0, "y": 0}])))
	_check("colony_fractional_coord_rejected", not _colony_accepts(_mutated(base, "buildings", [{"id": "building:1", "type": BuildingTypesScript.TYPE_RESEARCH_BENCH, "x": 1.5, "y": 0}])))
	_check("colony_coord_overflow_rejected", not _colony_accepts(_mutated(base, "buildings", [{"id": "building:1", "type": BuildingTypesScript.TYPE_RESEARCH_BENCH, "x": 3000000000, "y": 0}])))
	_check("colony_unknown_tech_rejected", not _colony_accepts(_mutated(base, "research", _research_state(["plasma"]))), "unlocked has to name a known node")
	_check("colony_unknown_progress_key_rejected", not _colony_accepts(_mutated(base, "research", _research_state([], {"plasma": 1.0}))), "progress has to name a known node")
	_check("colony_negative_progress_rejected", not _colony_accepts(_mutated(base, "research", _research_state([], {ResearchTreeScript.TECH_DEEP_DRILLING: -1.0}))))
	_check("colony_nan_progress_rejected", not _colony_accepts(_mutated(base, "research", _research_state([], {ResearchTreeScript.TECH_DEEP_DRILLING: NAN}))))
	_check("colony_inf_progress_rejected", not _colony_accepts(_mutated(base, "research", _research_state([], {ResearchTreeScript.TECH_DEEP_DRILLING: INF}))))

	# Mandatory research rows cannot be truncated. Unstarted manual-only projects
	# are intentionally sparse; omission must never grant progress or unlock them.
	for tech_id in ResearchTreeScript.all_ids():
		var tech: String = str(tech_id)
		var missing: Dictionary = _research_without(tech)
		if ResearchTreeScript.is_manual_only(tech):
			var manual_probe: Object = ColonyStateScript.new()
			var loaded: bool = manual_probe.call("deserialize", _mutated(base, "research", missing))
			var false_unlock := missing.duplicate(true)
			false_unlock["unlocked"] = [tech]
			var refused: String = _colony_error(_mutated(base, "research", false_unlock))
			_check("colony_missing_progress_%s" % tech, loaded
				and is_zero_approx(float(manual_probe.call("progress_of", tech)))
				and not bool(manual_probe.call("is_unlocked", tech))
				and refused.contains("unlocked without the required progress"), refused)
		else:
			var missing_err: String = _colony_error(_mutated(base, "research", missing))
			_check("colony_missing_progress_%s" % tech, missing_err.contains("missing '%s'" % tech), missing_err)

	# The unlocked/progress relation has to hold both ways.
	var no_progress: String = _colony_error(_mutated(base, "research", _research_state([ResearchTreeScript.TECH_DEEP_DRILLING], {ResearchTreeScript.TECH_DEEP_DRILLING: 0.0})))
	_check("colony_unlock_without_progress_rejected", no_progress.contains("unlocked without the required progress"), no_progress)
	var no_prereq: String = _colony_error(_mutated(base, "research", _research_state([ResearchTreeScript.TECH_SCANNER], {ResearchTreeScript.TECH_SCANNER: ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_SCANNER)})))
	_check("colony_scanner_without_prereq_rejected", no_prereq.contains("without its prerequisite"), no_prereq)
	var locked_full: String = _colony_error(_mutated(base, "research", _research_state([], {ResearchTreeScript.TECH_DEEP_DRILLING: ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_DEEP_DRILLING)})))
	_check("colony_locked_full_progress_rejected", locked_full.contains("has full progress but is not unlocked"), locked_full)
	var locked_over: String = _colony_error(_mutated(base, "research", _research_state([], {ResearchTreeScript.TECH_DEEP_DRILLING: ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_DEEP_DRILLING) + 1.5})))
	_check("colony_locked_over_progress_rejected", locked_over.contains("has full progress but is not unlocked"), locked_over)

	# A node cannot accumulate even part of a second before its prerequisites are
	# unlocked: add_research_seconds() checks prereqs_met() before crediting work.
	# Check a tiny amount too, so the rule is about any progress, not about a
	# second threshold that happens to sit below the completion value.
	var locked_partial: String = _colony_error(_mutated(base, "research", _research_state([], {ResearchTreeScript.TECH_SCANNER: 1.0})))
	_check("colony_locked_partial_progress_rejected", locked_partial.contains("has progress but its prerequisite is not unlocked"), locked_partial)
	var locked_tiny: String = _colony_error(_mutated(base, "research", _research_state([], {ResearchTreeScript.TECH_SCANNER: 0.001})))
	_check("colony_locked_tiny_progress_rejected", locked_tiny.contains("has progress but its prerequisite is not unlocked"), locked_tiny)

	# ...while the legal neighbours of those boundaries still pass, so the new rule
	# cannot be "reject anything that looks odd".
	_check("colony_locked_near_full_accepted", _colony_accepts(_mutated(base, "research", _research_state([], {ResearchTreeScript.TECH_DEEP_DRILLING: ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_DEEP_DRILLING) - 0.001}))), "just below the configured requirement")
	_check("colony_unlocked_full_accepted", _colony_accepts(_mutated(base, "research", _research_state([ResearchTreeScript.TECH_DEEP_DRILLING], {ResearchTreeScript.TECH_DEEP_DRILLING: ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_DEEP_DRILLING)}))), "finished node")
	_check("colony_partial_progress_accepted", _colony_accepts(_mutated(base, "research", _research_state([], {ResearchTreeScript.TECH_DEEP_DRILLING: 1.25}))), "1.25s is legal")
	# The mirror case: partially researched scanner is legal once deep drilling is
	# unlocked. Without this, the new rule could be over-tightened into "a locked
	# node can never hold progress", which would reject normal play.
	_check("colony_unlocked_prereq_partial_progress_accepted", _colony_accepts(_mutated(base, "research", _research_state(
		[ResearchTreeScript.TECH_DEEP_DRILLING],
		{ResearchTreeScript.TECH_DEEP_DRILLING: ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_DEEP_DRILLING), ResearchTreeScript.TECH_SCANNER: 1.0}
	))), "scanner 1.0s after deep drilling unlocked")
	_check("colony_deposits_missing_rejected", not _colony_accepts(_mutated(base, "underground_deposits", null)))
	_check("colony_deposits_nonempty_rejected", not _colony_accepts(_mutated(base, "underground_deposits", [{"deposit_id": "x"}])))
	_check("colony_not_an_object_rejected", not bool(probe.call("deserialize", [1, 2, 3])), "array")

	# A rejected payload must not damage the instance that already holds data.
	var keeper: Object = ColonyStateScript.new()
	keeper.call("deserialize", base)
	var ids_before: Array = keeper.call("building_ids")
	var next_before: int = int(keeper.get("next_building_id"))
	keeper.call("deserialize", _mutated(base, "buildings", _buildings_overlap()))
	_check("colony_reject_keeps_state", keeper.call("building_ids") == ids_before and int(keeper.get("next_building_id")) == next_before, "state kept")


## The surface ore layer must keep working through the same save file the colony
## now lives in.
func _run_surface_coexistence_checks() -> void:
	_controller.call("select_colonist", 1)
	_controller.call("set_colonist_work_period", 1, WORK_PERIOD)
	_controller.call("teleport_colonist", 1, ExplorationScript.tile_center_world(IRON_TILE + Vector2i(1, 0)))
	await _wait_frames(2)
	_check("coexist_ore_visible", bool(_controller.call("is_mineable_ore", IRON_TILE)), str(_controller.call("surface_ore_info", IRON_TILE)))
	var mined: bool = bool(_controller.call("command_selected_mine", IRON_TILE))
	var mined_ok: bool = await _wait_until(func(): return int((_controller.call("surface_ore_info", IRON_TILE) as Dictionary).get("remaining", -1)) == 2, 1200)
	_check("coexist_mine_one_unit", mined and mined_ok, str(_controller.call("surface_ore_info", IRON_TILE)))
	var info: Dictionary = _controller.call("surface_ore_info", IRON_TILE)
	_check("coexist_pile_created", int(info.get("ground_count", -1)) == 1 and int(info.get("ground_id", -1)) == SurfaceOreScript.ORE_IRON, str(info))


func _run_persistence_checks() -> void:
	var slot: String = str(_controller.call("session_slot"))
	_check("save_session_slot", slot == FULL_SLOT, slot)
	_check("save_colony_dirty_before", bool(_controller.call("colony_modified")), "dirty")
	var expected_exploration: Dictionary = _controller.call("_serialize_fog")
	_check("save_ok", bool(_controller.call("save_slot", slot)), str(_controller.call("last_save_error")))
	_check("save_clears_colony_dirty", not bool(_controller.call("colony_modified")), "clean")

	var raw: Dictionary = _read_raw_slot(slot)
	_check("save_root_version_current", int(raw.get("version", -1)) == WorldSaveScript.VERSION, "version=%s expected=%d" % [str(raw.get("version")), WorldSaveScript.VERSION])
	_check("save_surface_version_kept", int(raw.get("surface_resource_generator_version", -1)) == 1, "surface=1")
	_check("save_has_colony_state", raw.get("colony_state") is Dictionary, "colony_state present")
	var colony: Dictionary = raw.get("colony_state", {})
	_check("save_colony_schema", int(colony.get("schema_version", -1)) == ColonyStateScript.SCHEMA_VERSION, "schema=1")
	_check("save_colony_buildings", (colony.get("buildings", []) as Array).size() == 2, "2 benches")
	_check("save_colony_next_id", int(colony.get("next_building_id", -1)) == 6, "next=6")
	_check("save_colony_unlocked", (colony.get("research", {}).get("unlocked", []) as Array).size() == 2, str(colony.get("research", {}).get("unlocked", [])))
	_check("save_colony_progress", absf(float(colony.get("research", {}).get("progress", {}).get(ResearchTreeScript.TECH_DEEP_DRILLING, -1.0)) - ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_DEEP_DRILLING)) < 0.0001, "deep drilling completed at current requirement")
	_check("save_colony_deposits_empty", (colony.get("underground_deposits", [null]) as Array).is_empty(), "02C-A keeps the ledger empty")
	_check("save_chunks_present", (raw.get("modified_chunks", []) as Array).size() >= 1, "%d chunks" % (raw.get("modified_chunks", []) as Array).size())
	var saved_exploration: Dictionary = raw.get("exploration", {})
	var fog_probe: Object = ExplorationScript.new()
	_check("save_exploration_current_roundtrip",
		int(saved_exploration.get("version", -1)) == ExplorationScript.V4_STATE_VERSION
		and bool(fog_probe.call("deserialize", saved_exploration))
		and fog_probe.call("serialize") == expected_exploration
		and fog_probe.call("get_remembered_ore", Vector2i(2, 3)) == {"ore_id": 1, "ore_remaining": 2, "ground_id": 1, "ground_count": 1},
		"ordinary exploration and observed surface ore preserved")

	var reloaded: Object = WorldSaveScript.new(slot)
	var result: Dictionary = reloaded.call("load_world")
	_check("reload_ok", bool(result.get("ok", false)), str(result.get("error", "")))
	_check("reload_no_migration", int(result.get("migrated_from_version", -1)) == 0, "native v3")
	var loaded_colony: Variant = result.get("colony_state", null)
	_check("reload_colony_instance", loaded_colony is Object, "ColonyState returned")
	if loaded_colony is Object:
		var c: Object = loaded_colony
		_check("reload_building_ids", c.call("building_ids") == _controller.call("building_ids"), str(c.call("building_ids")))
		_check("reload_next_id", int(c.get("next_building_id")) == 6, "next=6")
		_check("reload_research", (c.call("unlocked_ids") as Array).size() == 2 and absf(float(c.call("progress_of", ResearchTreeScript.TECH_DEEP_DRILLING)) - ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_DEEP_DRILLING)) < 0.0001, "research restored")
		_check("reload_interact_tile", (c.call("building_interact_tile", _bench_a) as Vector2i) == BENCH_A_INTERACT, str(c.call("building_interact_tile", _bench_a)))


## A corrupt slot must not damage the running session. Startup failure is covered
## by broken-start; this is the "player picks a bad save mid-game" path, which
## takes a different branch (load_slot instead of _bind_initial_session).
func _run_rejected_load_checks() -> void:
	var ids_before: Array = _controller.call("building_ids")
	var next_before: int = int(_controller.call("next_building_id"))
	var unlocked_before: Array = _controller.call("research_unlocked")
	var slot_before: String = str(_controller.call("session_slot"))

	# Duplicate one building id: legal JSON, illegal colony state.
	var corrupt: Dictionary = _read_raw_slot(slot_before)
	_check("reject_source_slot_readable", not corrupt.is_empty(), "source slot %s" % slot_before)
	var colony: Dictionary = (corrupt.get("colony_state", {}) as Dictionary).duplicate(true)
	var buildings: Array = (colony.get("buildings", []) as Array).duplicate(true)
	if not buildings.is_empty():
		buildings.append((buildings[0] as Dictionary).duplicate(true))
	colony["buildings"] = buildings
	corrupt["colony_state"] = colony
	_clear_slot(REJECT_SLOT)
	_check("reject_slot_written", _write_raw_slot(REJECT_SLOT, corrupt), "corrupt v3")
	var hash_before: String = _slot_hash(REJECT_SLOT)

	var rejected: Dictionary = _controller.call("load_slot", REJECT_SLOT)
	_check("reject_load_fails", not bool(rejected.get("ok", true)), str(rejected.get("error", "")))
	_check("reject_load_names_rule", str(rejected.get("error", "")).contains("duplicate building id"), str(rejected.get("error", "")))
	_check("reject_slot_not_rewritten", _slot_hash(REJECT_SLOT) == hash_before, "sha256 unchanged")
	_check("reject_session_slot_kept", str(_controller.call("session_slot")) == slot_before, str(_controller.call("session_slot")))
	_check("reject_buildings_kept", _controller.call("building_ids") == ids_before, str(_controller.call("building_ids")))
	_check("reject_next_id_kept", int(_controller.call("next_building_id")) == next_before, "next=%d" % int(_controller.call("next_building_id")))
	_check("reject_research_kept", _controller.call("research_unlocked") == unlocked_before, str(_controller.call("research_unlocked")))
	# The refused slot must not wedge the session the player is already in.
	_check("reject_session_still_saves", bool(_controller.call("save_slot", slot_before)), str(_controller.call("last_save_error")))


func _run_migration_checks() -> void:
	var chunk: Object = ChunkGeneratorScript.generate(Vector2i(0, 0))
	var local := Vector2i(3, 3)
	chunk.call("set_tile", local, 4)
	chunk.call("mine_one_unit", local)
	var v2_record: Dictionary = chunk.call("serialize_v3_compat")
	var terrain_hash: String = chunk.call("hash_tiles")
	var ore_before: Dictionary = {
		"ore_id": int(chunk.call("get_surface_ore_id", local)),
		"remaining": int(chunk.call("get_surface_ore_remaining", local)),
		"ground_id": int(chunk.call("get_ground_ore_id", local)),
		"ground_count": int(chunk.call("get_ground_ore_count", local)),
	}

	var v2_payload: Dictionary = {
		"format": "uf_world", "version": 2, "generator_version": 1,
		"surface_resource_generator_version": 1,
		"seed": ChunkCoordsScript.SEED, "chunk_size": ChunkCoordsScript.CHUNK_SIZE,
		"tile_size": ChunkCoordsScript.TILE_SIZE, "ecs_backend": "vecs",
		"camera_chunk": [0, 0], "world_time": 0.0, "ecs_snapshot": {},
		"modified_chunks": [v2_record],
		"exploration": {"version": 2, "cells": [[4, 5, 2, 1, 3, 0, 0], [-2, -3, 1, 0, 0, 2, 1]]},
	}
	_clear_slot(MIGRATE_SLOT)
	_check("migrate_v2_slot_written", _write_raw_slot(MIGRATE_SLOT, v2_payload), "raw v2")
	var v2_ws: Object = WorldSaveScript.new(MIGRATE_SLOT)
	var v2_result: Dictionary = v2_ws.call("load_world")
	_check("migrate_v2_load_ok", bool(v2_result.get("ok", false)), str(v2_result.get("error", "")))
	_check("migrate_v2_reports_version", int(v2_result.get("migrated_from_version", -1)) == 2, "migrated from 2")
	var migrated_colony: Variant = v2_result.get("colony_state", null)
	_check("migrate_v2_empty_colony", migrated_colony is Object and int((migrated_colony as Object).call("building_count")) == 0 and int((migrated_colony as Object).get("next_building_id")) == 1, "empty colony")
	var v2_chunk: Object = v2_ws.call("load_modified_chunk", ChunkCoordsScript.chunk_key(Vector2i(0, 0)))
	_check("migrate_v2_terrain_kept", v2_chunk != null and str((v2_chunk as Object).call("hash_tiles")) == terrain_hash, "terrain tiles preserved")
	if v2_chunk != null:
		_check("migrate_v2_ore_kept", int((v2_chunk as Object).call("get_surface_ore_id", local)) == int(ore_before["ore_id"]) and int((v2_chunk as Object).call("get_surface_ore_remaining", local)) == int(ore_before["remaining"]), "surface ore preserved")
		_check("migrate_v2_pile_kept", int((v2_chunk as Object).call("get_ground_ore_id", local)) == int(ore_before["ground_id"]) and int((v2_chunk as Object).call("get_ground_ore_count", local)) == int(ore_before["ground_count"]), "ground pile preserved")
	_check("migrate_v2_exploration_kept", int((v2_result.get("exploration", {}) as Dictionary).get("version", -1)) == 2 and ((v2_result.get("exploration", {}) as Dictionary).get("cells", []) as Array).size() == 2, "exploration preserved")

	var rewritten: bool = bool(v2_ws.call("save_world", Vector2i(0, 0), 0.0, {}, [], v2_result.get("exploration", {}), migrated_colony))
	_check("migrate_v2_resave_ok", rewritten, str(v2_ws.call("last_save_error")))
	var v3_raw: Dictionary = _read_raw_slot(MIGRATE_SLOT)
	_check("migrate_v2_resave_is_current", int(v3_raw.get("version", -1)) == WorldSaveScript.VERSION, "version=%d" % int(v3_raw.get("version", -1)))
	_check("migrate_v2_resave_has_colony", v3_raw.get("colony_state") is Dictionary, "colony_state written")
	var v3_reload: Object = WorldSaveScript.new(MIGRATE_SLOT)
	var v3_result: Dictionary = v3_reload.call("load_world")
	_check("migrate_v2_reload_ok", bool(v3_result.get("ok", false)), str(v3_result.get("error", "")))
	var v3_chunk: Object = v3_reload.call("load_modified_chunk", ChunkCoordsScript.chunk_key(Vector2i(0, 0)))
	_check("migrate_v2_resave_ore_kept", v3_chunk != null and int((v3_chunk as Object).call("get_surface_ore_remaining", local)) == int(ore_before["remaining"]), "ore still there after resave")

	# Version 1: no resource channels, 3-field exploration. Both must migrate.
	var v1_record: Dictionary = v2_record.duplicate(true)
	for key in ["surface_ore_ids_b64", "surface_ore_remaining_b64", "ground_ore_ids_b64", "ground_ore_counts_b64"]:
		v1_record.erase(key)
	var v1_payload: Dictionary = v2_payload.duplicate(true)
	v1_payload["version"] = 1
	v1_payload.erase("surface_resource_generator_version")
	v1_payload["modified_chunks"] = [v1_record]
	v1_payload["exploration"] = {"version": 1, "cells": [[4, 5, 2], [-2, -3, 1]]}
	_clear_slot(LEGACY_SLOT)
	_check("migrate_v1_slot_written", _write_raw_slot(LEGACY_SLOT, v1_payload), "raw v1")
	var v1_ws: Object = WorldSaveScript.new(LEGACY_SLOT)
	var v1_result: Dictionary = v1_ws.call("load_world")
	_check("migrate_v1_load_ok", bool(v1_result.get("ok", false)), str(v1_result.get("error", "")))
	_check("migrate_v1_reports_version", int(v1_result.get("migrated_from_version", -1)) == 1, "migrated from 1")
	var v1_colony: Variant = v1_result.get("colony_state", null)
	_check("migrate_v1_empty_colony", v1_colony is Object and int((v1_colony as Object).call("building_count")) == 0, "empty colony")
	var v1_chunk: Object = v1_ws.call("load_modified_chunk", ChunkCoordsScript.chunk_key(Vector2i(0, 0)))
	_check("migrate_v1_terrain_kept", v1_chunk != null and str((v1_chunk as Object).call("hash_tiles")) == terrain_hash, "terrain tiles preserved")
	var generated: Object = ChunkGeneratorScript.generate(Vector2i(0, 0))
	_check("migrate_v1_channels_rebuilt", v1_chunk != null and (v1_chunk as Object).surface_ore_ids == generated.surface_ore_ids and (v1_chunk as Object).ground_ore_counts == generated.ground_ore_counts, "deterministic rebuild")
	_check("migrate_v1_exploration_legacy", int((v1_result.get("exploration", {}) as Dictionary).get("version", -1)) == 1, "v1 payload passed through for the caller to migrate")
	var v1_rewritten: bool = bool(v1_ws.call("save_world", Vector2i(0, 0), 0.0, {}, [], v1_result.get("exploration", {}), v1_colony))
	_check("migrate_v1_resave_ok", v1_rewritten, str(v1_ws.call("last_save_error")))
	var v1_raw: Dictionary = _read_raw_slot(LEGACY_SLOT)
	# This legacy fixture contains terrain only. Current serialization correctly
	# uses v4 for ordinary plant codes and v5 only for extended plant codes.
	var rewritten_exploration: Dictionary = v1_raw.get("exploration", {})
	var restored_fog := ExplorationScript.new()
	_check("migrate_v1_resave_is_current",
		int(v1_raw.get("version", -1)) == WorldSaveScript.VERSION
		and int(rewritten_exploration.get("version", -1)) == ExplorationScript.V4_STATE_VERSION
		and restored_fog.deserialize(rewritten_exploration)
		and restored_fog.serialize().get("cells", []) == [[-2, -3, 1, 0, 0, 0, 0, 0, 0], [4, 5, 2, 0, 0, 0, 0, 0, 0]],
		"ordinary terrain memory normalised without inventing cells")


func _run_save_failure_checks() -> void:
	_check("fail_start_new_world", bool(_controller.call("start_new_world", FAIL_SLOT)), str(_controller.call("last_switch_error")))
	var placed: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, Vector2i(20, 20))
	_check("fail_place_before_save", bool(placed.get("ok", false)), str(placed))
	var count_before: int = int(_controller.call("building_count"))

	# Occupy the destination path so the atomic rename cannot succeed. A previous
	# run may have left a real file there; a directory cannot replace it in place.
	var slot_dir: String = "user://saves/%s" % FAIL_SLOT
	DirAccess.make_dir_recursive_absolute(slot_dir)
	var blocked_path: String = "%s/world.json" % slot_dir
	if FileAccess.file_exists(blocked_path):
		DirAccess.remove_absolute(blocked_path)
	var blocked: bool = DirAccess.make_dir_recursive_absolute(blocked_path) == OK
	_check("fail_failure_injected", blocked, "world.json is now a directory")
	print("[EXPECTED_FAILURE_INJECTION] slot %s world.json is a directory; the save error below is deliberate" % FAIL_SLOT)
	var saved: bool = bool(_controller.call("save_slot", FAIL_SLOT))
	_check("fail_save_returns_false", not saved, str(_controller.call("last_save_error")))
	_check("fail_error_is_rename", str(_controller.call("last_save_error")).contains("rename error"), str(_controller.call("last_save_error")))
	_check("fail_buildings_kept", int(_controller.call("building_count")) == count_before, "buildings kept")
	_check("fail_colony_still_dirty", bool(_controller.call("colony_modified")), "dirty kept")

	DirAccess.remove_absolute(blocked_path)
	var retried: bool = bool(_controller.call("save_slot", FAIL_SLOT))
	_check("fail_retry_ok", retried, str(_controller.call("last_save_error")))
	_check("fail_retry_clears_dirty", not bool(_controller.call("colony_modified")), "clean after success")
	var raw: Dictionary = _read_raw_slot(FAIL_SLOT)
	_check("fail_retry_wrote_colony", (raw.get("colony_state", {}).get("buildings", []) as Array).size() == count_before, "retry wrote the same state")


# ------------------------------------------------- MVP-03-A build loop

## The first playable build loop, at the data level: menu -> choose a type ->
## preview -> blueprint -> refused overlap -> save -> reload, still a blueprint.
##
## Every claim in MVP-03-A is paired with its control: a finished wall sits next
## to the fresh blueprint so "a blueprint is not a finished building" is proven by
## two records in the same world rather than by one record and an assumption.
func _run_architect_checks() -> void:
	_clear_slot(ARCH_SLOT)
	var started: bool = bool(_controller.call("start_new_world", ARCH_SLOT))
	_check("arch_world_started", started, "fresh world for the build loop")
	await _wait_frames(20)

	# --- menu ------------------------------------------------------------
	_controller.call("toggle_architect")
	var status: Dictionary = _controller.call("architect_status")
	_check("arch_menu_opens",
		bool(status.get("active", false)) and str(status.get("state", "")) == "menu",
		str(status.get("state", "")))
	_check("arch_menu_categories",
		(status.get("categories", []) as Array) == ["structure", "function", "zones"],
		str(status.get("categories", [])))
	var structure_rows: Array = status.get("rows", [])
	var structure_ids: Array = []
	var structure_by_id: Dictionary = {}
	for row in structure_rows:
		var id: String = str(row.get("type_id", ""))
		structure_ids.append(id)
		structure_by_id[id] = row
	_check("arch_menu_structure_rows", structure_ids == BuildingTypesScript.types_in_category("structure"), str(structure_ids))
	# The row cost has to be the blueprint's real bill, otherwise the player plans
	# against a number the build never asks for. Identify the actual type, not a
	# position which changes as new buildings are registered.
	var door: Dictionary = structure_by_id.get(BuildingTypesScript.TYPE_WOOD_DOOR, {})
	var wall: Dictionary = structure_by_id.get(BuildingTypesScript.TYPE_WOOD_WALL, {})
	_check("arch_menu_row_shows_bill", door.get("cost", "") == "3 wood  5s" and wall.get("cost", "") == "2 wood  4s", str([door, wall]))
	_check("arch_menu_marks_wall_and_door", bool(wall.get("blocks_movement", false))
		and not bool(door.get("blocks_movement", true)), "wall blocks, door passes")

	var switched: String = str(_controller.call("set_architect_category", "function"))
	var function_rows: Array = (_controller.call("architect_status") as Dictionary).get("rows", [])
	var function_ids: Array = []
	var function_by_id: Dictionary = {}
	for row in function_rows:
		var id: String = str(row.get("type_id", ""))
		function_ids.append(id)
		function_by_id[id] = row
	var bed_row: Dictionary = function_by_id.get(BuildingTypesScript.TYPE_WOOD_BED, {})
	var store_row: Dictionary = function_by_id.get(BuildingTypesScript.TYPE_WOOD_STOREHOUSE, {})
	_check("arch_menu_switches_category", switched == "function"
		and function_ids == BuildingTypesScript.types_in_category("function")
		and bed_row.get("cost", "") == "6 wood  8s"
		and str(store_row.get("cost", "")).contains("4 plank"), "%s rows=%s" % [switched, str(function_ids)])
	# Back to Structure so the screenshot and the next choice match what a player
	# sees when they open the menu for the first time.
	_controller.call("set_architect_category", "structure")
	_move_camera(ARCH_START_TILE)
	await _wait_frames(2)
	await _shot("06_architect_menu")

	# --- choose + preview -------------------------------------------------
	# Pinning the cursor is how a headless run drives the preview: the real mouse
	# is not there, and the pinned tile takes exactly the same code path.
	_controller.call("set_architect_cursor", ARCH_START_TILE)
	var chosen: Dictionary = _controller.call("choose_building", BuildingTypesScript.TYPE_WOOD_WALL)
	var placing_status: Dictionary = _controller.call("architect_status")
	_check("arch_choose_wall_enters_placing",
		bool(chosen.get("ok", false))
		and str(placing_status.get("state", "")) == "placing"
		and str(placing_status.get("type_id", "")) == BuildingTypesScript.TYPE_WOOD_WALL,
		str(chosen))
	await _wait_frames(3)
	var preview: Dictionary = _controller.call("preview_report")
	_check("arch_preview_legal",
		bool(preview.get("drawn", false)) and bool(preview.get("valid", false))
		and int(preview.get("cells", 0)) == 1
		and (preview.get("origin") as Vector2i) == ARCH_START_TILE
		and str(preview.get("error", "")) == "",
		str(preview))
	_move_camera(ARCH_START_TILE)
	await _wait_frames(2)
	await _shot("07_architect_preview")

	# --- place a blueprint -------------------------------------------------
	var placed: Dictionary = _controller.call("place_blueprint_at", ARCH_START_TILE)
	var wall_id: String = str(placed.get("id", ""))
	_check("arch_blueprint_placed",
		bool(placed.get("ok", false)) and wall_id == "building:1", str(placed))
	_check("arch_blueprint_is_blueprint",
		str(_controller.call("building_state_of", wall_id)) == "blueprint",
		str(_controller.call("building_state_of", wall_id)))
	_check("arch_blueprint_is_listed_as_blueprint",
		(_controller.call("blueprint_ids") as Array).has(wall_id),
		str(_controller.call("blueprint_ids")))
	_check("arch_blueprint_blocks_nothing",
		not bool(_controller.call("tile_blocks_movement", ARCH_START_TILE)),
		"a foundation cannot wall anyone in")
	_check("arch_blueprint_owes_its_bill",
		int((_controller.call("building_missing_materials", wall_id) as Dictionary).get("wood.log", 0)) == 2
		and int((_controller.call("building_delivered_materials", wall_id) as Dictionary).get("wood.log", -1)) == 0,
		str(_controller.call("building_missing_materials", wall_id)))
	_check("arch_blueprint_progress_is_zero",
		float(_controller.call("building_construction_fraction", wall_id)) == 0.0,
		str(_controller.call("building_construction_fraction", wall_id)))

	# --- illegal spot ------------------------------------------------------
	var overlap: Dictionary = _controller.call("place_blueprint_at", ARCH_OVERLAP_TILE)
	_check("arch_overlap_refused",
		not bool(overlap.get("ok", false))
		and str(overlap.get("error", "")).contains("overlaps"),
		str(overlap))
	_check("arch_overlap_places_nothing",
		int(_controller.call("building_count")) == 1, "still one record")
	await _wait_frames(3)
	var blocked: Dictionary = _controller.call("preview_report")
	_check("arch_preview_reports_the_refusal",
		bool(blocked.get("drawn", false)) and not bool(blocked.get("valid", false))
		and str(blocked.get("error", "")).contains("overlaps"),
		str(blocked))
	await _shot("08_architect_blueprint")

	# --- a blueprint is not usable ----------------------------------------
	var bench_choice: Dictionary = _controller.call("choose_building", BuildingTypesScript.TYPE_RESEARCH_BENCH)
	_check("arch_choose_bench", bool(bench_choice.get("ok", false)), str(bench_choice))
	var bench_placed: Dictionary = _controller.call("place_blueprint_at", ARCH_BENCH_TILE)
	var bench_bp_id: String = str(bench_placed.get("id", ""))
	_check("arch_bench_blueprint_placed",
		bool(bench_placed.get("ok", false)) and bench_bp_id == "building:2", str(bench_placed))
	_controller.call("select_colonist", 0)
	var bench_research: Dictionary = _controller.call(
		"command_selected_research", bench_bp_id, ResearchTreeScript.TECH_DEEP_DRILLING)
	_check("arch_bench_blueprint_not_usable",
		not bool(bench_research.get("ok", false))
		and str(bench_research.get("error", "")).contains("not finished"),
		str(bench_research))

	# --- control: a finished building in the same world --------------------
	var finished: Dictionary = _controller.call(
		"place_building", BuildingTypesScript.TYPE_WOOD_WALL, ARCH_FINISHED_TILE)
	var finished_id: String = str(finished.get("id", ""))
	_check("arch_finished_control_placed",
		bool(finished.get("ok", false))
		and str(_controller.call("building_state_of", finished_id)) == "complete",
		str(finished))
	_check("arch_finished_wall_blocks",
		bool(_controller.call("tile_blocks_movement", ARCH_FINISHED_TILE)),
		"control: a finished wall blocks")
	_check("arch_blueprint_differs_from_finished",
		str(_controller.call("building_state_of", wall_id)) == "blueprint"
		and str(_controller.call("building_state_of", finished_id)) == "complete"
		and not bool(_controller.call("tile_blocks_movement", ARCH_START_TILE)),
		"blueprint %s vs finished %s" % [wall_id, finished_id])

	# --- persistence ------------------------------------------------------
	var saved: bool = bool(_controller.call("save_slot", ARCH_SLOT))
	_check("arch_save_ok", saved, str(_controller.call("last_save_error")))
	var raw: Dictionary = _read_raw_slot(ARCH_SLOT)
	var raw_buildings: Array = (raw.get("colony_state", {}) as Dictionary).get("buildings", [])
	_check("arch_saved_records_carry_lifecycle",
		raw_buildings.size() == 3
		and str((raw_buildings[0] as Dictionary).get("state", "")) == "blueprint"
		and str((raw_buildings[1] as Dictionary).get("state", "")) == "blueprint"
		and str((raw_buildings[2] as Dictionary).get("state", "")) == "complete"
		and int((raw_buildings[2] as Dictionary).get("delivered", {}).get("wood.log", 0)) == 2
		and is_equal_approx(float((raw_buildings[2] as Dictionary).get("progress", 0.0)), 4.0)
		and (raw_buildings[0] as Dictionary).has("delivered")
		and (raw_buildings[0] as Dictionary).has("progress")
		and int((raw.get("colony_state", {}) as Dictionary).get("schema_version", 0)) == ColonyStateScript.SCHEMA_VERSION,
		str(raw_buildings))

	var loaded: Dictionary = _controller.call("load_slot", ARCH_SLOT)
	_check("arch_load_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	await _wait_frames(4)
	_check("arch_blueprint_survives_reload",
		str(_controller.call("building_state_of", wall_id)) == "blueprint"
		and (_controller.call("blueprint_ids") as Array).has(wall_id)
		and int((_controller.call("building_missing_materials", wall_id) as Dictionary).get("wood.log", 0)) == 2
		and float(_controller.call("building_construction_fraction", wall_id)) == 0.0,
		"id=%s state=%s" % [wall_id, str(_controller.call("building_state_of", wall_id))])
	_check("arch_reload_does_not_finish_a_wall",
		not bool(_controller.call("tile_blocks_movement", ARCH_START_TILE)),
		"shipping materials was never done, so it cannot be built")
	_check("arch_reload_keeps_the_finished_wall",
		bool(_controller.call("tile_blocks_movement", ARCH_FINISHED_TILE)),
		"the finished control survived too")

	# --- session closes cleanly -------------------------------------------
	_controller.call("toggle_architect")
	_check("arch_menu_closes",
		str((_controller.call("architect_status") as Dictionary).get("state", "")) == "closed",
		"B toggles the session off from placing mode")
	# Release the pinned cursor so the later view screenshots show a clean world
	# instead of a ghost frame left over from the build loop.
	_controller.call("clear_architect_cursor")


## Exercise the same mouse event path that handles placement in the player scene.
## This protects preview/click agreement for both successful and rejected
## placements; helper-only Architect tests do not enter _unhandled_input.
func _run_architect_mouse_event_checks() -> void:
	const slot: String = "mvp02c_a_mouse"
	const target_tile: Vector2i = Vector2i(6, 6)
	_check("mouse_world_started", bool(_controller.call("start_new_world", slot)),
		str(_controller.call("last_switch_error")))
	await _wait_frames(20)
	_move_camera(target_tile)
	await _wait_frames(3)
	var viewport: Viewport = _controller.get_viewport()
	var click_position: Vector2 = viewport.get_visible_rect().size * 0.5
	_controller.call("clear_architect_cursor")
	var chosen: Dictionary = _controller.call("choose_building", BuildingTypesScript.TYPE_BASIC_GENERATOR)
	var world_position: Vector2 = _controller.call("screen_to_world", click_position)
	var world_tile: Vector2i = ExplorationScript.world_pos_to_tile(world_position)
	_check("mouse_event_targets_camera_tile", world_tile == target_tile, str(world_tile))
	var event: InputEventMouseButton = InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	event.position = click_position
	_controller.call("_input", event)
	_controller.call("_unhandled_input", event)
	var status_after_place: Dictionary = _controller.call("architect_status")
	var placed_id: String = str(status_after_place.get("last_placed_id", ""))
	var placed_record: Dictionary = _controller.call("building_record", placed_id)
	_check("mouse_event_places_valid_prototype", bool(chosen.get("ok", false))
		and int(_controller.call("building_count")) == 1
		and str(placed_record.get("type", "")) == BuildingTypesScript.TYPE_BASIC_GENERATOR,
		str(status_after_place))
	_check("mouse_event_confirms_placement_to_player",
		str(_controller.call("toast_text")).contains("Placed Basic Generator"),
		str(_controller.call("toast_text")))
	_controller.call("_input", event)
	_controller.call("_unhandled_input", event)
	var status_after_rejection: Dictionary = _controller.call("architect_status")
	_check("mouse_event_rejects_overlap_without_increment", int(_controller.call("building_count")) == 1
		and str(status_after_rejection.get("last_error", "")).contains("overlaps"),
		str(status_after_rejection))
	_controller.call("toggle_architect")
	_controller.call("clear_architect_cursor")


# ---------------------------------------------------- building view / redraw

## Two saves the old signature could not tell apart: each holds exactly one bench as
## `building:1`, each has `next_building_id == 2`, only the coordinates differ. A view
## that keys off ids and counters stays on slot A's rectangles forever; one that keys
## off the colony instance or the coordinates repaints.
func _run_view_switch_checks() -> void:
	_clear_slot(VIEW_A_SLOT)
	_clear_slot(VIEW_B_SLOT)
	var built_a: bool = await _build_view_slot(VIEW_A_SLOT, Vector2i(10, 10))
	_check("view_slot_a_built", built_a, "one bench at (10,10)")
	var built_b: bool = await _build_view_slot(VIEW_B_SLOT, Vector2i(16, 10))
	_check("view_slot_b_built", built_b, "one bench at (16,10)")

	var state_a: Dictionary = _read_raw_slot(VIEW_A_SLOT).get("colony_state", {})
	var state_b: Dictionary = _read_raw_slot(VIEW_B_SLOT).get("colony_state", {})
	var cells_a: Array = state_a.get("buildings", [])
	var cells_b: Array = state_b.get("buildings", [])
	_check("view_slots_share_id_count",
		cells_a.size() == 1 and cells_b.size() == 1
		and str((cells_a[0] as Dictionary).get("id", "")) == "building:1"
		and str((cells_b[0] as Dictionary).get("id", "")) == "building:1",
		"%s / %s" % [str(cells_a), str(cells_b)])
	_check("view_slots_share_counter",
		int(state_a.get("next_building_id", -1)) == 2 and int(state_b.get("next_building_id", -2)) == 2,
		"%d vs %d" % [int(state_a.get("next_building_id", -1)), int(state_b.get("next_building_id", -2))])
	_check("view_slots_differ_only_in_position",
		int((cells_a[0] as Dictionary).get("x", -1)) != int((cells_b[0] as Dictionary).get("x", -1)),
		"x %d vs %d" % [int((cells_a[0] as Dictionary).get("x", -1)), int((cells_b[0] as Dictionary).get("x", -1))])

	_move_camera(Vector2i(13, 10))
	var loaded_a: Dictionary = _controller.call("load_slot", VIEW_A_SLOT)
	_check("view_load_a", bool(loaded_a.get("ok", false)), str(loaded_a.get("error", "")))
	await _wait_frames(4)
	var signature_a: String = str(_controller.call("building_view_signature"))
	_check("view_a_count", int(_controller.call("drawn_building_count")) == 1, "drawn=%d" % int(_controller.call("drawn_building_count")))
	_check("view_a_origin", _origins_match([Vector2i(10, 10)]), str(_controller.call("drawn_building_origins")))
	await _shot("04_view_slot_a")

	var loaded_b: Dictionary = _controller.call("load_slot", VIEW_B_SLOT)
	_check("view_load_b", bool(loaded_b.get("ok", false)), str(loaded_b.get("error", "")))
	await _wait_frames(4)
	var signature_b: String = str(_controller.call("building_view_signature"))
	_check("view_b_count", int(_controller.call("drawn_building_count")) == 1, "drawn=%d" % int(_controller.call("drawn_building_count")))
	_check("view_b_origin_moved", _origins_match([Vector2i(16, 10)]), str(_controller.call("drawn_building_origins")))
	# The two slots share every id and counter, so any signature that does not carry
	# the instance or the coordinates collides here and the view keeps slot A's frame.
	_check("view_signature_distinguishes_slots", signature_a != "" and signature_b != "" and signature_a != signature_b, "%s vs %s" % [signature_a, signature_b])
	await _shot("05_view_slot_b")

	# A forced repaint must repaint the current colony, not add to a running tally:
	# two draws still report one building, not two.
	var calls_before: int = int(_controller.call("building_draw_calls"))
	_controller.call("queue_building_redraw")
	await _wait_frames(2)
	_controller.call("queue_building_redraw")
	await _wait_frames(2)
	var calls_after: int = int(_controller.call("building_draw_calls"))
	_check("view_forced_redraws_ran", calls_after >= calls_before + 2, "%d -> %d" % [calls_before, calls_after])
	_check("view_forced_redraw_count", int(_controller.call("drawn_building_count")) == int(_controller.call("building_count")), "drawn=%d buildings=%d" % [int(_controller.call("drawn_building_count")), int(_controller.call("building_count"))])
	_check("view_forced_redraw_origin", _origins_match([Vector2i(16, 10)]), str(_controller.call("drawn_building_origins")))


## Fresh world -> one bench -> real save. Uses the production save path so the two
## view slots differ in nothing but the placement.
func _build_view_slot(slot: String, origin: Vector2i) -> bool:
	if not bool(_controller.call("start_new_world", slot)):
		print("[VIEWDBG] start_new_world refused slot=", slot)
		return false
	await _wait_frames(20)
	var placed: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, origin)
	if not bool(placed.get("ok", false)):
		print("[VIEWDBG] place refused ", placed)
		return false
	if not bool(_controller.call("save_slot", slot)):
		print("[VIEWDBG] save refused slot=", slot,
			" save=", str(_controller.call("last_save_error")),
			" switch=", str(_controller.call("last_switch_error")))
		return false
	return true


func _origins_match(expected: Array) -> bool:
	var actual: Array = _controller.call("drawn_building_origins")
	if actual.size() != expected.size():
		return false
	for i in actual.size():
		if Vector2i(actual[i]) != Vector2i(expected[i]):
			return false
	return true


# ------------------------------------------------------------- restart modes

func _run_prepare() -> void:
	var slot: String = str(_controller.call("session_slot"))
	_controller.call("set_colonist_work_period", 0, WORK_PERIOD)
	_controller.call("select_colonist", 0)
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(BENCH_A_INTERACT))
	await _wait_frames(2)
	var placed: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH_A_ORIGIN)
	_bench_a = str(placed.get("id", ""))
	_check("prepare_bench_placed", bool(placed.get("ok", false)) and _bench_a == "building:1", str(placed))

	var command: Dictionary = _controller.call("command_selected_research", _bench_a, ResearchTreeScript.TECH_DEEP_DRILLING)
	_check("prepare_research_started", bool(command.get("ok", false)), str(command))
	var progressed: bool = await _wait_until(func(): return float(_controller.call("research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING)) >= WORK_PERIOD * 2.0, 1500)
	_check("prepare_research_progressed", progressed, "seconds=%.3f" % float(_controller.call("research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING)))
	_controller.call("command_selected_move", ExplorationScript.tile_center_world(Vector2i(30, 30)))
	await _wait_frames(5)
	var remaining: float = ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_DEEP_DRILLING) - float(_controller.call("research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING))
	_controller.call("debug_credit_research", ResearchTreeScript.TECH_DEEP_DRILLING, remaining)
	_check("prepare_research_completed", (_controller.call("research_unlocked") as Array).has(ResearchTreeScript.TECH_DEEP_DRILLING), str(_controller.call("research_unlocked")))

	var second: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH_B_ORIGIN)
	_bench_b = str(second.get("id", ""))
	_check("prepare_second_bench", bool(second.get("ok", false)), str(second))

	# One surface ore unit, so the restart also proves 02B data survives a v3 save.
	_controller.call("select_colonist", 1)
	_controller.call("set_colonist_work_period", 1, WORK_PERIOD)
	_controller.call("teleport_colonist", 1, ExplorationScript.tile_center_world(IRON_TILE + Vector2i(1, 0)))
	await _wait_frames(2)
	# The mine command is refused for a tile the streamer has not loaded yet, and a
	# cold start streams chunks over several frames. Waiting here removes the race
	# without loosening the assertion below.
	var iron_chunk: Vector2i = ChunkCoordsScript.world_to_chunk(IRON_TILE)
	var chunk_ready: bool = await _wait_until(func(): return bool(_controller.call("chunk_active", iron_chunk)), 700)
	_check("prepare_iron_chunk_active", chunk_ready, str(iron_chunk))
	var tile_ready: bool = await _wait_until(func(): return int(_controller.call("tile_state", IRON_TILE)) == ExplorationScript.VISIBLE, 300)
	_check("prepare_iron_tile_visible", tile_ready, "state=%d" % int(_controller.call("tile_state", IRON_TILE)))
	var mining: bool = bool(_controller.call("command_selected_mine", IRON_TILE))
	var mined_ok: bool = await _wait_until(func(): return int((_controller.call("surface_ore_info", IRON_TILE) as Dictionary).get("remaining", -1)) == 2, 1500)
	_check("prepare_ore_mined", mining and mined_ok, str(_controller.call("surface_ore_info", IRON_TILE)))

	_check("prepare_save_ok", bool(_controller.call("save_slot", slot)), str(_controller.call("last_save_error")))
	_report["expected"] = {
		"slot": slot,
		"building_ids": _controller.call("building_ids"),
		"next_id": int(_controller.call("next_building_id")),
		"unlocked": _controller.call("research_unlocked"),
		"deep_seconds": float(_controller.call("research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING)),
		"iron_tile": [IRON_TILE.x, IRON_TILE.y],
	}
	_report["ok"] = _all_checks_ok()
	_write_report(RESTART_REPORT_PATH + ".prepare")
	_print_summary("MVP02C_A_PREPARE")
	get_tree().quit(int(_report.get("_runner_exit_code", 1)))


func _run_verify() -> void:
	var autoload_result: Dictionary = _controller.get("session_autoload_result")
	_check("verify_autoload_ok", bool(autoload_result.get("ok", false)), str(autoload_result.get("error", "")))
	_check("verify_migrated_from", int(autoload_result.get("migrated_from_version", -1)) == 0, "v3 native load")

	var expected: Dictionary = _read_report(RESTART_REPORT_PATH + ".prepare").get("expected", {})
	var expected_ids: Array = expected.get("building_ids", [])
	_check("verify_expected_available", not expected_ids.is_empty(), str(expected_ids))
	_check("verify_building_ids", _controller.call("building_ids") == expected_ids, "got %s expected %s" % [str(_controller.call("building_ids")), str(expected_ids)])
	_check("verify_building_count", int(_controller.call("building_count")) == expected_ids.size(), "count")
	_check("verify_next_id", int(_controller.call("next_building_id")) == int(expected.get("next_id", -1)), "next=%d" % int(_controller.call("next_building_id")))
	_check("verify_interact_tile", (expected_ids.is_empty() or (_controller.call("building_interact", str(expected_ids[0])) as Vector2i) == BENCH_A_INTERACT), "interaction cell derived from type")
	_check("verify_research_unlocked", _controller.call("research_unlocked") == expected.get("unlocked", []), str(_controller.call("research_unlocked")))
	_check("verify_research_seconds", absf(float(_controller.call("research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING)) - float(expected.get("deep_seconds", -1.0))) < 0.0001, "%.3f" % float(_controller.call("research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING)))
	_check("verify_scanner_available", (_controller.call("research_available") as Array) == [ResearchTreeScript.TECH_SCANNER], str(_controller.call("research_available")))

	var iron: Vector2i = IRON_TILE
	var coords: Array = expected.get("iron_tile", [])
	if coords.size() == 2:
		iron = Vector2i(int(coords[0]), int(coords[1]))
	# The streamer loads chunks over several frames after a cold start, and
	# surface_ore_info() refuses to answer for an unloaded chunk. Waiting here is
	# about timing, not tolerance: the value is still asserted exactly.
	var iron_chunk: Vector2i = ChunkCoordsScript.world_to_chunk(iron)
	var chunk_ready: bool = await _wait_until(func(): return bool(_controller.call("chunk_active", iron_chunk)), 700)
	_check("verify_iron_chunk_active", chunk_ready, str(iron_chunk))
	var visible_ready: bool = await _wait_until(func(): return int(_controller.call("tile_state", iron)) == ExplorationScript.VISIBLE, 200)
	_check("verify_iron_tile_visible", visible_ready, "state=%d" % int(_controller.call("tile_state", iron)))
	var info: Dictionary = _controller.call("surface_ore_info", iron)
	_check("verify_ore_remaining", int(info.get("remaining", -1)) == 2, str(info))
	_check("verify_ore_pile", int(info.get("ground_count", -1)) == 1 and int(info.get("ground_id", -1)) == SurfaceOreScript.ORE_IRON, str(info))
	var fog: Dictionary = _controller.call("get_fog_stats")
	_check("verify_exploration_restored", int(fog.get("explored_tiles", 0)) > 0, str(fog.get("explored_tiles", 0)))
	_check("verify_no_work_in_progress", (_controller.call("colonist_research_target", 0) as Dictionary).get("has_target", true) == false, str(_controller.call("colonist_research_target", 0)))

	# Re-saving must be idempotent: same ids, same research, still v3.
	var resaved: bool = bool(_controller.call("save_slot", str(_controller.call("session_slot"))))
	_check("verify_resave_ok", resaved, str(_controller.call("last_save_error")))
	var raw: Dictionary = _read_raw_slot(str(_controller.call("session_slot")))
	_check("verify_resave_version", int(raw.get("version", -1)) == WorldSaveScript.VERSION, "version=%d" % int(raw.get("version", -1)))
	_check("verify_resave_ids_unchanged", (raw.get("colony_state", {}).get("buildings", []) as Array).size() == expected_ids.size(), "ids stable")

	_report["ok"] = _all_checks_ok()
	_write_report(RESTART_REPORT_PATH + ".verify")
	_print_summary("MVP02C_A_VERIFY")
	get_tree().quit(int(_report.get("_runner_exit_code", 1)))


# ------------------------------------------------------------- broken starts

func _prepare_broken_slot() -> void:
	var chunk: Object = ChunkGeneratorScript.generate(Vector2i(0, 0))
	var payload: Dictionary = {
		"format": "uf_world", "version": 3, "generator_version": 1,
		"surface_resource_generator_version": 1,
		"seed": ChunkCoordsScript.SEED, "chunk_size": ChunkCoordsScript.CHUNK_SIZE,
		"tile_size": ChunkCoordsScript.TILE_SIZE, "ecs_backend": "vecs",
		"camera_chunk": [0, 0], "world_time": 0.0, "ecs_snapshot": {},
		"modified_chunks": [chunk.call("serialize_v3_compat")],
		"exploration": {"version": 2, "cells": [[1, 2, 3, 0, 0, 0, 0]]},
		"colony_state": _valid_colony_payload(),
	}
	match _broken_kind:
		"missing-colony":
			payload.erase("colony_state")
		"duplicate-building":
			(payload["colony_state"] as Dictionary)["buildings"] = _buildings_two_same_id()
		"overlap":
			(payload["colony_state"] as Dictionary)["buildings"] = _buildings_overlap()
		"bad-research":
			(payload["colony_state"] as Dictionary)["research"] = _research_state([ResearchTreeScript.TECH_SCANNER], {ResearchTreeScript.TECH_SCANNER: ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_SCANNER)})
		"id-rollback":
			(payload["colony_state"] as Dictionary)["next_building_id"] = 1
		"missing-progress":
			payload["colony_state"] = _colony_without_progress(ResearchTreeScript.TECH_SCANNER)
		"locked-full-progress":
			payload["colony_state"] = _colony_at_full_progress_but_locked()
		"locked-partial-progress":
			payload["colony_state"] = _colony_with_orphan_scanner_progress()
		"deposits":
			(payload["colony_state"] as Dictionary)["underground_deposits"] = [{"deposit_id": "deposit:x"}]
		_:
			payload.erase("colony_state")
	_clear_slot(BROKEN_SLOT)
	_clear_slot(RECOVERED_SLOT)
	_write_raw_slot(BROKEN_SLOT, payload)
	_broken_hash = _slot_hash(BROKEN_SLOT)


func _run_broken_start() -> void:
	var autoload_result: Dictionary = _controller.get("session_autoload_result")
	_check("b_autoload_requested", not autoload_result.is_empty(), "session_autoload_result set")
	_check("b_autoload_failed", not bool(autoload_result.get("ok", true)), str(autoload_result.get("error", "")))
	var error_text: String = str(_controller.call("load_failed_error"))
	_check("b_load_failed_flag", bool(_controller.call("load_failed")), error_text)
	_check("b_error_is_colony_diagnostic", error_text.contains("colony_state"), error_text)
	var hint: String = str(BROKEN_ERROR_HINT.get(_broken_kind, ""))
	_check("b_error_names_the_rule", hint != "" and error_text.contains(hint), "expected '%s' in '%s'" % [hint, error_text])
	_check("b_save_blocked", bool(_controller.call("save_blocked")), "blocked")
	_check("b_colony_dropped", not bool(_controller.call("colony_present")), "no colony state")

	var refused: bool = bool(_controller.call("save_slot", BROKEN_SLOT))
	_check("b_save_refused", not refused, str(_controller.call("last_switch_error")))
	_check("b_refusal_explains", str(_controller.call("last_switch_error")).contains("save blocked"), str(_controller.call("last_switch_error")))

	await _wait_frames(180)
	var stats: Dictionary = _controller.call("get_streamer_stats")
	_check("b_no_world_streamed", int(stats.get("active_chunks", 0)) == 0, "active=%d" % int(stats.get("active_chunks", 0)))
	_check("b_no_chunks_generated", int(stats.get("generated", 0)) == 0, "generated=%d" % int(stats.get("generated", 0)))
	_check("b_original_bytes_intact", _slot_hash(BROKEN_SLOT) == _broken_hash, "sha256 unchanged")

	_check("b_recovery_available", bool(_controller.call("start_new_world", RECOVERED_SLOT)), str(_controller.call("last_switch_error")))
	_check("b_recovery_unblocks", not bool(_controller.call("save_blocked")), "unblocked")
	_check("b_recovery_colony_fresh", bool(_controller.call("colony_present")) and int(_controller.call("building_count")) == 0, "fresh colony")
	await _wait_frames(200)
	var after: Dictionary = _controller.call("get_streamer_stats")
	_check("b_world_streams_after_recovery", int(after.get("active_chunks", 0)) > 0, "active=%d" % int(after.get("active_chunks", 0)))
	var placed: Dictionary = _controller.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH_A_ORIGIN)
	_check("b_recovered_placement", bool(placed.get("ok", false)) and str(placed.get("id", "")) == "building:1", str(placed))
	_check("b_recovered_save", bool(_controller.call("save_slot", RECOVERED_SLOT)), str(_controller.call("last_save_error")))
	_check("b_recovered_file_written", FileAccess.file_exists(_slot_path(RECOVERED_SLOT)), "written")
	_check("b_original_still_intact", _slot_hash(BROKEN_SLOT) == _broken_hash, "sha256 unchanged after recovery")

	_report["ok"] = _all_checks_ok()
	_write_report(BROKEN_REPORT_PREFIX + _broken_kind + ".json")
	_print_summary("MVP02C_A_BROKEN_START")
	get_tree().quit(int(_report.get("_runner_exit_code", 1)))


# ------------------------------------------------------------------ helpers

func _valid_colony_payload() -> Dictionary:
	var colony: Object = ColonyStateScript.new()
	colony.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, BENCH_A_ORIGIN)
	colony.call("add_research_seconds", ResearchTreeScript.TECH_DEEP_DRILLING, 1.5)
	return colony.call("serialize")


## A save whose progress block lost one node. serialize() always writes every node,
## so this shape can only come from truncation or hand editing.
func _colony_without_progress(tech_id: String) -> Dictionary:
	var state: Dictionary = _valid_colony_payload()
	var research_block: Dictionary = (state["research"] as Dictionary).duplicate(true)
	(research_block["progress"] as Dictionary).erase(tech_id)
	state["research"] = research_block
	return state


## Locked node parked exactly at its completion threshold: full progress but no
## unlock, which the runtime can never produce.
func _colony_at_full_progress_but_locked() -> Dictionary:
	var state: Dictionary = _valid_colony_payload()
	state["research"] = _research_state([], {ResearchTreeScript.TECH_DEEP_DRILLING: ResearchTreeScript.required_seconds(ResearchTreeScript.TECH_DEEP_DRILLING)})
	return state


## The fourth-review case: deep drilling is still locked, yet the scanner already
## has a second of work credited. Runtime cannot produce this; a hand-edited v3
## save can, and must be refused.
func _colony_with_orphan_scanner_progress() -> Dictionary:
	var state: Dictionary = _valid_colony_payload()
	state["research"] = _research_state([], {
		ResearchTreeScript.TECH_DEEP_DRILLING: 0.0,
		ResearchTreeScript.TECH_SCANNER: 1.0,
	})
	return state


func _mutated(base: Dictionary, key: String, value: Variant) -> Dictionary:
	var copy: Dictionary = base.duplicate(true)
	if value == null:
		copy.erase(key)
	else:
		copy[key] = value
	return copy


func _colony_accepts(payload: Dictionary) -> bool:
	return bool(ColonyStateScript.new().call("deserialize", payload))


## Why a payload was refused. Asserting on the reason, not just on the refusal,
## keeps every negative case from collapsing into "something was wrong".
func _colony_error(payload: Variant) -> String:
	var probe: Object = ColonyStateScript.new()
	probe.call("deserialize", payload)
	return str(probe.get("last_error"))


## Research block shaped like serialize() output: every known node present. Tests
## that only care about one field override it instead of writing a partial block,
## so a missing-key rejection can never be mistaken for the rule under test.
func _research_state(unlocked: Array, overrides: Dictionary = {}) -> Dictionary:
	var progress: Dictionary = {}
	for tech_id in ResearchTreeScript.all_ids():
		progress[str(tech_id)] = 0.0
	for key in overrides.keys():
		progress[str(key)] = overrides[key]
	return {"unlocked": unlocked, "progress": progress}


## Same block with one node's key deleted, i.e. a truncated save.
func _research_without(tech_id: String) -> Dictionary:
	var state: Dictionary = _research_state([])
	(state["progress"] as Dictionary).erase(tech_id)
	return state


## Use real serialized records so the first building passes state, delivery
## and progress validation. Vary only the identity or footprint under test.
func _two_benches() -> Array:
	var colony := ColonyStateScript.new()
	colony.place_building(BuildingTypesScript.TYPE_RESEARCH_BENCH, Vector2i.ZERO)
	colony.place_building(BuildingTypesScript.TYPE_RESEARCH_BENCH, Vector2i(4, 0))
	return colony.serialize().buildings


func _buildings_two_same_id() -> Array:
	var records := _two_benches()
	records[1]["id"] = records[0]["id"]
	return records


func _buildings_overlap() -> Array:
	var records := _two_benches()
	records[1]["x"] = 1
	return records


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


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


## Evidence screenshots are opt-in (--uf-02c-shot-prefix=). They only render; no
## game state is touched, so a headless run simply skips them.
func _shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	var err: int = img.save_png(path)
	_check("shot_%s" % tag, err == OK, path)


func _move_camera(tile: Vector2i) -> void:
	var cam: Camera2D = get_parent().get_node_or_null("Camera2D") as Camera2D
	if cam != null:
		cam.global_position = ExplorationScript.tile_center_world(tile)


func _wait_until(predicate: Callable, max_frames: int = 400) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false


func _slot_dir(slot: String) -> String:
	return "user://saves/%s" % slot


func _slot_path(slot: String) -> String:
	return "%s/world.json" % _slot_dir(slot)


func _clear_slot(slot: String) -> void:
	var dir: String = _slot_dir(slot)
	if DirAccess.dir_exists_absolute(dir):
		var handle: DirAccess = DirAccess.open(dir)
		if handle != null:
			for file_name in handle.get_files():
				handle.remove(file_name)
		var path: String = _slot_path(slot)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


func _write_raw_slot(slot: String, data: Dictionary) -> bool:
	return _write_raw_text(slot, JSON.stringify(data, "  "))


func _write_raw_text(slot: String, text: String) -> bool:
	var dir: String = _slot_dir(slot)
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return false
	var f: FileAccess = FileAccess.open(_slot_path(slot), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	return true


func _read_raw_slot(slot: String) -> Dictionary:
	var f: FileAccess = FileAccess.open(_slot_path(slot), FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed as Dictionary if parsed is Dictionary else {}


func _slot_hash(slot: String) -> String:
	var path: String = _slot_path(slot)
	if not FileAccess.file_exists(path):
		return "MISSING"
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(FileAccess.get_file_as_bytes(path))
	return ctx.finish().hex_encode()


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


func _print_summary(tag: String) -> void:
	var total: int = (_report["checks"] as Dictionary).size()
	var passed: int = 0
	for key in (_report["checks"] as Dictionary).keys():
		if bool((_report["checks"] as Dictionary)[key].get("ok", false)):
			passed += 1
	print("[%s_RESULT] ok=%s passed=%d/%d mode=%s" % [tag, str(bool(_report["ok"])), passed, total, _mode])
	_report["_runner_exit_code"] = RegressionResultScript.finish(
		total, passed, total - passed, bool(_report["ok"]))
