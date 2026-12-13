extends Node

## SDD-03 §4 / §9 placement-legality driver (PR #39).
##
## Every check drives the real ColonyState.can_place() gate through the real
## ArchitectMode preview/commit path. The only stand-ins are the terrain and
## walkability *inputs*: a fake terrain provider keeps the cases deterministic,
## and one case uses a real ChunkData corruption marker.
##
## exit 0 = all checks passed, exit 2 = at least one failed. No player save and
## no real APPDATA content is touched beyond user:// report JSON.

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const WalkabilityScript = preload("res://scripts/world/walkability.gd")
const ArchitectModeScript = preload("res://scripts/world/architect_mode.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const NavigationScript = preload("res://scripts/world/navigation_service.gd")

const REPORT_PATH: String = "user://placement_legality_report.json"
const LAND: int = 2
const OCEAN: int = 0

class FakeTerrain extends RefCounted:
	var tiles: Dictionary = {}

	func set_tile(tile: Vector2i, terrain: int) -> void:
		tiles["%d,%d" % [tile.x, tile.y]] = terrain

	func terrain_id_at(tile: Vector2i) -> int:
		return int(tiles.get("%d,%d" % [tile.x, tile.y], LAND))


class FakeStreamer extends RefCounted:
	var data: Object = null

	func get_active_chunk(_chunk: Vector2i) -> Object:
		return data


var _report: Dictionary = {"checks": {}, "ok": false}
var _head: String = ""


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-head="):
			_head = str(arg.trim_prefix("--uf-head="))
	_run_suite()
	_report["ok"] = _all_checks_ok()
	_report["head"] = _head
	_write_report()
	_print_summary()
	get_tree().quit(0 if bool(_report["ok"]) else 2)


func _run_suite() -> void:
	_check_provider_lifetime()
	_check_ocean_and_land()
	_check_sealed_footprint()
	_check_diagonal_construction_access()
	_check_bench_interaction()
	_check_corrupted_land()
	_check_multi_cell_footprint()
	_check_preview_and_commit()
	_check_commit_rechecks()
	_check_preserved_gates()


# ------------------------------------------------------------------- helpers

func _site(terrain: Object = null, streamer: Object = null) -> Dictionary:
	var colony: Object = ColonyStateScript.new()
	var walk: Object = WalkabilityScript.new()
	walk.call("configure", streamer, null, colony, ChunkCoordsScript.SEED)
	if terrain != null:
		walk.call("set_terrain_provider", terrain)
	colony.call("set_placement_provider", walk)
	var architect: Object = ArchitectModeScript.new()
	architect.call("set_colony", colony)
	return {"colony": colony, "walk": walk, "architect": architect}


func _site_with_walls(walls: Array) -> Dictionary:
	var colony: Object = ColonyStateScript.new()
	for tile_v in walls:
		var tile: Vector2i = tile_v
		var placed: Dictionary = colony.call(
			"place_building", BuildingTypesScript.TYPE_WOOD_WALL, tile)
		if not bool(placed.get("ok", false)):
			push_error("fixture wall failed at %s: %s" % [str(tile), str(placed)])
	var walk: Object = WalkabilityScript.new()
	walk.call("configure", null, null, colony, ChunkCoordsScript.SEED)
	walk.call("set_terrain_provider", FakeTerrain.new())
	colony.call("set_placement_provider", walk)
	return {"colony": colony, "walk": walk}


func _state_signature(colony: Object) -> String:
	var ids: Array = colony.call("building_ids") as Array
	var records: Array = []
	for id_v in ids:
		records.append(colony.call("get_building", str(id_v)))
	var occupancy: Array = []
	for y in range(2, 15):
		for x in range(2, 35):
			var record: Dictionary = colony.call("building_at_tile", Vector2i(x, y)) as Dictionary
			if not record.is_empty():
				occupancy.append([x, y, str(record.get("id", ""))])
	return JSON.stringify({
		"ids": ids,
		"next_building_id": int(colony.get("next_building_id")),
		"records": records,
		"occupancy": occupancy,
		"modified": bool(colony.get("modified")),
	})


func _check(name: String, ok: bool, detail: String = "") -> void:
	(_report["checks"] as Dictionary)[name] = {"ok": ok, "detail": detail}
	print("[%s] %s %s" % ["PASS" if ok else "FAIL", name, detail])


func _all_checks_ok() -> bool:
	for key in (_report["checks"] as Dictionary).keys():
		if not bool((_report["checks"] as Dictionary)[key].get("ok", false)):
			return false
	return true


func _write_report() -> void:
	var file: FileAccess = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(_report, "  "))
	file.close()


func _print_summary() -> void:
	var total: int = (_report["checks"] as Dictionary).size()
	var passed: int = 0
	for key in (_report["checks"] as Dictionary).keys():
		if bool((_report["checks"] as Dictionary)[key].get("ok", false)):
			passed += 1
	print("[PLACEMENT_LEGALITY_RESULT] ok=%s passed=%d/%d head=%s" % [
		str(bool(_report["ok"])), passed, total, _head])


# --------------------------------------------------------------------- cases

func _check_provider_lifetime() -> void:
	var site := _site(FakeTerrain.new())
	var colony: Object = site.colony
	var service: WeakRef = weakref(site.walk)
	site.erase("walk")
	_check("provider_released", service.get_ref() == null)
	var result: Dictionary = colony.call("can_place", BuildingTypesScript.TYPE_WOOD_WALL, Vector2i.ZERO)
	_check("provider_expired_rejects_placement", not result.ok, str(result))
	colony.call("set_placement_provider", null)
	result = colony.call("can_place", BuildingTypesScript.TYPE_WOOD_WALL, Vector2i.ZERO)
	_check("provider_explicit_detach_restores_data_gate", result.ok, str(result))


func _check_ocean_and_land() -> void:
	var terrain: FakeTerrain = FakeTerrain.new()
	terrain.set_tile(Vector2i(5, 5), OCEAN)
	var site: Dictionary = _site(terrain)
	var ocean: Dictionary = (site["colony"] as Object).call(
		"can_place", BuildingTypesScript.TYPE_WOOD_WALL, Vector2i(5, 5))
	_check("ocean_origin_rejected", not bool(ocean.get("ok", false))
		and str(ocean.get("error", "")).contains("ocean or deep water"), str(ocean))
	_check("ocean_error_names_the_tile", str(ocean.get("error", "")).contains("(5,5)"), str(ocean))

	var land_site: Dictionary = _site(FakeTerrain.new())
	var land: Dictionary = (land_site["colony"] as Object).call(
		"can_place", BuildingTypesScript.TYPE_WOOD_WALL, Vector2i(5, 5))
	_check("valid_land_accepted", bool(land.get("ok", false)), str(land))

	var unavailable_terrain: FakeTerrain = FakeTerrain.new()
	unavailable_terrain.set_tile(Vector2i(30, 30), -1)
	var unknown_site: Dictionary = _site(unavailable_terrain)
	var unknown: Dictionary = (unknown_site["colony"] as Object).call(
		"can_place", BuildingTypesScript.TYPE_WOOD_WALL, Vector2i(30, 30))
	_check("unavailable_terrain_rejected", not bool(unknown.get("ok", false))
		and str(unknown.get("error", "")).contains("terrain data is unavailable"), str(unknown))


func _check_sealed_footprint() -> void:
	# The construction planner accepts diagonals, so all eight neighbours have
	# to be closed for this negative case to mean anything.
	var walls: Array = [Vector2i(4, 5), Vector2i(6, 5), Vector2i(5, 4), Vector2i(5, 6),
		Vector2i(4, 4), Vector2i(4, 6), Vector2i(6, 4), Vector2i(6, 6)]
	var site: Dictionary = _site_with_walls(walls)
	var gate: Dictionary = (site["colony"] as Object).call(
		"can_place", BuildingTypesScript.TYPE_WOOD_WALL, Vector2i(5, 5))
	_check("sealed_by_walls_rejected", not bool(gate.get("ok", false))
		and str(gate.get("error", "")).contains("no usable construction position"), str(gate))


## Positive counterpart: the four orthogonal neighbours are walls, but the
## diagonal working tile is open and the real NavigationService can reach it.
func _check_diagonal_construction_access() -> void:
	var orth_walls: Array = [Vector2i(4, 5), Vector2i(6, 5), Vector2i(5, 4), Vector2i(5, 6)]
	var site: Dictionary = _site_with_walls(orth_walls)
	var gate: Dictionary = (site["colony"] as Object).call(
		"can_place", BuildingTypesScript.TYPE_WOOD_WALL, Vector2i(5, 5))
	_check("diagonal_work_tile_accepted", bool(gate.get("ok", false)), str(gate))

	var nav: Object = NavigationScript.new()
	nav.call("configure", site["walk"], 512)
	var path: Dictionary = nav.call("find_path", Vector2i(3, 4), Vector2i(4, 4), 512)
	_check("diagonal_work_tile_reachable_by_navigation", bool(path.get("ok", false))
		and int(path.get("path_length", 0)) > 0,
		"status=%s path=%s" % [str(path.get("status", "")), str(path.get("path", []))])


func _check_bench_interaction() -> void:
	# The bench interact cell is outside its 2x1 footprint. A finished wall
	# there leaves construction access but makes the completed bench unusable.
	var site: Dictionary = _site_with_walls([Vector2i(10, 11)])
	var gate: Dictionary = (site["colony"] as Object).call(
		"can_place", BuildingTypesScript.TYPE_RESEARCH_BENCH, Vector2i(10, 10))
	_check("bench_interact_blocked_rejected", not bool(gate.get("ok", false))
		and str(gate.get("error", "")).contains("functional interaction tile"), str(gate))

	var clear_site: Dictionary = _site(FakeTerrain.new())
	var clear: Dictionary = (clear_site["colony"] as Object).call(
		"can_place", BuildingTypesScript.TYPE_RESEARCH_BENCH, Vector2i(10, 10))
	_check("bench_interact_clear_accepted", bool(clear.get("ok", false)), str(clear))


func _check_corrupted_land() -> void:
	var data: Object = ChunkDataScript.new()
	for ly in range(6):
		for lx in range(6):
			data.call("set_tile", Vector2i(lx, ly), LAND)
	var local: Vector2i = Vector2i(2, 2)
	data.corruption[local.y * 32 + local.x] = 1
	var streamer: FakeStreamer = FakeStreamer.new()
	streamer.data = data
	var site: Dictionary = _site(null, streamer)
	var marker: bool = bool(data.call("is_corrupted", local))
	_check("chunk_corruption_marker_present", marker, "local=%s" % str(local))
	var gate: Dictionary = (site["colony"] as Object).call(
		"can_place", BuildingTypesScript.TYPE_WOOD_WALL, local)
	_check("corrupted_land_still_buildable", bool(gate.get("ok", false)), str(gate))


func _check_multi_cell_footprint() -> void:
	var terrain: FakeTerrain = FakeTerrain.new()
	terrain.set_tile(Vector2i(21, 10), OCEAN)
	var site: Dictionary = _site(terrain)
	var gate: Dictionary = (site["colony"] as Object).call(
		"can_place", BuildingTypesScript.TYPE_RESEARCH_BENCH, Vector2i(20, 10))
	_check("multi_cell_footprint_ocean_rejected", not bool(gate.get("ok", false))
		and str(gate.get("error", "")).contains("(21,10)"), str(gate))


func _check_preview_and_commit() -> void:
	var terrain: FakeTerrain = FakeTerrain.new()
	var site: Dictionary = _site(terrain)
	var architect: Object = site["architect"] as Object
	var colony: Object = site["colony"] as Object
	architect.call("choose_type", BuildingTypesScript.TYPE_WOOD_WALL)
	architect.call("set_origin", Vector2i(7, 7))
	var before: String = _state_signature(colony)
	var view: Dictionary = architect.call("preview") as Dictionary
	_check("preview_valid_on_land", bool(view.get("valid", false))
		and str(view.get("error", "")) == "", str(view))
	_check("preview_leaves_state_untouched", _state_signature(colony) == before, "signature stable")
	var placed: Dictionary = architect.call("commit") as Dictionary
	_check("commit_matches_valid_preview", bool(placed.get("ok", false))
		and int(colony.call("building_count")) == 1, str(placed))
	_check("successful_commit_changes_state", _state_signature(colony) != before, "signature moved")

	var blocked_terrain: FakeTerrain = FakeTerrain.new()
	blocked_terrain.set_tile(Vector2i(8, 8), OCEAN)
	var blocked_site: Dictionary = _site(blocked_terrain)
	var blocked_architect: Object = blocked_site["architect"] as Object
	var blocked_colony: Object = blocked_site["colony"] as Object
	blocked_architect.call("choose_type", BuildingTypesScript.TYPE_WOOD_WALL)
	blocked_architect.call("set_origin", Vector2i(8, 8))
	var blocked_before: String = _state_signature(blocked_colony)
	var blocked_view: Dictionary = blocked_architect.call("preview") as Dictionary
	_check("preview_rejects_ocean", not bool(blocked_view.get("valid", false))
		and str(blocked_view.get("error", "")).contains("ocean"), str(blocked_view))
	_check("failed_preview_leaves_state_untouched",
		_state_signature(blocked_colony) == blocked_before, "signature stable")
	var denied: Dictionary = blocked_architect.call("commit") as Dictionary
	_check("commit_matches_invalid_preview", not bool(denied.get("ok", false))
		and str(denied.get("error", "")) == str(blocked_view.get("error", "")), str(denied))
	_check("failed_commit_keeps_all_state",
		_state_signature(blocked_colony) == blocked_before,
		"records / next_building_id / occupancy unchanged")


func _check_commit_rechecks() -> void:
	var terrain: FakeTerrain = FakeTerrain.new()
	var site: Dictionary = _site(terrain)
	var architect: Object = site["architect"] as Object
	architect.call("choose_type", BuildingTypesScript.TYPE_WOOD_WALL)
	architect.call("set_origin", Vector2i(9, 9))
	var view: Dictionary = architect.call("preview") as Dictionary
	terrain.set_tile(Vector2i(9, 9), OCEAN)
	var denied: Dictionary = architect.call("commit") as Dictionary
	_check("preview_valid_before_world_change", bool(view.get("valid", false)), str(view))
	_check("commit_rechecks_gate", not bool(denied.get("ok", false))
		and str(denied.get("error", "")).contains("ocean"), str(denied))


func _check_preserved_gates() -> void:
	var site: Dictionary = _site(FakeTerrain.new())
	var colony: Object = site["colony"] as Object
	var first: Dictionary = colony.call(
		"place_building", BuildingTypesScript.TYPE_WOOD_WALL, Vector2i(15, 15))
	_check("land_placement_still_works", bool(first.get("ok", false)), str(first))
	var overlap: Dictionary = colony.call(
		"can_place", BuildingTypesScript.TYPE_WOOD_WALL, Vector2i(15, 15))
	_check("overlap_still_rejected", not bool(overlap.get("ok", false))
		and str(overlap.get("error", "")).contains("overlaps"), str(overlap))
	var bounds: Dictionary = colony.call(
		"can_place", BuildingTypesScript.TYPE_RESEARCH_BENCH, Vector2i(2147483647, 5))
	_check("out_of_range_still_rejected", not bool(bounds.get("ok", false))
		and str(bounds.get("error", "")).contains("coordinate range"), str(bounds))
