extends Node

const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")

## Issue #21 evidence driver: plant distribution, growth, dispersal, harvest,
## uproot, corruption, chunk unload/reload, save compatibility and fog.
##
## Runs inside the normal development scene, so every check goes through the same
## controller, streamer and save session the game uses -- there is no test-only
## copy of the ecology rules.
##
## Modes (pass after `--`):
##   --uf-eco-mode=full    in-process suite + writes the legacy/broken fixtures
##   --uf-eco-mode=legacy  run with --uf-save-slot=eco_legacy --uf-autoload-save
##   --uf-eco-mode=broken  run with --uf-save-slot=eco_broken --uf-autoload-save
##   --uf-eco-mode=shot    graphical screenshots (needs --uf-mvp-hud)

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const GeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const PlantEcologyScript = preload("res://scripts/world/plant_ecology.gd")
const TreeEcologyScript = preload("res://scripts/world/tree_ecology.gd")
const FaunaEcologyScript = preload("res://scripts/world/fauna_ecology.gd")
const PlantHistoryViewScript = preload("res://scripts/world/plant_history_view.gd")
const StreamerScript = preload("res://scripts/world/chunk_streamer.gd")
const TypesScript = preload("res://scripts/world/plant_types.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")

const REPORT_PATH: String = "user://plant_ecology_report.json"
const LEGACY_REPORT_PATH: String = "user://plant_ecology_legacy_report.json"
const BROKEN_REPORT_PATH: String = "user://plant_ecology_broken_report.json"
const SHOT_REPORT_PATH: String = "user://plant_ecology_shot_report.json"

const SLOT_MAIN: String = "eco_main"
const SLOT_LEGACY: String = "eco_legacy"
const SLOT_BROKEN: String = "eco_broken"
const SLOT_LEGACY_V2: String = "eco_legacy_v2"
const SLOT_BAD_MIXED: String = "eco_bad_mixed"
const SLOT_BAD_VERSION: String = "eco_bad_version"
const SLOT_BAD_GENERATOR: String = "eco_bad_generator"
const SLOT_SPARSE: String = "eco_sparse"
const SLOT_BAD_SPARSE: String = "eco_bad_sparse"
const SLOT_BAD_SPARSE_TERRAIN: String = "eco_bad_sparse_terrain"
const SLOT_NATURAL: String = "eco_natural"
const SLOT_ISOLATION_A: String = "eco_iso_a"
const SLOT_ISOLATION_B: String = "eco_iso_b"
const SLOT_FOG_A: String = "eco_fog_a"
const SLOT_FOG_B: String = "eco_fog_b"

## A pre-ecology save is simulated as "written at world time 500".
## "No cell found" sentinel. World coordinates can be negative, so a check like
## `tile.x >= 0` cannot be used to mean "valid".
const NO_TILE: Vector2i = Vector2i(-1000000, -1000000)
const LEGACY_WORLD_TIME: float = 500.0
const LEGACY_PLANT_BIOMASS: float = 30.0

var _mode: String = "full"
var _controller: Node = null
var _checks: Dictionary = {}
var _order: Array = []
var _report: Dictionary = {}
var _shot_prefix: String = ""

## The chunk every live test works in. Chosen at runtime: the land-heaviest chunk
## inside the load radius, so no test depends on the fixture happening to be
## grass instead of ocean.
var _fixture_chunk: Vector2i = Vector2i(1, 1)
var _fixture_min: Vector2i = Vector2i.ZERO
var _fixture_max: Vector2i = Vector2i.ZERO


func _ready() -> void:
	_controller = get_parent()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-eco-mode="):
			_mode = arg.trim_prefix("--uf-eco-mode=")
		elif arg.begins_with("--uf-eco-shot-prefix="):
			_shot_prefix = arg.trim_prefix("--uf-eco-shot-prefix=")
	_report = {
		"mode": _mode,
		"engine": Engine.get_version_info().get("string", "unknown"),
		"seed": CoordsScript.SEED,
		"ecology_schema": PlantEcologyScript.SCHEMA_VERSION,
		"ecology_generator": PlantEcologyScript.GENERATOR_VERSION,
		"checks": _checks,
	}
	if _mode == "shot":
		await _run_shot()
	elif _mode == "legacy":
		await _run_legacy()
	elif _mode == "broken":
		await _run_broken()
	else:
		await _run_full()


# --------------------------------------------------------------------------
# full suite
# --------------------------------------------------------------------------

func _run_full() -> void:
	await _wait_frames(3)
	# A known starting point: a fresh world for this slot, so a previous run's
	# plants or clock cannot make the suite pass or fail by accident.
	_controller.call("start_new_world", SLOT_MAIN)
	await _wait_frames(3)
	_choose_fixture()
	var active: bool = await _wait_active(_fixture_chunk)
	_check("fixture_chunk_active", active, "chunk=%s" % str(_fixture_chunk))

	await _test_generation()
	await _test_live_rules()
	await _test_corruption_area()
	await _test_dispersal()
	await _test_historical_catchup()
	await _test_cross_chunk_history_determinism()
	await _test_cross_chunk_history_budget()
	await _test_baseline_cache_bound()
	await _test_persistence()
	await _test_fog()
	await _test_fog_memory_file_roundtrip()
	_check("live_invariant_no_plant_on_corruption", _live_invariant_ok(), _live_invariant_detail())
	_write_legacy_fixtures()
	_finish(REPORT_PATH, "ECO_RESULT")


func _test_generation() -> void:
	# --- determinism -------------------------------------------------------
	var a: Object = GeneratorScript.generate(Vector2i(3, -2))
	var b: Object = GeneratorScript.generate(Vector2i(3, -2))
	_check("gen_same_chunk_twice",
		PlantEcologyScript.signature(a) == PlantEcologyScript.signature(b),
		"sig=%s" % PlantEcologyScript.signature(a).substr(0, 12))

	var coords: Array = [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, -1)]
	var forward: Dictionary = {}
	for c in coords:
		forward[c] = PlantEcologyScript.signature(GeneratorScript.generate(c))
	var backward: Dictionary = {}
	for i in range(coords.size() - 1, -1, -1):
		backward[coords[i]] = PlantEcologyScript.signature(GeneratorScript.generate(coords[i]))
	var order_ok: bool = true
	for c in coords:
		if str(forward[c]) != str(backward[c]):
			order_ok = false
	_check("gen_order_independent", order_ok, "%d chunks, two orders" % coords.size())

	# --- baseline contents -------------------------------------------------
	var plants_near: int = 0
	var unsuitable: int = 0
	var corrupted_near: int = 0
	var barren_cells: int = 0
	var barren_planted: int = 0
	for cy in range(-2, 3):
		for cx in range(-2, 3):
			var d: Object = GeneratorScript.generate(Vector2i(cx, cy))
			for idx in PlantEcologyScript.CELL_COUNT:
				var terrain: int = int(d.tiles[idx])
				var species: int = int(d.plant_type[idx])
				if species != TypesScript.NONE:
					plants_near += 1
					if TypesScript.suitability(species, terrain) <= 0.0:
						unsuitable += 1
				# Acceptance #3: ocean, beach, stone and snow stay bare.
				if not TypesScript.terrain_supports_plants(terrain):
					barren_cells += 1
					if species != TypesScript.NONE:
						barren_planted += 1
				if int(d.corruption[idx]) != 0:
					corrupted_near += 1
	_check("baseline_has_plants_near_origin", plants_near > 100, "plants=%d in 5x5 chunks" % plants_near)
	_check("baseline_plants_on_suitable_terrain", unsuitable == 0, "unsuitable=%d" % unsuitable)
	_check("barren_terrain_stays_bare", barren_cells > 0 and barren_planted == 0,
		"barren_cells=%d planted=%d" % [barren_cells, barren_planted])
	_check("corruption_absent_near_center", corrupted_near == 0, "corrupted=%d within 2 chunks" % corrupted_near)

	# --- corruption exists further out, and never with plants --------------
	var far_corrupted: int = 0
	var far_both: int = 0
	var scanned: int = 0
	for cy in range(-1, 2):
		for cx in range(18, 25):
			var d: Object = GeneratorScript.generate(Vector2i(cx, cy))
			scanned += 1
			for idx in PlantEcologyScript.CELL_COUNT:
				if int(d.corruption[idx]) == 0:
					continue
				far_corrupted += 1
				if int(d.plant_type[idx]) != TypesScript.NONE:
					far_both += 1
	_check("corruption_exists_far", far_corrupted > 0, "corrupted=%d in %d chunks at x=18..24" % [far_corrupted, scanned])
	_check("corruption_has_no_plants_far", far_both == 0, "planted_corrupted=%d" % far_both)

	# --- corruption and plants are separate channels -----------------------
	var probe: Object = GeneratorScript.generate(Vector2i(-4, 6))
	var tiles_before: String = probe.hash_tiles()
	probe.corruption[0] = 1
	_check("corruption_does_not_touch_terrain", probe.hash_tiles() == tiles_before, "terrain hash unchanged")



func _test_live_rules() -> void:
	_clear_fixture()
	await _wait_frames(2)

	# MVP-04A added a second species; WILD's id and behaviour are unchanged.
	_check("species_table_has_berry_bush",
		TypesScript.MAX_SPECIES == TypesScript.BERRY_BUSH
			and TypesScript.table().size() == 2
			and TypesScript.WILD == 1 and TypesScript.BERRY_BUSH == 2,
		"species=%d table=%d" % [TypesScript.MAX_SPECIES, TypesScript.table().size()])

	var maximum: float = TypesScript.max_biomass(TypesScript.WILD)
	var tile: Vector2i = _find_plantable(TypesScript.WILD)
	_check("fixture_has_suitable_cell", tile != NO_TILE, "tile=%s" % str(tile))
	if tile == NO_TILE:
		return
	_controller.call("debug_set_plant", tile, TypesScript.WILD, maximum, true)
	await _wait_frames(2)
	var placed: Dictionary = _controller.call("plant_info", tile)
	_check("fixture_plant_readable",
		int(placed.get("species", 0)) == TypesScript.WILD and bool(placed.get("mature", false)),
		"species=%d biomass=%.2f" % [int(placed.get("species", 0)), float(placed.get("biomass", 0.0))])

	# --- harvest keeps the roots ------------------------------------------
	var taken: float = 6.0
	var harvested: Dictionary = _controller.call("harvest_plant", tile, taken)
	var after_harvest: Dictionary = _controller.call("plant_info", tile)
	_check("harvest_reduces_biomass",
		bool(harvested.get("ok", false))
		and absf(float(after_harvest.get("biomass", 0.0)) - (maximum - taken)) < 0.05,
		"taken=%.2f biomass=%.2f" % [float(harvested.get("taken", -1.0)),
			float(after_harvest.get("biomass", 0.0))])
	_check("harvest_keeps_roots_and_patch",
		int(after_harvest.get("species", 0)) == TypesScript.WILD
		and bool(after_harvest.get("roots", false)),
		"species=%d roots=%s" % [int(after_harvest.get("species", 0)),
			str(after_harvest.get("roots", false))])

	# --- regrowth ---------------------------------------------------------
	_controller.call("debug_advance_ecology", 10.0)
	var grown: Dictionary = _controller.call("plant_info", tile)
	_check("harvest_regrows_over_time",
		float(grown.get("biomass", 0.0)) > maximum - taken
		and float(grown.get("biomass", 0.0)) < maximum,
		"biomass=%.2f after 10s" % float(grown.get("biomass", 0.0)))
	_controller.call("debug_advance_ecology", 200.0)
	var full: Dictionary = _controller.call("plant_info", tile)
	_check("growth_capped_at_max",
		absf(float(full.get("biomass", 0.0)) - float(full.get("max_biomass", 0.0))) < 0.01,
		"biomass=%.2f max=%.2f" % [float(full.get("biomass", 0.0)),
			float(full.get("max_biomass", 0.0))])

	# --- paused simulation does not grow anything -------------------------
	var clock: Object = _controller.get("simulation_clock")
	clock.call("set_paused", true)
	_controller.call("harvest_plant", tile, 4.0)
	var paused_before: float = float((_controller.call("plant_info", tile) as Dictionary).get("biomass", 0.0))
	var paused_time: float = float(_controller.call("simulation_time"))
	await _wait_frames(12)
	var paused_after: float = float((_controller.call("plant_info", tile) as Dictionary).get("biomass", 0.0))
	_check("paused_clock_stops_growth",
		absf(paused_after - paused_before) < 0.01
		and float(_controller.call("simulation_time")) == paused_time,
		"biomass %.2f -> %.2f, time=%.1f" % [paused_before, paused_after, paused_time])
	clock.call("set_paused", false)

	# --- uproot is permanent ----------------------------------------------
	var uprooted: Dictionary = _controller.call("clear_plant", tile)
	var cleared: Dictionary = _controller.call("plant_info", tile)
	_check("uproot_removes_patch",
		bool(uprooted.get("ok", false)) and int(cleared.get("species", 0)) == 0
		and not bool(cleared.get("roots", true)),
		"species=%d roots=%s" % [int(cleared.get("species", 0)), str(cleared.get("roots", true))])
	_controller.call("debug_advance_ecology", 200.0)
	var never: Dictionary = _controller.call("plant_info", tile)
	_check("uprooted_does_not_regrow", int(never.get("species", 0)) == 0,
		"species=%d after 200s" % int(never.get("species", 0)))

	# --- corruption clears in the same transaction ------------------------
	var victim: Vector2i = _find_plantable(TypesScript.WILD)
	_check("corruption_fixture_cell", victim != NO_TILE, "tile=%s" % str(victim))
	if victim == NO_TILE:
		return
	_controller.call("debug_set_plant", victim, TypesScript.WILD, maximum, true)
	var corrupted: Dictionary = _controller.call("corrupt_tile", victim, 1)
	var corrupted_info: Dictionary = _controller.call("plant_info", victim)
	_check("corruption_clears_plant_atomically",
		bool(corrupted.get("ok", false)) and int(corrupted.get("plants_cleared", 0)) >= 1
		and int(corrupted.get("dropped", -1)) == 0
		and int(corrupted_info.get("species", 1)) == 0
		and not bool(corrupted_info.get("roots", true))
		and bool(corrupted_info.get("corrupted", false)),
		"cleared=%d dropped=%d species=%d roots=%s corruption=%s" % [
			int(corrupted.get("plants_cleared", -1)), int(corrupted.get("dropped", -1)),
			int(corrupted_info.get("species", -1)), str(corrupted_info.get("roots", true)),
			str(corrupted_info.get("corrupted", false))])
	_controller.call("debug_advance_ecology", 200.0)
	var still: Dictionary = _controller.call("plant_info", victim)
	_check("corruption_blocks_growth",
		int(still.get("species", 1)) == 0 and bool(still.get("corrupted", false)),
		"species=%d corruption=%s" % [int(still.get("species", 1)), str(still.get("corrupted", false))])

	# --- the same rule through the single-cell rule, not just the batch ----
	var data: Object = _controller.call("debug_ecology_chunk", victim)
	var local: Vector2i = CoordsScript.world_to_local_tile(victim)
	var refused: Dictionary = PlantEcologyScript.try_establish(data, local, 3, 1000.0, CoordsScript.SEED)
	_check("corrupted_cell_refuses_germination",
		not bool(refused.get("ok", false)) and str(refused.get("reason", "")) == "corrupted",
		"reason=%s" % str(refused.get("reason", "")))


## Review item 3: a corruption event is centred on a world position, so it must
## work wherever that position is -- including on a chunk border, where the area
## necessarily spans two chunks, and on a corner, where it spans four.
##
## Every case asserts the same three things: the call succeeds, the affected
## chunk count is the number the geometry implies, and every cell inside the
## radius is corrupted with no plant left on it (the plant clearing happens in
## the same transaction, design §3).
func _test_corruption_area() -> void:
	_clear_fixture()
	await _wait_frames(2)
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(_fixture_chunk)
	var maximum: float = TypesScript.max_biomass(TypesScript.WILD)

	# Interior: a control case that must not spill into a neighbour.
	var interior: Vector2i = origin + Vector2i(16, 16)
	var interior_plant: Vector2i = _find_plantable(TypesScript.WILD)
	if interior_plant != NO_TILE:
		_controller.call("debug_set_plant", interior_plant, TypesScript.WILD, maximum, true)
	var interior_result: Dictionary = _controller.call("corrupt_tile", interior, 2)
	_check("corruption_interior_single_chunk",
		bool(interior_result.get("ok", false)) and int(interior_result.get("chunk_count", -1)) == 1
		and _area_corrupted(interior, 2),
		"chunks=%d error=%s" % [int(interior_result.get("chunk_count", -1)),
			str(interior_result.get("reason", ""))])

	# Four edges: two chunks each.
	var edges: Dictionary = {
		"left": origin + Vector2i(0, 16),
		"right": origin + Vector2i(CoordsScript.CHUNK_SIZE - 1, 16),
		"top": origin + Vector2i(16, 0),
		"bottom": origin + Vector2i(16, CoordsScript.CHUNK_SIZE - 1),
	}
	var edge_ok: bool = true
	var edge_detail: Array = []
	for name in edges.keys():
		var center: Vector2i = edges[name]
		var result: Dictionary = _controller.call("corrupt_tile", center, 2)
		var chunks: int = int(result.get("chunk_count", -1))
		edge_detail.append("%s=%d" % [str(name), chunks])
		if not bool(result.get("ok", false)) or chunks != 2 or not _area_corrupted(center, 2):
			edge_ok = false
	_check("corruption_crosses_all_four_edges", edge_ok, ", ".join(edge_detail))

	# Four corners: four chunks each.
	var corners: Array = [
		origin,
		origin + Vector2i(CoordsScript.CHUNK_SIZE - 1, 0),
		origin + Vector2i(0, CoordsScript.CHUNK_SIZE - 1),
		origin + Vector2i(CoordsScript.CHUNK_SIZE - 1, CoordsScript.CHUNK_SIZE - 1),
	]
	var corner_ok: bool = true
	var corner_detail: Array = []
	for center in corners:
		var result: Dictionary = _controller.call("corrupt_tile", center, 2)
		var chunks: int = int(result.get("chunk_count", -1))
		corner_detail.append("%s=%d" % [str(center), chunks])
		if not bool(result.get("ok", false)) or chunks != 4 or not _area_corrupted(center, 2):
			corner_ok = false
	_check("corruption_crosses_all_four_corners", corner_ok, ", ".join(corner_detail))

	# A centre in an area the player never visited: the chunk is not active and
	# not cached, so the write has to go through generation + the save session
	# and still be there for the next load.
	var far_center: Vector2i = origin + Vector2i(CoordsScript.CHUNK_SIZE * 8 + 16, 16)
	var far_chunk: Vector2i = CoordsScript.world_to_chunk(far_center)
	var far_result: Dictionary = _controller.call("corrupt_tile", far_center, 1)
	_check("corruption_reaches_unloaded_chunk",
		bool(far_result.get("ok", false)) and int(far_result.get("chunk_count", -1)) == 1
		and bool(_controller.call("session_has_chunk", far_chunk)),
		"chunks=%d staged=%s" % [int(far_result.get("chunk_count", -1)),
			str(bool(_controller.call("session_has_chunk", far_chunk)))])

	# Persistence: after a save, EVERY chunk the corner case touched carries the
	# same event. A partial write would leave the corner partly uncorrupted
	# after a reload, which is exactly the inconsistency this test is for.
	var corner: Vector2i = origin
	_controller.call("corrupt_tile", corner, 2)
	var saved: bool = bool(_controller.call("save_slot", SLOT_MAIN))
	_check("corruption_area_saved", saved, str(_controller.call("last_save_error")))
	var raw: Dictionary = _read_raw_slot(SLOT_MAIN)
	var first_chunk: Vector2i = CoordsScript.world_to_chunk(corner - Vector2i(2, 2))
	var last_chunk: Vector2i = CoordsScript.world_to_chunk(corner + Vector2i(2, 2))
	var persisted: int = 0
	var expected: int = 0
	var missing: Array = []
	for cy in range(first_chunk.y, last_chunk.y + 1):
		for cx in range(first_chunk.x, last_chunk.x + 1):
			expected += 1
			var record: Dictionary = _find_chunk_record(raw, Vector2i(cx, cy))
			if record.is_empty():
				missing.append(str(Vector2i(cx, cy)))
				continue
			var corrupted_cells: Array = (record.get("ecology", {}) as Dictionary).get("corrupted", [])
			var chunk_origin: Vector2i = CoordsScript.chunk_to_world_origin(Vector2i(cx, cy))
			var want: int = 0
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					var local: Vector2i = corner + Vector2i(dx, dy) - chunk_origin
					if local.x >= 0 and local.y >= 0 and local.x < CoordsScript.CHUNK_SIZE and local.y < CoordsScript.CHUNK_SIZE:
						want += 1
			if corrupted_cells.size() >= want and want > 0:
				persisted += 1
	_check("corruption_area_persisted_in_every_chunk",
		expected == 4 and persisted == expected,
		"chunks=%d written=%d missing=%s" % [expected, persisted, str(missing)])


## True when every cell of the world square is corrupted and plant-free. Cells in
## chunks that are not loaded are skipped: "cannot observe" is not "not applied".
func _area_corrupted(center: Vector2i, radius: int) -> bool:
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var info: Dictionary = _controller.call("plant_info", Vector2i(center.x + dx, center.y + dy))
			if not bool(info.get("available", false)):
				continue
			if not bool(info.get("corrupted", false)) or int(info.get("species", 0)) != 0:
				return false
	return true


func _test_dispersal() -> void:
	# A second clean start: the rule tests above left a tree and a corrupted
	# patch behind, and "no source in range" must not be proven by accident.
	_clear_fixture()
	await _wait_frames(2)
	var data: Object = _controller.call("debug_ecology_chunk", _fixture_center())
	if data == null:
		_check("dispersal_chunk_available", false, "fixture chunk not active")
		return
	_check("dispersal_chunk_available", true, "chunk=%s" % str(_fixture_chunk))

	var empty_target: Vector2i = _find_local_plantable(data, TypesScript.WILD)
	_check("dispersal_fixture_cell", empty_target != NO_TILE, "local=%s" % str(empty_target))
	if empty_target == NO_TILE:
		return
	# No mature plant anywhere in the cleared fixture: nothing may germinate.
	var without_source: Dictionary = PlantEcologyScript.try_establish(data, empty_target, 0, 0.0, CoordsScript.SEED)
	_check("establish_requires_source",
		not bool(without_source.get("ok", false))
		and str(without_source.get("reason", "")) == "no mature source in range",
		"reason=%s" % str(without_source.get("reason", "")))

	# A mature source next door makes germination possible; a slice is picked
	# where the deterministic roll passes.
	var source: Vector2i = _find_source_local(data, empty_target, TypesScript.WILD)
	_check("dispersal_source_cell", source != NO_TILE, "local=%s" % str(source))
	if source == NO_TILE:
		return
	_set_local_plant(data, source, TypesScript.WILD, TypesScript.max_biomass(TypesScript.WILD), true)
	var established: Dictionary = {}
	var used_slice: int = -1
	for slice in 200:
		var attempt: Dictionary = PlantEcologyScript.try_establish(data, empty_target, slice, 0.0, CoordsScript.SEED)
		if bool(attempt.get("ok", false)):
			established = attempt
			used_slice = slice
			break
	_check("establish_from_mature_source", not established.is_empty(),
		"slice=%d species=%s distance=%s" % [used_slice, str(established.get("species", -1)),
			str(established.get("distance", -1))])
	if not established.is_empty():
		_check("establish_seedling_is_immature",
			TypesScript.seedling_biomass(int(established.get("species", 0))) < TypesScript.mature_biomass(int(established.get("species", 0))),
			"seedling=%.1f mature=%.1f" % [
				TypesScript.seedling_biomass(int(established.get("species", 0))),
				TypesScript.mature_biomass(int(established.get("species", 0)))])
		_check("establish_respects_seed_range",
			int(established.get("distance", 99)) <= TypesScript.seed_range(int(established.get("species", 0))),
			"distance=%d range=%d" % [int(established.get("distance", 99)),
				TypesScript.seed_range(int(established.get("species", 0)))])

	# Occupied and unsuitable targets are refused, and refusal changes nothing.
	var occupied: Dictionary = PlantEcologyScript.try_establish(data, source, 5, 0.0, CoordsScript.SEED)
	_check("establish_refuses_occupied",
		not bool(occupied.get("ok", false)) and str(occupied.get("reason", "")) == "occupied",
		"reason=%s" % str(occupied.get("reason", "")))

	var stone: Object = ChunkDataScript.new(Vector2i(9, 9))
	stone.tiles.fill(TypesScript.TERRAIN_STONE)
	var unsuitable: Dictionary = PlantEcologyScript.try_establish(stone, Vector2i(4, 4), 5, 0.0, CoordsScript.SEED)
	_check("establish_refuses_unsuitable_terrain",
		not bool(unsuitable.get("ok", false)) and str(unsuitable.get("reason", "")) == "unsuitable terrain",
		"reason=%s" % str(unsuitable.get("reason", "")))

	# Identical state + identical slice index = identical result, in two
	# independently generated chunks.
	var left: Object = GeneratorScript.generate(Vector2i(11, 3))
	var right: Object = GeneratorScript.generate(Vector2i(11, 3))
	var target: Vector2i = _find_local_plantable(left, TypesScript.WILD)
	if target != NO_TILE:
		var src: Vector2i = _find_source_local(left, target, TypesScript.WILD)
		if src == NO_TILE:
			_check("establish_is_deterministic", false, "no source cell in the reference chunk")
			return
		for chunk in [left, right]:
			_set_local_plant(chunk, src, TypesScript.WILD, TypesScript.max_biomass(TypesScript.WILD), true)
		var first: Dictionary = {}
		var second: Dictionary = {}
		var slice_used: int = -1
		for slice in 200:
			var a: Dictionary = PlantEcologyScript.try_establish(left, target, slice, 0.0, CoordsScript.SEED)
			var b: Dictionary = PlantEcologyScript.try_establish(right, target, slice, 0.0, CoordsScript.SEED)
			if bool(a.get("ok", false)) or bool(b.get("ok", false)):
				first = a
				second = b
				slice_used = slice
				break
		_check("establish_is_deterministic",
			first == second and not first.is_empty(),
			"slice=%d left=%s right=%s" % [slice_used, str(first.get("ok", false)), str(second.get("ok", false))])
	else:
		_check("establish_is_deterministic", false, "no plantable cell in the reference chunk")


	# --- the cursor starts at the ecological origin -------------------------
	# Review item 2: a chunk that has never been simulated must be derived from
	# the baseline at t=0 plus every slice up to `now`. Starting the cursor at
	# `now` (the previous behaviour) silently skipped the whole history of an
	# area the player only just reached.
	var meadow: Object = _meadow_fixture(Vector2i(12, 4))
	_check("fresh_chunk_cursor_unset", meadow.plant_next_slice < 0.0,
		"cursor=%.1f" % meadow.plant_next_slice)
	var before_sources: Dictionary = _source_map(meadow, TypesScript.WILD)
	var first: Dictionary = PlantEcologyScript.advance_spread(meadow, 200.0, CoordsScript.SEED)
	var created: Array = first.get("created", [])
	_check("spread_starts_at_origin",
		bool(first.get("initialized", false)) and meadow.plant_next_slice > 0.0
		and meadow.plant_next_slice <= PlantEcologyScript.SPREAD_INTERVAL * float(PlantEcologyScript.MAX_SPREAD_SLICES_PER_TICK),
		"initialized=%s cursor=%.1f" % [str(first.get("initialized", false)), meadow.plant_next_slice])
	_check("advance_spread_creates_seedlings",
		created.size() > 0 and int(first.get("slices", 0)) == PlantEcologyScript.MAX_SPREAD_SLICES_PER_TICK,
		"created=%d slices=%d" % [created.size(), int(first.get("slices", -1))])
	# 200 s of world time is 10 slices; the first tick owes the other 8. The
	# backlog is reported, not hidden and not replayed in one burst.
	_check("spread_is_bounded_per_tick", int(first.get("backlog", -1)) == 8,
		"backlog=%d" % int(first.get("backlog", -1)))
	var range_ok: bool = true
	for idx_v in created:
		var idx: int = int(idx_v)
		var cell := Vector2i(idx % 32, int(idx / 32))
		if _nearest_source_distance(before_sources, cell) > TypesScript.seed_range(TypesScript.WILD):
			range_ok = false
	_check("spread_respects_seed_range", range_ok, "cells=%d range=%d" % [created.size(),
		TypesScript.seed_range(TypesScript.WILD)])

	# The backlog is drained slice by slice; once the chunk has reached `now`, a
	# further call at the same time must do nothing at all. Re-running a slice
	# would let a cleared cell germinate from an attempt that already happened.
	var drained: int = int(first.get("slices", 0))
	var guard: int = 0
	while guard < 32:
		var step: Dictionary = PlantEcologyScript.advance_spread(meadow, 200.0, CoordsScript.SEED)
		drained += int(step.get("slices", 0))
		guard += 1
		if int(step.get("slices", 0)) == 0:
			break
	var replay: Dictionary = PlantEcologyScript.advance_spread(meadow, 200.0, CoordsScript.SEED)
	_check("spread_slices_not_replayed",
		int(replay.get("slices", -1)) == 0 and (replay.get("created", []) as Array).is_empty()
		and not bool(replay.get("initialized", true)) and drained == 10,
		"drained=%d replay_slices=%d created=%d" % [drained, int(replay.get("slices", -1)),
			(replay.get("created", []) as Array).size()])

	# Two identical chunks first simulated at different world times converge on
	# the same state: the later one replays the same slices instead of jumping.
	var early: Object = _meadow_fixture(Vector2i(13, 4))
	var late: Object = _meadow_fixture(Vector2i(13, 4))
	PlantEcologyScript.advance_spread(early, 40.0, CoordsScript.SEED)
	var early_slices: int = _drain_local(early, 600.0)
	var late_slices: int = _drain_local(late, 600.0)
	_check("spread_catch_up_is_time_independent",
		PlantEcologyScript.signature(early) == PlantEcologyScript.signature(late)
		and absf(float(early.plant_next_slice) - float(late.plant_next_slice)) < 0.001
		and early_slices + 2 == late_slices and late_slices > 0,
		"slices=%d+2 vs %d, cursor=%.1f/%.1f" % [early_slices, late_slices,
			early.plant_next_slice, late.plant_next_slice])

	# --- across the chunk border -------------------------------------------
	# The ecological neighbourhood is a world-space square, not a chunk-shaped
	# one: a target on the edge column must still see a mature plant one tile
	# away in the neighbouring chunk. Issue #21 requires this to be correct and
	# to stay independent of which chunks happen to be loaded.
	var border: Object = ChunkDataScript.new(Vector2i(6, 6))
	border.tiles.fill(TypesScript.TERRAIN_GRASS)
	var cross_target := Vector2i(0, 12)
	var border_origin: Vector2i = CoordsScript.chunk_to_world_origin(border.coord)
	# The source sits in the previous chunk, one tile left of the target.
	var cross_source_world := Vector2i(border_origin.x - 1, border_origin.y + cross_target.y)
	var with_source := func(world_tile: Vector2i) -> Dictionary:
		if world_tile == cross_source_world:
			return {
				"species": TypesScript.WILD,
				"biomass": TypesScript.max_biomass(TypesScript.WILD),
				"corrupted": false,
			}
		return {"species": TypesScript.NONE, "biomass": 0.0, "corrupted": false}

	var plain: Dictionary = _attempt_slices(border, cross_target, 200, Callable())
	var bridged: Dictionary = _attempt_slices(border, cross_target, 200, with_source)
	_check("cross_chunk_source_requires_provider",
		int(plain.get("ok", -1)) == 0 and int(plain.get("distance", 0)) < 0,
		"established=%d" % int(plain.get("ok", -1)))
	_check("cross_chunk_source_accepted",
		int(bridged.get("ok", 0)) > 0 and int(bridged.get("distance", -1)) == 1,
		"established=%d first_slice=%d distance=%d" % [int(bridged.get("ok", 0)),
			int(bridged.get("first_slice", -1)), int(bridged.get("distance", -1))])
	# Same state, same slice index, same answer -- the provider is not a hidden
	# source of randomness or load-order dependence.
	var again: Dictionary = _attempt_slices(border, cross_target, 200, with_source)
	_check("cross_chunk_source_is_deterministic",
		int(again.get("ok", -1)) == int(bridged.get("ok", -2))
		and int(again.get("first_slice", -1)) == int(bridged.get("first_slice", -2)),
		"again=%d/%d first=%d/%d" % [int(again.get("ok", -1)), int(bridged.get("ok", -1)),
			int(again.get("first_slice", -1)), int(bridged.get("first_slice", -1))])

	# The lookup the streamer hands to the tick: for a chunk nobody has touched
	# it must equal what the generator would have produced, and for the loaded
	# fixture chunk it must equal the live data.
	var far_chunk := Vector2i(12, 12)
	var untouched: Object = GeneratorScript.generate(far_chunk)
	var far_origin: Vector2i = CoordsScript.chunk_to_world_origin(far_chunk)
	var provider_matches: bool = true
	var sampled: int = 0
	for ly in [0, 7, 15, 23, 31]:
		for lx in [0, 11, 31]:
			var world := Vector2i(far_origin.x + lx, far_origin.y + ly)
			var cell: Dictionary = _controller.call("plant_cell_anywhere", world)
			var idx: int = ly * 32 + lx
			if cell.is_empty():
				provider_matches = false
				continue
			sampled += 1
			if int(cell.get("species", -1)) != int(untouched.plant_type[idx]) \
					or bool(cell.get("corrupted", false)) != (int(untouched.corruption[idx]) != 0) \
					or absf(float(cell.get("biomass", -1.0)) - float(untouched.plant_biomass[idx])) > 0.001:
				provider_matches = false
	_check("provider_matches_generation", provider_matches and sampled > 0,
		"cells=%d chunk=%s" % [sampled, str(far_chunk)])

	# ... and for the chunk that IS loaded, the lookup must agree with the live
	# data instead of falling back to the baseline.
	var live_origin: Vector2i = CoordsScript.chunk_to_world_origin(_fixture_chunk)
	var live_local := NO_TILE
	for ly in range(2, 30):
		for lx in range(2, 30):
			if int(data.plant_type[ly * 32 + lx]) != TypesScript.NONE:
				live_local = Vector2i(lx, ly)
				break
		if live_local != NO_TILE:
			break
	var live_world := Vector2i(live_origin.x + live_local.x, live_origin.y + live_local.y)
	var live_cell: Dictionary = _controller.call("plant_cell_anywhere", live_world)
	var live_info: Dictionary = _controller.call("plant_info", live_world)
	_check("provider_matches_live_chunk",
		live_local != NO_TILE and bool(live_info.get("available", false))
		and int(live_cell.get("species", -1)) == int(live_info.get("species", -2))
		and absf(float(live_cell.get("biomass", -1.0)) - float(live_info.get("biomass", -2.0))) < 0.001,
		"tile=%s provider=%s live=%.2f" % [str(live_world), str(live_cell.get("species", -1)),
			float(live_info.get("biomass", -1.0))])



## Second-round review (inline 4773095943): replaying history is not just
## counting slices -- the state at T must equal a world simulated from t=0 to T.
## Path A advances the chunk at every slice boundary. Path B visits it for the
## first time at T and drains the bounded backlog. Every field that records
## history is compared per cell, not just signature() (which omits plant_updated
## and the cursor).
func _test_historical_catchup() -> void:
	const TARGET: float = 200.0
	var interval: float = PlantEcologyScript.SPREAD_INTERVAL
	var coord := Vector2i(14, 4)
	var continuous: Object = _meadow_fixture(coord)
	var late: Object = _meadow_fixture(coord)

	# Path A: the chunk exists from t=0 and is advanced at every slice boundary.
	var t: float = 0.0
	while t < TARGET:
		t = minf(t + interval, TARGET)
		PlantEcologyScript.advance_spread(continuous, t, CoordsScript.SEED)

	# Path B: first visit at T, bounded slices through the shipped drain helper.
	var drained: int = _drain_local(late, TARGET)
	var expected: int = int(floor(TARGET / interval))
	_check("history_slice_count_matches",
		drained == expected and absf(float(late.plant_next_slice) - TARGET) < 0.001,
		"drained=%d expected=%d cursor=%.1f" % [drained, expected, float(late.plant_next_slice)])
	_check("history_cursor_equal",
		absf(float(continuous.plant_next_slice) - float(late.plant_next_slice)) < 0.001,
		"cursor=%.1f/%.1f" % [float(continuous.plant_next_slice), float(late.plant_next_slice)])

	var mismatches: Array = []
	for idx in PlantEcologyScript.CELL_COUNT:
		var a_type: int = int(continuous.plant_type[idx])
		var b_type: int = int(late.plant_type[idx])
		if a_type != b_type:
			mismatches.append("type@%d=%d/%d" % [idx, a_type, b_type])
			continue
		if absf(float(continuous.plant_biomass[idx]) - float(late.plant_biomass[idx])) > 0.001 \
				or int(continuous.plant_flags[idx]) != int(late.plant_flags[idx]) \
				or absf(float(continuous.plant_updated[idx]) - float(late.plant_updated[idx])) > 0.001 \
				or int(continuous.corruption[idx]) != int(late.corruption[idx]):
			mismatches.append("cell@%d b=%.3f/%.3f f=%d/%d u=%.1f/%.1f c=%d/%d" % [idx,
				float(continuous.plant_biomass[idx]), float(late.plant_biomass[idx]),
				int(continuous.plant_flags[idx]), int(late.plant_flags[idx]),
				float(continuous.plant_updated[idx]), float(late.plant_updated[idx]),
				int(continuous.corruption[idx]), int(late.corruption[idx])])
			if mismatches.size() >= 6:
				break
	_check("history_paths_identical_state", mismatches.is_empty(), "mismatches=%s" % str(mismatches))

	# Seedlings established by a historical slice must carry that slice's time
	# and have grown past their initial biomass by T. A catch-up that stamps all
	# newcomers with `now` fails this check even if the slice count is right.
	var historical: int = 0
	var grown_seedlings: int = 0
	for idx in PlantEcologyScript.CELL_COUNT:
		if int(late.plant_type[idx]) != TypesScript.WILD:
			continue
		var updated: float = float(late.plant_updated[idx])
		if updated > 0.0 and updated < TARGET:
			historical += 1
			if float(late.plant_biomass[idx]) > TypesScript.seedling_biomass(TypesScript.WILD) + 0.001:
				grown_seedlings += 1
	_check("history_seedling_stamped_at_slice_time", historical > 0 and grown_seedlings > 0,
		"seedlings=%d grown=%d" % [historical, grown_seedlings])


## Third-round review (6156249016): a historical slice must see the neighbour
## at that slice's time. Path A simulates both chunks from t=0; path B leaves the
## neighbour at the final world time and loads the target only then, draining
## the same bounded backlog through the time-aware provider. A provider that
## reads the neighbour's current state makes path B diverge as soon as the
## neighbour's mid-history seedling appears.
func _test_cross_chunk_history_determinism() -> void:
	const TARGET: float = 300.0
	const MID: float = 140.0
	const STEP: float = 20.0
	var source_coord := Vector2i(20, 20)
	var target_coord := Vector2i(21, 20)
	var source_origin: Object = _cross_source_fixture(source_coord)
	var target_origin: Object = _cross_target_fixture(target_coord)
	var source_a: Object = _cross_source_fixture(source_coord)
	var target_a: Object = _cross_target_fixture(target_coord)
	var source_origin_local := Vector2i(31, 12)
	var source_origin_world: Vector2i = CoordsScript.chunk_to_world_origin(source_coord) + source_origin_local

	var early_cell: Dictionary = {
		"species": int(source_origin.plant_type[source_origin_local.y * 32 + source_origin_local.x]),
		"biomass": float(source_origin.plant_biomass[source_origin_local.y * 32 + source_origin_local.x]),
	}
	# Path A: both chunks are advanced at every slice boundary. The neighbour
	# (lower chunk key) is ticked first, exactly like the replay view's order.
	var baseline_cache: Dictionary = {}
	var current_provider := func(world_tile: Vector2i, at_time: float) -> Dictionary:
		var c: Vector2i = CoordsScript.world_to_chunk(world_tile)
		if c == source_coord:
			return _provider_cell(source_a, world_tile)
		if c == target_coord:
			return _provider_cell(target_a, world_tile)
		return _baseline_provider_cell(world_tile, at_time, baseline_cache)
	var t: float = 0.0
	var source_matured_mid: bool = false
	while t < TARGET:
		t = minf(t + STEP, TARGET)
		PlantEcologyScript.advance_spread(source_a, t, CoordsScript.SEED, current_provider)
		PlantEcologyScript.advance_spread(target_a, t, CoordsScript.SEED, current_provider)
		if t >= MID and not source_matured_mid:
			for idx in PlantEcologyScript.CELL_COUNT:
				if idx % 32 != 31 or int(source_a.plant_type[idx]) != TypesScript.WILD:
					continue
				if float(source_a.plant_biomass[idx]) >= TypesScript.mature_biomass(TypesScript.WILD):
					source_matured_mid = true
					break

	var target_seed_time: float = -1.0
	for idx in PlantEcologyScript.CELL_COUNT:
		if int(target_a.plant_type[idx]) == TypesScript.NONE:
			continue
		var updated: float = float(target_a.plant_updated[idx])
		if updated > 0.0 and (target_seed_time < 0.0 or updated < target_seed_time):
			target_seed_time = updated
	_check("cross_history_neighbor_source_matures_midway",
		int(early_cell.get("species", TypesScript.WILD)) == TypesScript.NONE
		and source_matured_mid and target_seed_time > 0.0,
		"early=%d mid_mature=%s target_seed=%.1f" % [int(early_cell.get("species", -1)),
			str(source_matured_mid), target_seed_time])

	# Path B: the neighbour is already at T. The replay view reconstructs both
	# chunks from their deterministic origins, so each slice sees the neighbour
	# at its own historical time rather than at T.
	var history: Object = PlantHistoryViewScript.new(CoordsScript.SEED)
	history.call("add_chunk", source_origin)
	history.call("add_chunk", target_origin)
	var early_replay: Dictionary = history.call("cell_at", source_origin_world, 0.0)
	_check("cross_history_replay_starts_before_source",
		int(early_replay.get("species", TypesScript.WILD)) == TypesScript.NONE,
		"species=%d" % int(early_replay.get("species", -1)))
	var history_provider: Callable = Callable(history, "cell_at")
	history.call("begin_tick", PlantEcologyScript.MAX_SPREAD_SLICES_PER_TICK)
	var target_b: Object = _cross_target_fixture(target_coord)
	var first: Dictionary = PlantEcologyScript.advance_spread(
		target_b, TARGET, CoordsScript.SEED, history_provider)
	var expected_slices: int = int(floor(TARGET / STEP))
	_check("cross_history_budget_preserved",
		int(first.get("slices", -1)) == PlantEcologyScript.MAX_SPREAD_SLICES_PER_TICK
		and int(first.get("backlog", -1)) == expected_slices - PlantEcologyScript.MAX_SPREAD_SLICES_PER_TICK,
		"slices=%d backlog=%d" % [int(first.get("slices", -1)), int(first.get("backlog", -1))])
	var drained: int = int(first.get("slices", 0)) + _drain_local(
		target_b, TARGET, history_provider)
	var replayed_source: Object = history.call("snapshot", source_coord) as Object
	_check("cross_history_backlog_drained",
		drained == expected_slices
		and absf(float(target_b.plant_next_slice) - TARGET) < 0.001
		and replayed_source != null
		and absf(float(replayed_source.plant_next_slice) - TARGET) < 0.001,
		"drained=%d/%d target_cursor=%.1f neighbor_cursor=%s" % [drained, expected_slices,
			float(target_b.plant_next_slice), str(replayed_source.plant_next_slice)])

	var target_mismatches: Array = _ecology_state_mismatches(target_a, target_b)
	_check("cross_history_target_paths_identical", target_mismatches.is_empty(),
		"mismatches=%s" % str(target_mismatches))
	var neighbor_mismatches: Array = []
	if replayed_source == null:
		neighbor_mismatches.append("no replayed neighbor")
	else:
		neighbor_mismatches = _ecology_state_mismatches(source_a, replayed_source)
	_check("cross_history_neighbor_paths_identical", neighbor_mismatches.is_empty(),
		"mismatches=%s" % str(neighbor_mismatches))


## Review 6157493298: the standalone A/B check above must not be the only
## lifecycle under test. Here the clock jumps far into the future and the
## SHIPPED round-robin update_ecology() path drains the backlog over successive
## ticks. The neighbour replay is accounted per tick; it must stay flat and the
## per-chunk view must be reused instead of restarted from t=0.
func _test_cross_chunk_history_budget() -> void:
	var expected_budget: int = StreamerScript.MAX_HISTORY_VIEW_SLICES_PER_TICK
	var jump: float = 600.0
	var first_debt := _next_round_robin_debt(float(_controller.call("simulation_time")) + jump)
	var first: Dictionary = _controller.call("debug_advance_ecology", jump, false)
	var first_stats: Dictionary = first.get("stats", {})
	var samples: Array = []
	var created: Array = []
	var deferred: Array = []
	var stressed_ticks: int = int(_high_history_debt_tick(first_debt, first_stats))
	samples.append(int(first_stats.get("history_slices", -1)))
	created.append(int(first_stats.get("history_view_created", -1)))
	deferred.append(int(first_stats.get("history_budget_deferred", -1)))
	# Active areas can contain dozens of chunks and the shipped path only
	# touches two per tick. Run long enough that every active chunk has received
	# a view, then compare the late window with the warm-up window.
	for i in 33:
		var debt := _next_round_robin_debt(float(_controller.call("simulation_time")) + PlantEcologyScript.SPREAD_INTERVAL)
		var step: Dictionary = _controller.call(
			"debug_advance_ecology", PlantEcologyScript.SPREAD_INTERVAL, false)
		var stats: Dictionary = step.get("stats", {})
		stressed_ticks += int(_high_history_debt_tick(debt, stats))
		samples.append(int(stats.get("history_slices", -1)))
		created.append(int(stats.get("history_view_created", -1)))
		deferred.append(int(stats.get("history_budget_deferred", -1)))

	var split: int = 26
	var max_slices: int = 0
	var early_max: int = 0
	var late_max: int = 0
	var deferred_total: int = 0
	var samples_in_budget := true
	for i in samples.size():
		var value: int = int(samples[i])
		samples_in_budget = samples_in_budget and value >= 0 and value <= expected_budget
		max_slices = maxi(max_slices, value)
		if i < split:
			early_max = maxi(early_max, value)
		else:
			late_max = maxi(late_max, value)
		deferred_total += int(deferred[i])
	var late_created: int = 0
	for i in range(split, created.size()):
		late_created += int(created[i])
	var report: Dictionary = _controller.call("ecology_report")
	_check("cross_history_budget_bounded_in_real_streamer",
		int(first_stats.get("history_budget", -1)) == expected_budget \
			and stressed_ticks > 0 and deferred_total > 0 \
			and samples_in_budget and max_slices > 0 \
			and late_max <= early_max,
		"budget=%d initial_selected_debt=%s initial_spread_backlog=%d stressed_ticks=%d slices=%s max=%d early=%d late=%d deferred=%d" % [
			expected_budget, str(first_debt), int(first_stats.get("backlog", -1)), stressed_ticks, str(samples),
			max_slices, early_max, late_max, deferred_total])
	_check("cross_history_views_reused_not_rebuilt",
		int(report.get("history_views", 0)) > 0 and late_created == 0,
		"views=%d created_total=%d late_rebuilds=%d" % [int(report.get("history_views", 0)),
			int(report.get("history_view_created_total", 0)), late_created])


## Fixture-only observation: mirror the next round-robin selection, not the
## processing it will do. The caller samples and ticks without yielding.
func _next_round_robin_debt(deadline: float) -> Array[int]:
	var streamer: Object = _controller.get("_streamer")
	var debt: Array[int] = []
	if streamer == null:
		return debt
	var keys: Array = streamer.call("active_chunk_keys")
	if keys.is_empty():
		return debt
	var cursor: int = int(streamer.get("_ecology_cursor"))
	for i in keys.size():
		var key := str(keys[(cursor + i) % keys.size()]).split(",")
		var data: Object = streamer.call("get_active_chunk", Vector2i(int(key[0]), int(key[1])))
		if data == null:
			continue
		var plant_cursor := maxf(float(data.get("plant_next_slice")), 0.0)
		debt.append(floori(maxf(deadline - plant_cursor, 0.0) / PlantEcologyScript.SPREAD_INTERVAL))
		if debt.size() == StreamerScript.ECOLOGY_CHUNKS_PER_TICK:
			break
	return debt


func _high_history_debt_tick(debt: Array[int], stats: Dictionary) -> bool:
	if debt.is_empty() or int(stats.get("history_budget_deferred", 0)) <= 0:
		return false
	for due in debt:
		if due <= 10:
			return false
	return true

## Review 6158124615: `_ecology_baseline_cache` used to grow with every chunk the
## player had ever explored, because it had no limit and no eviction path. It is
## now a bounded LRU. This test overflows that bound through the shipped
## `_ecology_origin_for()` path and then proves an evicted chunk regenerates the
## exact same terrain and plant channels.
func _test_baseline_cache_bound() -> void:
	var streamer: Object = _controller.get("_streamer")
	_check("baseline_cache_streamer_available",
		streamer != null and streamer.has_method("debug_ecology_origin"),
		"streamer=%s" % str(streamer != null))
	if streamer == null or not streamer.has_method("debug_ecology_origin"):
		return
	var limit: int = int(StreamerScript.ECOLOGY_BASELINE_CACHE_LIMIT)
	# The real lifecycle above must already be bounded and must not have
	# thrashed: one view reads 9 baselines, so the warm working set cannot
	# exceed 9 per view and no eviction should have happened yet.
	var warm: Dictionary = streamer.call("ecology_stats")
	var views: int = int(warm.get("history_views", 0))
	var warm_size: int = int(warm.get("baseline_cache_size", -1))
	var warm_evicted: int = int(warm.get("baseline_evicted_total", -1))
	_check("baseline_cache_bounded_in_real_streamer",
		warm_size > 0 and warm_size <= mini(limit, views * 9) and warm_evicted == 0,
		"size=%d limit=%d views=%d evicted=%d" % [warm_size, limit, views, warm_evicted])

	# A far chunk no live test touches, so no overlay replaces its baseline with
	# live terrain and the comparison is pure deterministic generator output.
	var probe: Vector2i = Vector2i(311, 311)
	var probe_first: Object = streamer.call("debug_ecology_origin", probe)
	var first_sig: Dictionary = _baseline_signature(probe_first)
	var overflow: int = 16
	for i in range(limit + overflow):
		streamer.call("debug_ecology_origin", Vector2i(400 + i, 400))
	var full: Dictionary = streamer.call("ecology_stats")
	var full_size: int = int(full.get("baseline_cache_size", -1))
	var evicted: int = int(full.get("baseline_evicted_total", -1))
	_check("baseline_cache_size_capped_after_overflow",
		full_size == limit and evicted >= overflow,
		"size=%d limit=%d evicted=%d inserted=%d" % [full_size, limit, evicted,
			limit + overflow])

	# The probe was the oldest entry when the overflow started, so it is gone;
	# regenerating it must produce byte-identical terrain and plant channels.
	var probe_again: Object = streamer.call("debug_ecology_origin", probe)
	var again_sig: Dictionary = _baseline_signature(probe_again)
	var fresh_sig: Dictionary = _baseline_signature(
		GeneratorScript.generate(probe, CoordsScript.SEED))
	var replay_mismatches: Array = _baseline_mismatches(first_sig, again_sig)
	var generator_mismatches: Array = _baseline_mismatches(again_sig, fresh_sig)
	_check("baseline_cache_evicted_chunk_regenerates_identically",
		replay_mismatches.is_empty() and generator_mismatches.is_empty()
		and int(again_sig.get("plants", 0)) == int(first_sig.get("plants", 0)),
		"replay=%s generator=%s plants=%d/%d" % [str(replay_mismatches),
			str(generator_mismatches), int(again_sig.get("plants", -1)),
			int(first_sig.get("plants", -1))])

	# Sibling cached baselines must survive the eviction with the same content.
	var sibling: Vector2i = Vector2i(400 + limit + overflow - 1, 400)
	var sibling_first: Dictionary = _baseline_signature(
		streamer.call("debug_ecology_origin", sibling))
	var sibling_again: Dictionary = _baseline_signature(
		streamer.call("debug_ecology_origin", sibling))
	_check("baseline_cache_kept_entries_stay_identical",
		_baseline_mismatches(sibling_first, sibling_again).is_empty()
		and int(sibling_again.get("plants", 0)) > 0,
		"mismatches=%s plants=%d" % [
			str(_baseline_mismatches(sibling_first, sibling_again)),
			int(sibling_again.get("plants", -1))])


func _test_persistence() -> void:
	var clock: Object = _controller.get("simulation_clock")
	clock.call("set_paused", true)
	var maximum: float = TypesScript.max_biomass(TypesScript.WILD)

	# Record shape rules, unit level and without touching a slot.
	#
	# Bug this locks down: `modified` is cleared after a successful write, so a
	# second save of the same edited chunk looked "clean" and was downgraded to a
	# terrain-free ecology record -- the edit was still in memory but silently
	# gone from disk. A chunk that has ever carried terrain keeps carrying it.
	var edit_probe: Object = ChunkDataScript.new(Vector2i(21, 21))
	edit_probe.call("set_tile", Vector2i(1, 1), 7)
	edit_probe.set("modified", true)
	var edit_first: Dictionary = edit_probe.call("serialize_for_save")
	_check("edited_chunk_writes_terrain",
		edit_first.has("tiles_b64") and not bool(edit_first.get("ecology_only", false)),
		"fields=%s" % str(edit_first.keys()))
	edit_probe.call("mark_persisted")
	edit_probe.set("ecology_dirty", true)
	var edit_second: Dictionary = edit_probe.call("serialize_for_save")
	_check("edited_chunk_is_not_downgraded",
		edit_second.has("tiles_b64") and not bool(edit_second.get("ecology_only", false)),
		"fields=%s" % str(edit_second.keys()))
	var ambient_probe: Object = ChunkDataScript.new(Vector2i(21, 22))
	ambient_probe.set("ecology_dirty", true)
	ambient_probe.call("mark_persisted")
	var ambient_second: Dictionary = ambient_probe.call("serialize_for_save")
	_check("ambient_chunk_stays_sparse",
		bool(ambient_second.get("ecology_only", false)) and not ambient_second.has("tiles_b64"),
		"fields=%s" % str(ambient_second.keys()))

	var plant_tile: Vector2i = _find_plantable(TypesScript.WILD)
	_check("persistence_fixture_cell", plant_tile != NO_TILE, "tile=%s" % str(plant_tile))
	if plant_tile == NO_TILE:
		clock.call("set_paused", false)
		return
	_controller.call("debug_set_plant", plant_tile, TypesScript.WILD, maximum, true)
	_controller.call("harvest_plant", plant_tile, 7.0)
	var burned: Vector2i = _find_plantable(TypesScript.WILD)
	_controller.call("corrupt_tile", burned, 0)
	var expected: float = float((_controller.call("plant_info", plant_tile) as Dictionary).get("biomass", -1.0))

	var saved: bool = bool(_controller.call("save_slot", SLOT_MAIN))
	_check("save_slot_ok", saved, str(_controller.call("last_save_error")))

	var raw: Dictionary = _read_raw_slot(SLOT_MAIN)
	_check("save_records_ecology_version",
		int(raw.get("ecology_version", -1)) == PlantEcologyScript.SCHEMA_VERSION
		and int(raw.get("ecology_generator_version", -1)) == PlantEcologyScript.GENERATOR_VERSION,
		"ecology=%s generator=%s" % [str(raw.get("ecology_version", "?")),
			str(raw.get("ecology_generator_version", "?"))])

	var record: Dictionary = _find_chunk_record(raw, _fixture_chunk)
	var payload: Dictionary = record.get("ecology", {}) as Dictionary
	var plant_count: int = (payload.get("plants", []) as Array).size()
	_check("save_chunk_carries_ecology",
		not record.is_empty() and int(payload.get("version", -1)) == PlantEcologyScript.SCHEMA_VERSION
		and plant_count >= 1,
		"record=%s plants=%d" % [str(not record.is_empty()), plant_count])

	# Reload through the real session path: rebind + restore + repaint.
	var loaded: Dictionary = _controller.call("load_slot", SLOT_MAIN)
	_check("load_slot_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	await _wait_active(_fixture_chunk)
	await _wait_frames(2)
	var restored: Dictionary = _controller.call("plant_info", plant_tile)
	_check("load_restores_biomass",
		int(restored.get("species", 0)) == TypesScript.WILD
		and absf(float(restored.get("biomass", 0.0)) - expected) < 0.05,
		"biomass=%.2f expected=%.2f" % [float(restored.get("biomass", -1.0)), expected])
	var restored_burn: Dictionary = _controller.call("plant_info", burned)
	_check("load_restores_corruption", bool(restored_burn.get("corrupted", false)),
		"corruption=%s" % str(restored_burn.get("corrupted", false)))
	# The clock stays paused for the streaming section: unloading must preserve
	# the plant state by itself, not because the world happened to stand still.
	var home: Vector2 = _tile_center(_fixture_center())
	# Ten *chunks* away is past UNLOAD_RADIUS (5) but close enough that the far
	# area does not spend the whole budget generating chunks.
	var away_tile: Vector2i = _fixture_center() + Vector2i(320, 0)
	var away: Vector2 = _tile_center(away_tile)
	_controller.call("debug_move_camera", away)
	var unloaded: bool = false
	for i in 80:
		await get_tree().process_frame
		if not bool(_controller.call("chunk_active", _fixture_chunk)):
			unloaded = true
			break
	_check("fixture_chunk_unloaded", unloaded, "chunk=%s" % str(_fixture_chunk))
	_check("unloaded_chunk_staged", bool(_controller.call("session_has_chunk", _fixture_chunk)),
		"session=%s" % str(_controller.call("session_slot")))

	_controller.call("debug_move_camera", home)
	var reloaded: bool = await _wait_active(_fixture_chunk)
	await _wait_frames(3)
	var after_reload: Dictionary = _controller.call("plant_info", plant_tile)
	_check("unload_reload_preserves_state",
		reloaded and int(after_reload.get("species", 0)) == TypesScript.WILD
		and absf(float(after_reload.get("biomass", 0.0)) - expected) < 0.05,
		"species=%d biomass=%.2f expected=%.2f" % [
			int(after_reload.get("species", 0)), float(after_reload.get("biomass", -1.0)), expected])
	clock.call("set_paused", false)
	await _test_natural_persistence()
	await _test_slot_isolation()


## Review item 1: ecology the player never touched still has to persist.
##
## Nothing here harvests, clears, corrupts or injects a plant. The only change is
## ambient: growth, a dispersal seedling and the dispersal cursor. Those changes
## carry their own `ecology_dirty` flag and are written as a sparse ecology-only
## record, so they survive LRU eviction and a cold start without turning the
## chunk into a terrain edit (which would break save-slot isolation).
func _test_natural_persistence() -> void:
	_controller.call("start_new_world", SLOT_NATURAL)
	await _wait_frames(3)
	_choose_fixture()
	await _wait_active(_fixture_chunk)
	await _wait_frames(2)

	var drained: Dictionary = _controller.call("debug_ecology_drain", 600.0)
	_check("natural_catch_up_ran",
		int(drained.get("slices", 0)) > 0 and int(drained.get("backlog", 0)) == 0,
		"rounds=%d slices=%d backlog=%d" % [int(drained.get("rounds", 0)),
			int(drained.get("slices", 0)), int(drained.get("backlog", 0))])

	var origin: Vector2i = CoordsScript.chunk_to_world_origin(_fixture_chunk)
	var seedling: Dictionary = _controller.call("debug_find_plant",
		origin + Vector2i(1, 1), origin + Vector2i(30, 30), "young")
	_check("natural_seedling_exists", bool(seedling.get("found", false)),
		"tile=%s" % str(seedling.get("tile", NO_TILE)))
	if not bool(seedling.get("found", false)):
		return
	var tile: Vector2i = seedling.get("tile")
	var species: int = int(seedling.get("species", 0))
	var biomass: float = float(seedling.get("biomass", 0.0))
	var data: Object = _controller.call("debug_ecology_chunk", tile)
	if data == null:
		_check("natural_change_is_not_a_terrain_edit", false, "fixture chunk not active")
		return
	_check("natural_change_is_not_a_terrain_edit",
		not bool(data.modified) and bool(data.ecology_dirty),
		"modified=%s ecology_dirty=%s" % [str(bool(data.modified)), str(bool(data.ecology_dirty))])
	var cursor_before: float = float(data.plant_next_slice)

	# Freeze the clock so the biomass observed here is exactly what a reload has
	# to reproduce; otherwise the frames spent streaming would grow it a little.
	var clock: Object = _controller.get("simulation_clock")
	clock.call("set_paused", true)
	var saved: bool = bool(_controller.call("save_slot", SLOT_NATURAL))
	_check("natural_save_ok", saved, str(_controller.call("last_save_error")))

	var raw: Dictionary = _read_raw_slot(SLOT_NATURAL)
	var record: Dictionary = _find_chunk_record(raw, _fixture_chunk)
	_check("natural_record_is_sparse",
		not record.is_empty() and bool(record.get("ecology_only", false)) and not record.has("tiles_b64"),
		"fields=%s" % str(record.keys()))
	var payload: Dictionary = record.get("ecology", {}) as Dictionary
	var cells: Array = payload.get("plants", []) as Array
	var idx: int = _local_index(tile)
	var written: bool = false
	for entry in cells:
		if int((entry as Array)[0]) == idx:
			written = true
	_check("natural_seedling_written",
		written and absf(float(payload.get("next_slice", -1.0)) - cursor_before) < 0.001,
		"cells=%d cursor=%.1f expected=%.1f" % [cells.size(),
			float(payload.get("next_slice", -1.0)), cursor_before])

	# Unload past UNLOAD_RADIUS: the live object leaves the active set, so the
	# only way the seedling can come back is from the save.
	var home: Vector2 = _tile_center(_fixture_center())
	_controller.call("debug_move_camera", _tile_center(_fixture_center() + Vector2i(320, 0)))
	var unloaded: bool = false
	for i in 80:
		await get_tree().process_frame
		if not bool(_controller.call("chunk_active", _fixture_chunk)):
			unloaded = true
			break
	_check("natural_chunk_unloaded", unloaded, "chunk=%s" % str(_fixture_chunk))
	_check("natural_chunk_staged", bool(_controller.call("session_has_chunk", _fixture_chunk)),
		"session=%s" % str(_controller.call("session_slot")))

	var reloaded: Dictionary = _controller.call("load_slot", SLOT_NATURAL)
	_check("natural_cold_start_ok", bool(reloaded.get("ok", false)), str(reloaded.get("error", "")))
	_controller.call("debug_move_camera", home)
	await _wait_active(_fixture_chunk)
	await _wait_frames(2)
	var after: Dictionary = _controller.call("plant_info", tile)
	_check("natural_seedling_survives_cold_start",
		int(after.get("species", 0)) == species
		and absf(float(after.get("biomass", -1.0)) - biomass) < 0.05,
		"species=%d biomass=%.2f expected=%.2f" % [int(after.get("species", 0)),
			float(after.get("biomass", -1.0)), biomass])
	var after_data: Object = _controller.call("debug_ecology_chunk", tile)
	_check("natural_cursor_survives_cold_start",
		after_data != null and absf(float(after_data.plant_next_slice) - cursor_before) < 0.001,
		"cursor=%.1f expected=%.1f" % [
			float(after_data.plant_next_slice) if after_data != null else -1.0, cursor_before])
	clock.call("set_paused", false)


## Review items 1 and 4 together: two save slots that share a coordinate must not
## see each other's plants. Slot A holds a full patch there, slot B a seedling;
## after A -> B -> A each slot has to restore its own biomass.
func _test_slot_isolation() -> void:
	var clock: Object = _controller.get("simulation_clock")
	clock.call("set_paused", true)
	await _wait_frames(2)
	var tile: Vector2i = _find_plantable(TypesScript.WILD)
	if tile == NO_TILE:
		_check("isolation_fixture_cell", false, "no plantable tile")
		clock.call("set_paused", false)
		return
	_check("isolation_fixture_cell", true, "tile=%s" % str(tile))
	var full: float = TypesScript.max_biomass(TypesScript.WILD)
	var small: float = TypesScript.seedling_biomass(TypesScript.WILD)

	_controller.call("start_new_world", SLOT_ISOLATION_A)
	await _wait_frames(3)
	await _wait_active(_fixture_chunk)
	_controller.call("debug_set_plant", tile, TypesScript.WILD, full, true)
	_check("isolation_a_saved", bool(_controller.call("save_slot", SLOT_ISOLATION_A)),
		str(_controller.call("last_save_error")))

	_controller.call("start_new_world", SLOT_ISOLATION_B)
	await _wait_frames(3)
	await _wait_active(_fixture_chunk)
	_controller.call("debug_set_plant", tile, TypesScript.WILD, small, true)
	_check("isolation_b_saved", bool(_controller.call("save_slot", SLOT_ISOLATION_B)),
		str(_controller.call("last_save_error")))

	# `start_new_world` resets the clock (unpaused, time 0), so the pause set at
	# the top of the suite is gone by now. Pause again right after every load,
	# *before* waiting for frames: a rooted seedling keeps regrowing in real time,
	# and the exact biomass is only reproducible if no world time passes between
	# the load and the read (an earlier run drifted 3.00 -> 3.07 that way).
	var a_loaded: Dictionary = _controller.call("load_slot", SLOT_ISOLATION_A)
	_controller.call("set_simulation_paused", true)
	await _wait_active(_fixture_chunk)
	await _wait_frames(2)
	var a_info: Dictionary = _controller.call("plant_info", tile)
	_check("isolation_slot_a_state",
		bool(a_loaded.get("ok", false)) and absf(float(a_info.get("biomass", -1.0)) - full) < 0.05,
		"biomass=%.2f expected=%.2f" % [float(a_info.get("biomass", -1.0)), full])

	var b_loaded: Dictionary = _controller.call("load_slot", SLOT_ISOLATION_B)
	_controller.call("set_simulation_paused", true)
	await _wait_active(_fixture_chunk)
	await _wait_frames(2)
	var b_info: Dictionary = _controller.call("plant_info", tile)
	_check("isolation_slot_b_state",
		bool(b_loaded.get("ok", false)) and absf(float(b_info.get("biomass", -1.0)) - small) < 0.05,
		"biomass=%.2f expected=%.2f" % [float(b_info.get("biomass", -1.0)), small])
	clock.call("set_paused", false)


func _test_fog() -> void:
	# The previous suite ended right after a slot switch, where the streamer has
	# re-queued every chunk; wait until the fixture chunk is both active and
	# handed to the overlay, or "nothing is painted" could just mean "not yet".
	await _wait_active(_fixture_chunk)
	# Clean ground again: the fog checks turn on what is actually painted, and a
	# leftover sprite from an earlier check would make "nothing drawn" unprovable.
	_clear_fixture()
	await _wait_frames(2)
	var maximum: float = TypesScript.max_biomass(TypesScript.WILD)
	var young: float = TypesScript.seedling_biomass(TypesScript.WILD)
	var tile: Vector2i = _find_plantable(TypesScript.WILD)
	if tile == NO_TILE:
		_check("fog_fixture_cell", false, "no plantable tile")
		return
	_check("fog_fixture_cell", true, "tile=%s" % str(tile))
	_controller.call("debug_set_plant", tile, TypesScript.WILD, maximum, true)
	_controller.call("teleport_colonist", 0, _tile_center(tile))
	await _wait_frames(4)
	var visible_kind: String = str(_controller.call("rendered_plant_kind", tile))
	_check("fog_visible_draws_plant", visible_kind == "vegetation_mature", "kind=%s" % visible_kind)

	# Walk away just far enough that the tile is EXPLORED but the chunk is still
	# active -- the memory must be used instead of the live value.
	_controller.call("teleport_colonist", 0, _tile_center(tile + Vector2i(0, 20)))
	await _wait_frames(4)
	var dim_kind: String = str(_controller.call("rendered_plant_kind", tile))
	_check("fog_explored_shows_dimmed_memory", dim_kind == "dim_vegetation_mature", "kind=%s" % dim_kind)

	# Change the world while the tile is hidden: the drawing must not follow,
	# because that would be reading a chunk the player cannot see.
	_controller.call("debug_set_plant", tile, TypesScript.WILD, young, true)
	await _wait_frames(4)
	var still_dim: String = str(_controller.call("rendered_plant_kind", tile))
	_check("fog_hidden_memory_not_refreshed", still_dim == "dim_vegetation_mature", "kind=%s" % still_dim)

	# Back in view: the live value, not the memory.
	_controller.call("teleport_colonist", 0, _tile_center(tile))
	await _wait_frames(4)
	var refreshed: String = str(_controller.call("rendered_plant_kind", tile))
	_check("fog_visible_refreshes_from_live", refreshed == "vegetation_young", "kind=%s" % refreshed)

	# A tile that was never seen keeps its plants hidden entirely.
	var hidden_tile: Vector2i = _farthest_unexplored_cell()
	if hidden_tile == NO_TILE:
		_check("fog_unexplored_draws_nothing", false, "no unexplored cell in the fixture")
		return
	_controller.call("debug_set_plant", hidden_tile, TypesScript.WILD, maximum, true)
	await _wait_frames(2)
	var hidden_kind: String = str(_controller.call("rendered_plant_kind", hidden_tile))
	var hidden_info: Dictionary = _controller.call("plant_info", hidden_tile)
	_check("fog_unexplored_draws_nothing",
		hidden_kind == "none" and int(hidden_info.get("species", 0)) == TypesScript.WILD,
		"kind=%s data_species=%d tile=%s" % [hidden_kind, int(hidden_info.get("species", 0)), str(hidden_tile)])

	# --- the remembered plant is persisted, not view-local ------------------
	# Review item 4. The overlay must be able to draw a plant it did not see in
	# this process: the observation comes from the exploration payload, so a
	# cold start shows the same dimmed plant, and loading a different slot's
	# memory for the same coordinate replaces it completely instead of blending.
	var mem_tile: Vector2i = _farthest_unexplored_cell()
	if mem_tile == NO_TILE:
		_check("fog_memory_fixture_cell", false, "no unexplored cell")
		return
	var payload_a: Dictionary = {
		"version": ExplorationScript.STATE_VERSION,
		"cells": [[mem_tile.x, mem_tile.y, TypesScript.TERRAIN_GRASS, 0, 0, 0, 0,
			ExplorationScript.encode_plant(TypesScript.WILD, true, false),
			0]],
	}
	_controller.call("apply_exploration", payload_a)
	await _wait_frames(3)
	var restored_kind: String = str(_controller.call("rendered_plant_kind", mem_tile))
	_check("fog_memory_restored_from_payload", restored_kind == "dim_vegetation_mature",
		"kind=%s tile=%s" % [restored_kind, str(mem_tile)])

	var payload_b: Dictionary = {
		"version": ExplorationScript.STATE_VERSION,
		"cells": [[mem_tile.x, mem_tile.y, TypesScript.TERRAIN_GRASS, 0, 0, 0, 0,
			ExplorationScript.encode_plant(TypesScript.NONE, false, true),
			0]],
	}
	_controller.call("apply_exploration", payload_b)
	await _wait_frames(3)
	var slot_kind: String = str(_controller.call("rendered_plant_kind", mem_tile))
	_check("fog_memory_follows_slot", slot_kind == "dim_corrupted",
		"kind=%s tile=%s" % [slot_kind, str(mem_tile)])

	# A version 2 payload (written before the plant channel) keeps its cells and
	# records "no observation" instead of inventing one.
	var payload_v2: Dictionary = {
		"version": ExplorationScript.V2_STATE_VERSION,
		"cells": [[mem_tile.x, mem_tile.y, TypesScript.TERRAIN_GRASS, 0, 0, 0, 0]],
	}
	_controller.call("apply_exploration", payload_v2)
	await _wait_frames(3)
	var migrated_kind: String = str(_controller.call("rendered_plant_kind", mem_tile))
	var memory: Dictionary = _controller.call("plant_memory_stats")
	_check("fog_memory_v2_migrates_without_plants",
		migrated_kind == "none" and int(memory.get("explored_cells", 0)) >= 1,
		"kind=%s cells=%d" % [migrated_kind, int(memory.get("explored_cells", 0))])


## Second-round review (inline 4773095956): the previous fog checks only fed
## hand-built payloads into apply_exploration() in memory. This one goes through
## the real file path -- fog observes a plant, save_slot() writes the
## ExplorationState payload, a fresh WorldSave reads it back, and load_slot()
## restores the EXPLORED rendering. Slot A and slot B observe DIFFERENT plants
## at the same world coordinate, so a cross-slot leak is visible.
func _test_fog_memory_file_roundtrip() -> void:
	var tile: Vector2i = _find_plantable(TypesScript.WILD)
	if tile == NO_TILE:
		_check("fog_file_fixture_cell", false, "no plantable tile")
		return
	var maximum: float = TypesScript.max_biomass(TypesScript.WILD)
	var away: Vector2i = tile + Vector2i(0, 20)

	# --- slot A: observe a mature wild plant at `tile` ----------------------
	_controller.call("apply_exploration", {"version": ExplorationScript.STATE_VERSION, "cells": []})
	_controller.call("start_new_world", SLOT_FOG_A)
	(_controller.get("simulation_clock") as Object).call("set_paused", true)
	await _wait_frames(3)
	_controller.call("debug_set_plant", tile, TypesScript.WILD, maximum, true)
	_controller.call("teleport_colonist", 0, _tile_center(tile))
	await _wait_frames(4)
	_controller.call("teleport_colonist", 0, _tile_center(away))
	await _wait_frames(4)
	var saved_a: bool = bool(_controller.call("save_slot", SLOT_FOG_A))
	var payload_a: Dictionary = (_read_raw_slot(SLOT_FOG_A).get("exploration", {}) as Dictionary)
	var code_a: int = _cell_plant_code(payload_a, tile)
	var seen_a: Dictionary = ExplorationScript.decode_plant(code_a)
	# Legacy-only plant observations intentionally keep the v4 payload.
	_check("fog_file_a_written",
		saved_a and int(payload_a.get("version", -1)) == ExplorationScript.V4_STATE_VERSION
		and code_a == 17 and int(seen_a.get("species", 0)) == TypesScript.WILD
		and bool(seen_a.get("mature", false)),
		"saved=%s version=%d code=%d tile=%s" % [str(saved_a), int(payload_a.get("version", -1)), code_a, str(tile)])

	# A brand new WorldSave instance is the cold-start read path: it must see
	# the same observation without anything left in the live controller.
	var fresh_a: Object = WorldSaveScript.new(SLOT_FOG_A)
	var result_a: Dictionary = fresh_a.call("load_world")
	var cold_a: Dictionary = (result_a.get("exploration", {}) as Dictionary)
	_check("fog_file_a_cold_read",
		bool(result_a.get("ok", false)) and _cell_plant_code(cold_a, tile) == code_a,
		"ok=%s cold=%d wrote=%d" % [str(result_a.get("ok", false)), _cell_plant_code(cold_a, tile), code_a])

	# --- slot B: same coordinate, different observation (corrupted ground) --
	_controller.call("apply_exploration", {"version": ExplorationScript.STATE_VERSION, "cells": []})
	_controller.call("start_new_world", SLOT_FOG_B)
	(_controller.get("simulation_clock") as Object).call("set_paused", true)
	await _wait_frames(3)
	var corrupt: Dictionary = _controller.call("corrupt_tile", tile, 0)
	_controller.call("teleport_colonist", 0, _tile_center(tile))
	await _wait_frames(4)
	_controller.call("teleport_colonist", 0, _tile_center(away))
	await _wait_frames(4)
	var saved_b: bool = bool(_controller.call("save_slot", SLOT_FOG_B))
	var payload_b: Dictionary = (_read_raw_slot(SLOT_FOG_B).get("exploration", {}) as Dictionary)
	var code_b: int = _cell_plant_code(payload_b, tile)
	var seen_b: Dictionary = ExplorationScript.decode_plant(code_b)
	_check("fog_file_b_written",
		saved_b and bool(corrupt.get("ok", false))
		and int(payload_b.get("version", -1)) == ExplorationScript.V4_STATE_VERSION
		and code_b == 32 and bool(seen_b.get("corrupted", false)),
		"saved=%s version=%d code=%d tile=%s" % [str(saved_b), int(payload_b.get("version", -1)), code_b, str(tile)])
	_check("fog_file_slots_have_different_memory", code_a >= 0 and code_b >= 0 and code_a != code_b,
		"a=%d b=%d" % [code_a, code_b])

	# --- real load_slot() restores each slot's own EXPLORED rendering -------
	var loaded_a: Dictionary = _controller.call("load_slot", SLOT_FOG_A)
	await _wait_frames(4)
	var kind_a: String = str(_controller.call("rendered_plant_kind", tile))
	_check("fog_file_reload_a_explored",
		bool(loaded_a.get("ok", false)) and kind_a == "dim_vegetation_mature",
		"ok=%s kind=%s" % [str(loaded_a.get("ok", false)), kind_a])

	var loaded_b: Dictionary = _controller.call("load_slot", SLOT_FOG_B)
	await _wait_frames(4)
	var kind_b: String = str(_controller.call("rendered_plant_kind", tile))
	_check("fog_file_reload_b_explored",
		bool(loaded_b.get("ok", false)) and kind_b == "dim_corrupted",
		"ok=%s kind=%s" % [str(loaded_b.get("ok", false)), kind_b])

	# The reloaded memory must also be the file's memory, not a leftover from
	# the previously loaded slot.
	var fresh_b: Object = WorldSaveScript.new(SLOT_FOG_B)
	var result_b: Dictionary = fresh_b.call("load_world")
	var cold_b: Dictionary = (result_b.get("exploration", {}) as Dictionary)
	var live_code: int = -1
	var state: Object = null
	var fog_obj: Object = _controller.get("fog") as Object
	if fog_obj != null:
		state = fog_obj.get("state") as Object
	if state != null and state.has_method("get_remembered_plant"):
		live_code = int((state.call("get_remembered_plant", tile) as Dictionary).get("code", -1))
	_check("fog_file_b_cold_read_matches_live",
		bool(result_b.get("ok", false)) and _cell_plant_code(cold_b, tile) == code_b
		and live_code == code_b,
		"cold=%d live=%d wrote=%d" % [_cell_plant_code(cold_b, tile), live_code, code_b])


## Packed plant observation recorded for `tile` in an ExplorationState payload.
## -1 means the payload has no cell for it.
func _cell_plant_code(payload: Dictionary, tile: Vector2i) -> int:
	for cell_v in (payload.get("cells", []) as Array):
		var cell: Array = cell_v as Array
		if cell.size() < 8:
			continue
		if int(cell[0]) == tile.x and int(cell[1]) == tile.y:
			return int(cell[7])
	return -1


# --------------------------------------------------------------------------
# legacy / broken modes
# --------------------------------------------------------------------------

func _run_legacy() -> void:
	await _wait_frames(4)
	if not _autoload_ran(SLOT_LEGACY, "ECO_LEGACY", LEGACY_REPORT_PATH):
		return
	_check("legacy_load_ok", not bool(_controller.call("load_failed")),
		str(_controller.call("load_failed_error")))
	# Acceptance #11: the migration only owns the plant channel. Terrain, surface
	# ore and ground piles must come back byte for byte, so the old chunk is
	# compared with what a fresh session decodes from the same file.
	var fixture: Dictionary = _read_raw_slot(SLOT_LEGACY)
	var fixture_record: Dictionary = {}
	for entry in (fixture.get("modified_chunks", []) as Array):
		if (entry as Dictionary).has("tiles_b64"):
			fixture_record = entry as Dictionary
			break
	var probe: Object = WorldSaveScript.new(SLOT_LEGACY)
	var probe_result: Dictionary = probe.call("load_world")
	var migrated: Object = null
	if bool(probe_result.get("ok", false)):
		migrated = probe.call("load_modified_chunk", str(fixture_record.get("key", "")))
	var migrated_record: Dictionary = migrated.serialize() if migrated != null else {}
	var same_channels: bool = not fixture_record.is_empty() and not migrated_record.is_empty()
	for field in ["tiles_b64", "surface_ore_ids_b64", "surface_ore_remaining_b64"]:
		if str(migrated_record.get(field, "")) != str(fixture_record.get(field, "")):
			same_channels = false
	# The v4 record no longer carries the old ground pair: the migrated stacks
	# must account for exactly the same number of units at the same cells.
	var fixture_counts: PackedByteArray = Marshalls.base64_to_raw(str(fixture_record.get("ground_ore_counts_b64", "")))
	var fixture_units: int = 0
	for count in fixture_counts:
		fixture_units += int(count)
	var stack_units: int = 0
	for stack in (migrated_record.get("item_stacks", []) as Array):
		stack_units += int((stack as Dictionary).get("count", 0))
	if fixture_units != stack_units:
		same_channels = false
	_check("legacy_terrain_and_ore_preserved", same_channels,
		"chunk=%s units=%d/%d" % [str(fixture_record.get("key", "?")), stack_units, fixture_units])
	# The world resumes from the file's clock (it keeps advancing while the scene
	# runs, so this asserts "resumed from 500", not "frozen at 500").
	_check("legacy_world_time_preserved",
		absf(float(_controller.call("simulation_time")) - LEGACY_WORLD_TIME) < 1.0,
		"world_time=%.2f" % float(_controller.call("simulation_time")))
	var chunk := _chunk_of_record(SLOT_LEGACY)
	var active: bool = await _wait_active(chunk)
	await _wait_frames(2)
	_check("legacy_chunk_active", active, "chunk=%s" % str(chunk))
	var counts: Dictionary = _controller.call("debug_plant_counts",
		CoordsScript.chunk_to_world_origin(chunk),
		CoordsScript.chunk_to_world_origin(chunk) + Vector2i(31, 31))
	_check("legacy_ecology_rebuilt", int(counts.get("plants", 0)) > 0,
		"plants=%d mature=%d" % [int(counts.get("plants", 0)), int(counts.get("mature", 0))])

	# The rebuilt baseline is caught up to the file's own world time, so a plant
	# that was never touched is at its maximum -- not a freshly generated 80%.
	var sample: Vector2i = _first_plant_tile(chunk)
	var sample_info: Dictionary = _controller.call("plant_info", sample)
	_check("legacy_plants_caught_up",
		int(sample_info.get("species", 0)) != 0
		and absf(float(sample_info.get("biomass", 0.0)) - float(sample_info.get("max_biomass", 0.0))) < 0.01,
		"biomass=%.2f max=%.2f" % [float(sample_info.get("biomass", 0.0)), float(sample_info.get("max_biomass", 0.0))])

	var saved: bool = bool(_controller.call("save_slot", SLOT_LEGACY))
	var raw: Dictionary = _read_raw_slot(SLOT_LEGACY)
	_check("legacy_resave_has_ecology",
		saved and int(raw.get("ecology_version", -1)) == PlantEcologyScript.SCHEMA_VERSION,
		"saved=%s ecology=%s" % [str(saved), str(raw.get("ecology_version", "?"))])

	# Older root versions: a version 2 file without any ecology marker still
	# loads, because the baseline is a pure function of seed + coordinate.
	var v2: Dictionary = _read_raw_slot(SLOT_LEGACY_V2)
	if v2.is_empty():
		_check("legacy_v2_payload_present", false, "fixture missing")
	else:
		var session: Object = WorldSaveScript.new(SLOT_LEGACY_V2)
		var loaded: Dictionary = session.call("load_world")
		_check("legacy_v2_loads",
			bool(loaded.get("ok", false)) and bool(loaded.get("legacy_ecology", false)),
			"ok=%s legacy_ecology=%s error=%s" % [str(loaded.get("ok", false)),
				str(loaded.get("legacy_ecology", "?")), str(loaded.get("error", ""))])
		var rebuilt: Object = session.call("load_modified_chunk", CoordsScript.chunk_key(Vector2i(2, -1)))
		_check("legacy_v2_rebuilt_chunk_has_plants",
			rebuilt != null and PlantEcologyScript.count_plants(rebuilt) > 0,
			"plants=%d" % (PlantEcologyScript.count_plants(rebuilt) if rebuilt != null else -1))

	# Sparse record: the terrain must come back identical to a fresh generation,
	# and the plant layer must come from the record (including the cursor).
	var sparse_session: Object = WorldSaveScript.new(SLOT_SPARSE)
	var sparse_loaded: Dictionary = sparse_session.call("load_world")
	_check("sparse_record_loads", bool(sparse_loaded.get("ok", false)), str(sparse_loaded.get("error", "")))
	var sparse_chunk: Object = sparse_session.call("load_modified_chunk", CoordsScript.chunk_key(Vector2i(2, -1)))
	var generated_chunk: Object = GeneratorScript.generate(Vector2i(2, -1))
	_check("sparse_record_rebuilds_terrain",
		sparse_chunk != null and str(sparse_chunk.call("hash_tiles")) == str(generated_chunk.call("hash_tiles")),
		"terrain from generator")
	_check("sparse_record_restores_plants",
		sparse_chunk != null and int(sparse_chunk.plant_type[5]) == TypesScript.WILD
		and absf(float(sparse_chunk.plant_next_slice) - 40.0) < 0.001
		and not bool(sparse_chunk.modified) and bool(sparse_chunk.ecology_only_persisted),
		"species=%d cursor=%.1f persisted_sparse=%s" % [
			int(sparse_chunk.plant_type[5]) if sparse_chunk != null else -1,
			float(sparse_chunk.plant_next_slice) if sparse_chunk != null else -1.0,
			str(bool(sparse_chunk.ecology_only_persisted)) if sparse_chunk != null else "?"])
	_finish(LEGACY_REPORT_PATH, "ECO_LEGACY")


func _run_broken() -> void:
	await _wait_frames(4)
	if not _autoload_ran(SLOT_BROKEN, "ECO_BROKEN", BROKEN_REPORT_PATH):
		return
	_check("broken_autoload_failed", bool(_controller.call("load_failed")),
		"error=%s" % str(_controller.call("load_failed_error")))
	_check("broken_error_names_the_chunk",
		str(_controller.call("load_failed_error")).contains("modified_chunks[0]")
		and str(_controller.call("load_failed_error")).contains("ecology"),
		str(_controller.call("load_failed_error")))
	_check("broken_save_blocked", not bool(_controller.call("save_slot", SLOT_BROKEN)),
		"save_blocked=%s" % str(bool(_controller.call("save_blocked"))))

	# A cell that is both corrupted and vegetated is corruption, not a save.
	var mixed: Dictionary = WorldSaveScript.new(SLOT_BAD_MIXED).call("load_world")
	_check("broken_corrupted_plant_rejected", not bool(mixed.get("ok", false)),
		str(mixed.get("error", "")))
	# Unknown schema version and a missing generator version are refused too.
	var bad_version: Dictionary = WorldSaveScript.new(SLOT_BAD_VERSION).call("load_world")
	_check("broken_future_ecology_version_rejected",
		not bool(bad_version.get("ok", false)) and str(bad_version.get("error", "")).contains("ecology version mismatch"),
		str(bad_version.get("error", "")))
	var bad_generator: Dictionary = WorldSaveScript.new(SLOT_BAD_GENERATOR).call("load_world")
	_check("broken_missing_generator_version_rejected",
		not bool(bad_generator.get("ok", false))
		and str(bad_generator.get("error", "")).contains("missing ecology_generator_version"),
		str(bad_generator.get("error", "")))
	# The sparse (terrain-free) record has its own ways to be wrong: an ecology
	# payload that does not decode, and a record that claims to be sparse while
	# also shipping terrain (which would leave two answers for the same chunk).
	var bad_sparse: Dictionary = WorldSaveScript.new(SLOT_BAD_SPARSE).call("load_world")
	_check("broken_sparse_payload_rejected",
		not bool(bad_sparse.get("ok", false))
		and str(bad_sparse.get("error", "")).contains("ecology payload is missing or invalid"),
		str(bad_sparse.get("error", "")))
	var ambiguous: Dictionary = WorldSaveScript.new(SLOT_BAD_SPARSE_TERRAIN).call("load_world")
	_check("broken_sparse_with_terrain_rejected",
		not bool(ambiguous.get("ok", false))
		and str(ambiguous.get("error", "")).contains("ecology-only but also carries terrain"),
		str(ambiguous.get("error", "")))
	_finish(BROKEN_REPORT_PATH, "ECO_BROKEN")


# --------------------------------------------------------------------------
# shot mode
# --------------------------------------------------------------------------

func _run_shot() -> void:
	if _shot_prefix == "":
		_check("shot_prefix_given", false, "run with --uf-eco-shot-prefix")
		_finish(SHOT_REPORT_PATH, "ECO_SHOT")
		return
	await _wait_frames(3)
	_controller.call("start_new_world", SLOT_MAIN)
	await _wait_frames(3)
	_choose_fixture()
	await _wait_active(_fixture_chunk)
	await _wait_frames(2)

	var species: int = TypesScript.WILD
	var tile: Vector2i = _find_plantable(species)
	_check("shot_fixture_cell", tile != NO_TILE, "tile=%s species=%s" % [str(tile), TypesScript.name_for(species)])
	if tile == NO_TILE:
		_finish(SHOT_REPORT_PATH, "ECO_SHOT")
		return
	# A mature patch to look at: the fixture cell is empty by design, so the
	# screenshot needs an actual plant rather than bare ground.
	_controller.call("debug_set_plant", tile, species, TypesScript.max_biomass(species), true)
	# Stand the colonist one tile off the plant: on the same tile the selection
	# ring and the sprite cover exactly what the screenshot is meant to show.
	_controller.call("teleport_colonist", 0, _tile_center(tile + Vector2i(0, 2)))
	_controller.call("debug_move_camera", _tile_center(tile))
	# The evidence shots are read at tile scale: zoom in so a 16px plant is
	# actually legible, and put the pointer on the plant so the HUD line reports
	# the same tile the camera is showing.
	var camera: Camera2D = get_parent().get_node_or_null("Camera2D") as Camera2D
	if camera != null:
		camera.zoom = Vector2(2.5, 2.5)
	await _wait_frames(3)
	_warp_mouse_to(tile)
	await _wait_frames(3)
	var kind: String = str(_controller.call("rendered_plant_kind", tile))
	_check("shot_plant_visible", kind != "none" and not kind.begins_with("dim_"), "kind=%s" % kind)
	await _shot("plants")

	# Harvest the whole patch: same plant, roots still in the ground, drawn young.
	var harvested: Dictionary = _controller.call("harvest_plant", tile, TypesScript.max_biomass(species))
	await _wait_frames(4)
	var kind_after: String = str(_controller.call("rendered_plant_kind", tile))
	_check("shot_harvested_is_young", bool(harvested.get("ok", false)) and kind_after == "vegetation_young",
		"kind=%s biomass=%.1f" % [kind_after, float((_controller.call("plant_info", tile) as Dictionary).get("biomass", 0.0))])
	await _shot("harvested")

	# Corruption next to it: dark ground, no vegetation.
	var corrupt_target: Vector2i = _find_plantable(TypesScript.WILD)
	if corrupt_target == NO_TILE:
		_check("shot_corruption_drawn", false, "no second cell for the corruption shot")
		_finish(SHOT_REPORT_PATH, "ECO_SHOT")
		return
	_controller.call("debug_set_plant", corrupt_target, TypesScript.WILD, TypesScript.max_biomass(TypesScript.WILD), true)
	var corrupt: Dictionary = _controller.call("corrupt_tile", corrupt_target, 2)
	# Stand next to it: the corruption marker is only drawn for a cell the player
	# can actually see, which is the same rule the plants follow.
	_controller.call("teleport_colonist", 0, _tile_center(corrupt_target + Vector2i(0, 4)))
	_controller.call("debug_move_camera", _tile_center(corrupt_target))
	await _wait_frames(3)
	_warp_mouse_to(corrupt_target)
	await _wait_frames(3)
	var corrupted_kind: String = str(_controller.call("rendered_plant_kind", corrupt_target))
	_check("shot_corruption_drawn", bool(corrupt.get("ok", false)) and corrupted_kind == "corrupted",
		"kind=%s cleared=%d" % [corrupted_kind, int(corrupt.get("plants_cleared", 0))])
	await _shot("corrupted")
	_finish(SHOT_REPORT_PATH, "ECO_SHOT")


func _shot(tag: String) -> void:
	# Wait for the frame this screenshot is supposed to show: without it the
	# texture still holds whatever was drawn before the camera move.
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	var err: int = img.save_png(path)
	_check("shot_%s" % tag, err == OK, path)


## Put the pointer over a tile so the HUD hover read-out describes the cell the
## camera is framing.
##
## Best effort on purpose: the warp only lands when the OS window accepts the
## cursor move. Driving the same scene from a shell (window not focused) leaves
## the pointer where it was, so the HUD line and the framed tile can disagree --
## nothing in this suite is asserted on the hover read-out, and no evidence claim
## rests on it. The corrupted shot is proven by `shot_corruption_drawn` (the tile
## really is corrupted) plus the HUD's "Corruption cleared" counter.
func _warp_mouse_to(tile: Vector2i) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var world_pos: Vector2 = _tile_center(tile)
	get_viewport().warp_mouse(get_viewport().get_canvas_transform() * world_pos)


# --------------------------------------------------------------------------
# fixtures
# --------------------------------------------------------------------------

## Build the save files the other modes load. Written before the controller ever
## saves this slot, so the bytes are exactly what an older build would produce.
func _write_legacy_fixtures() -> void:
	# A stale file left over from an earlier run is the fastest way to make the
	# legacy/broken suites lie about the current code, so the writes are checked.
	var written: bool = true
	var chunk: Object = GeneratorScript.generate(Vector2i(2, -1))
	# v1-v3 chunk shape: old ground ore channels, no item stacks.
	var record: Dictionary = chunk.serialize_v3_compat()
	record.erase("ecology")
	# A pre-ecology file has no marker and no plant channel.
	var payload: Dictionary = _base_payload(3)
	payload["world_time"] = LEGACY_WORLD_TIME
	payload["modified_chunks"] = [record]
	payload.erase("ecology_version")
	payload.erase("ecology_generator_version")
	written = _write_raw_slot(SLOT_LEGACY, payload) and written

	# The same file as an older root version, which must also be accepted.
	var v2: Dictionary = _base_payload(2)
	v2["world_time"] = 120.0
	v2["modified_chunks"] = [record]
	written = _write_raw_slot(SLOT_LEGACY_V2, v2) and written

	# Ecology-aware file whose chunk record lost its ecology payload.
	var broken: Dictionary = _base_payload(3)
	broken["modified_chunks"] = [record]
	written = _write_raw_slot(SLOT_BROKEN, broken) and written

	# A payload that claims a cell is corrupted and vegetated at the same time.
	var mixed_record: Dictionary = payload["modified_chunks"][0] as Dictionary
	var mixed: Dictionary = mixed_record.duplicate(true)
	mixed["ecology"] = {
		"version": PlantEcologyScript.SCHEMA_VERSION,
		"plants": [[5, TypesScript.WILD, 4.0, 1, 0.0]],
		"corrupted": [5],
		"next_slice": -1.0,
	}
	written = _write_raw_slot(SLOT_BAD_MIXED, _with_chunks(_base_payload(3), [mixed])) and written

	var future: Dictionary = _with_chunks(_base_payload(3), [mixed_record])
	future["ecology_version"] = 99
	written = _write_raw_slot(SLOT_BAD_VERSION, future) and written

	var no_generator: Dictionary = _with_chunks(_base_payload(3), [mixed_record])
	no_generator.erase("ecology_generator_version")
	written = _write_raw_slot(SLOT_BAD_GENERATOR, no_generator) and written

	# A valid sparse record: terrain comes from the generator, only the ecology
	# channel is stored. The legacy suite loads it to prove the sparse shape is
	# accepted and reconstructs a full chunk.
	var sparse_chunk: Object = GeneratorScript.generate(Vector2i(2, -1))
	sparse_chunk.plant_type[5] = TypesScript.WILD
	sparse_chunk.plant_biomass[5] = TypesScript.max_biomass(TypesScript.WILD)
	sparse_chunk.plant_flags[5] = TypesScript.FLAG_ROOTS
	sparse_chunk.plant_updated[5] = 0.0
	sparse_chunk.plant_next_slice = 40.0
	var sparse_record: Dictionary = sparse_chunk.serialize_ecology_only()
	# This is a version 3 (pre-tree, pre-fauna) fixture: a genuine old ecology
	# record carries neither the tree channel nor the animal block. WorldSave
	# couples both to their root markers, so strip them from the current-build
	# serializer output.
	sparse_record = FaunaEcologyScript.strip_fauna_channel(
		TreeEcologyScript.strip_tree_channel(sparse_record))
	var sparse_payload: Dictionary = _with_chunks(_base_payload(3), [sparse_record])
	written = _write_raw_slot(SLOT_SPARSE, sparse_payload) and written

	# Sparse record whose ecology payload is a future schema: must be refused.
	var bad_sparse: Dictionary = sparse_record.duplicate(true)
	(bad_sparse["ecology"] as Dictionary)["version"] = 99
	written = _write_raw_slot(SLOT_BAD_SPARSE, _with_chunks(_base_payload(3), [bad_sparse])) and written

	# Sparse record that also carries terrain: ambiguous shape, must be refused.
	var ambiguous: Dictionary = sparse_record.duplicate(true)
	ambiguous["tiles_b64"] = sparse_chunk.serialize().get("tiles_b64", "")
	written = _write_raw_slot(SLOT_BAD_SPARSE_TERRAIN, _with_chunks(_base_payload(3), [ambiguous])) and written
	_check("fixtures_written", written, "9 slots under user://saves/")


func _base_payload(version: int) -> Dictionary:
	var payload: Dictionary = {
		"format": "uf_world",
		"version": version,
		"generator_version": 1,
		"surface_resource_generator_version": 1,
		"seed": CoordsScript.SEED,
		"chunk_size": CoordsScript.CHUNK_SIZE,
		"tile_size": CoordsScript.TILE_SIZE,
		"camera_chunk": [0, 0],
		"world_time": 0.0,
		"ecs_snapshot": {},
		"modified_chunks": [],
		"exploration": ExplorationScript.new().call("serialize"),
	}
	# The colony state and work settings only exist from version 3 on; putting
	# them into a version 2 file would be corruption, not a legacy file.
	if version >= 3:
		payload["colony_state"] = ColonyStateScript.new().call("serialize")
		payload["work_settings"] = WorkSettingsScript.new().call("serialize")
		payload["ecology_version"] = PlantEcologyScript.SCHEMA_VERSION
		payload["ecology_generator_version"] = PlantEcologyScript.GENERATOR_VERSION
	return payload


func _with_chunks(payload: Dictionary, chunks: Array) -> Dictionary:
	var copy: Dictionary = payload.duplicate(true)
	copy["modified_chunks"] = chunks
	return copy


# --------------------------------------------------------------------------
# helpers
# --------------------------------------------------------------------------

func _choose_fixture() -> void:
	var best_chunk := Vector2i(1, 1)
	var best_count: int = -1
	for cy in range(-3, 4):
		for cx in range(-3, 4):
			var coord := Vector2i(cx, cy)
			var data: Object = GeneratorScript.generate(coord)
			var count: int = 0
			for idx in PlantEcologyScript.CELL_COUNT:
				if TypesScript.density_for(int(data.tiles[idx])) > 0.0:
					count += 1
			if count > best_count:
				best_count = count
				best_chunk = coord
	_fixture_chunk = best_chunk
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(_fixture_chunk)
	_fixture_min = origin + Vector2i(4, 4)
	_fixture_max = origin + Vector2i(27, 27)


func _fixture_center() -> Vector2i:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(_fixture_chunk)
	return origin + Vector2i(16, 16)


## Clear the whole fixture chunk: every rule test starts from bare, uncorrupted
## ground that no baseline plant or leftover corruption can influence.
func _clear_fixture() -> void:
	var data: Object = _controller.call("debug_ecology_chunk", _fixture_center())
	if data == null:
		return
	for idx in PlantEcologyScript.CELL_COUNT:
		data.plant_type[idx] = 0
		data.plant_biomass[idx] = 0.0
		data.plant_flags[idx] = 0
		data.plant_updated[idx] = 0.0
		data.corruption[idx] = 0
	data.plant_next_slice = -1.0
	data.set("modified", true)
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(_fixture_chunk)
	for ly in CoordsScript.CHUNK_SIZE:
		for lx in CoordsScript.CHUNK_SIZE:
			_controller.call("debug_refresh_plant_tile", origin + Vector2i(lx, ly))


func _find_plantable(species: int) -> Vector2i:
	for y in range(_fixture_min.y, _fixture_max.y + 1):
		for x in range(_fixture_min.x, _fixture_max.x + 1):
			var tile := Vector2i(x, y)
			var data: Object = _controller.call("debug_ecology_chunk", tile)
			if data == null:
				continue
			var local: Vector2i = CoordsScript.world_to_local_tile(tile)
			if int(data.get_tile(local)) < 0:
				continue
			if TypesScript.suitability(species, int(data.get_tile(local))) <= 0.0:
				continue
			var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
			if int(data.plant_type[idx]) != TypesScript.NONE or int(data.corruption[idx]) != 0:
				continue
			return tile
	return NO_TILE


## Run the germination rule for a range of slice indices against one target cell,
## putting the cell back after every success so what is counted is the rule and
## not the state the previous attempts left behind.
func _attempt_slices(data: Object, local: Vector2i, count: int, provider: Callable) -> Dictionary:
	var ok: int = 0
	var first_slice: int = -1
	var distance: int = -1
	var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	for slice in count:
		var result: Dictionary = PlantEcologyScript.try_establish(data, local, slice, 0.0, CoordsScript.SEED, provider)
		if not bool(result.get("ok", false)):
			continue
		ok += 1
		if first_slice < 0:
			first_slice = slice
			distance = int(result.get("distance", -1))
		data.plant_type[idx] = TypesScript.NONE
		data.plant_biomass[idx] = 0.0
		data.plant_flags[idx] = 0
		data.plant_updated[idx] = 0.0
	return {"ok": ok, "first_slice": first_slice, "distance": distance}


func _find_local_plantable(data: Object, species: int) -> Vector2i:
	for y in range(4, 28):
		for x in range(4, 28):
			var local := Vector2i(x, y)
			if int(data.get_tile(local)) < 0:
				continue
			if TypesScript.suitability(species, int(data.get_tile(local))) <= 0.0:
				continue
			var idx: int = y * CoordsScript.CHUNK_SIZE + x
			if int(data.plant_type[idx]) != TypesScript.NONE or int(data.corruption[idx]) != 0:
				continue
			return local
	return NO_TILE


func _is_suitable_local(data: Object, local: Vector2i, species: int) -> bool:
	if local.x < 0 or local.y < 0 or local.x >= CoordsScript.CHUNK_SIZE or local.y >= CoordsScript.CHUNK_SIZE:
		return false
	var terrain: int = int(data.get_tile(local))
	if TypesScript.suitability(species, terrain) <= 0.0:
		return false
	var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	return int(data.corruption[idx]) == 0 and int(data.plant_type[idx]) == TypesScript.NONE


## First empty cell within seed range of `target` that can host `species`. Scans
## in a fixed order, so the same data always yields the same source.
func _find_source_local(data: Object, target: Vector2i, species: int) -> Vector2i:
	var reach: int = TypesScript.seed_range(species)
	for dy in range(-reach, reach + 1):
		for dx in range(-reach, reach + 1):
			if dx == 0 and dy == 0:
				continue
			var candidate := Vector2i(target.x + dx, target.y + dy)
			if _is_suitable_local(data, candidate, species):
				return candidate
	return NO_TILE


func _set_local_plant(data: Object, local: Vector2i, species: int, biomass: float, roots: bool) -> void:
	var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	data.plant_type[idx] = species
	data.plant_biomass[idx] = biomass
	data.plant_flags[idx] = 1 if roots else 0
	data.plant_updated[idx] = 0.0
	data.set("modified", true)



## A synthetic all-grass chunk seeded with mature plants every 3 cells. The
## slice-loop checks run on this instead of the world so the number of slices a
## given world time implies is predictable.
func _meadow_fixture(coord: Vector2i) -> Object:
	var meadow: Object = ChunkDataScript.new(coord)
	meadow.tiles.fill(TypesScript.TERRAIN_GRASS)
	for y in range(1, 31, 3):
		for x in range(1, 31, 3):
			_set_local_plant(meadow, Vector2i(x, y), TypesScript.WILD,
				TypesScript.max_biomass(TypesScript.WILD), true)
	return meadow


## Drain one synthetic chunk's dispersal to `now` through the shipped bounded
## call. Returns how many slices this call executed. A provider can be supplied
## for cross-chunk historical tests; ordinary single-chunk checks keep using
## the default current-state-only path.
func _drain_local(data: Object, now: float, provider: Callable = Callable()) -> int:
	var total: int = 0
	var owner: Object = provider.get_object()
	for i in 512:
		if owner != null and owner.has_method("begin_tick"):
			owner.call("begin_tick", PlantEcologyScript.MAX_SPREAD_SLICES_PER_TICK)
		var step: Dictionary = PlantEcologyScript.advance_spread(data, now, CoordsScript.SEED, provider)
		total += int(step.get("slices", 0))
		if int(step.get("slices", 0)) == 0:
			break
	return total


## Neighbour fixture: a dense mature band just inside the right border, while
## the border column itself is empty. Slice sampling reliably creates border
## plants later in history, so a late replay that reads the neighbour's future
## state would diverge from a continuous two-chunk simulation.
func _cross_source_fixture(coord: Vector2i) -> Object:
	var data: Object = ChunkDataScript.new(coord)
	data.tiles.fill(TypesScript.TERRAIN_GRASS)
	for y in range(0, 32):
		for x in range(28, 31):
			_set_local_plant(data, Vector2i(x, y), TypesScript.WILD,
				TypesScript.max_biomass(TypesScript.WILD), true)
	return data


## Empty but plantable target chunk. It can only acquire plants from the
## neighbour, which is what makes the historical provider observable.
func _cross_target_fixture(coord: Vector2i) -> Object:
	var data: Object = ChunkDataScript.new(coord)
	data.tiles.fill(TypesScript.TERRAIN_GRASS)
	return data


## Deterministic grown baseline for a chunk outside the two-chunk test view.
## Keeps the continuous path and the replay view seeing the same outside world.
func _baseline_provider_cell(world_tile: Vector2i, at_time: float, cache: Dictionary) -> Dictionary:
	var coord: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var key: String = CoordsScript.chunk_key(coord)
	var chunk_v: Variant = cache.get(key, null)
	if chunk_v == null:
		chunk_v = GeneratorScript.generate(coord, CoordsScript.SEED)
		cache[key] = chunk_v
	var chunk: Object = chunk_v as Object
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var idx: int = local.y * 32 + local.x
	var species: int = int(chunk.plant_type[idx])
	if species == TypesScript.NONE or int(chunk.corruption[idx]) != 0:
		return {"species": TypesScript.NONE, "biomass": 0.0, "corrupted": false}
	var biomass: float = float(chunk.plant_biomass[idx])
	if (int(chunk.plant_flags[idx]) & TypesScript.FLAG_ROOTS) != 0:
		biomass = minf(TypesScript.max_biomass(species),
			biomass + TypesScript.regrow_rate(species) * maxf(0.0, at_time))
	return {"species": species, "biomass": biomass, "corrupted": false}


func _provider_cell(data: Object, world_tile: Vector2i) -> Dictionary:
	if data == null:
		return {"species": TypesScript.NONE, "biomass": 0.0, "corrupted": false}
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	var idx: int = local.y * 32 + local.x
	return {
		"species": int(data.plant_type[idx]),
		"biomass": float(data.plant_biomass[idx]),
		"corrupted": int(data.corruption[idx]) != 0,
	}


## Compare every persisted ecology field named by review 6156249016, plus the
## cursor. signature() is not enough because it omits plant_updated and cursor.
func _ecology_state_mismatches(a: Object, b: Object) -> Array:
	var out: Array = []
	if a == null or b == null:
		out.append("null chunk")
		return out
	if absf(float(a.plant_next_slice) - float(b.plant_next_slice)) > 0.001:
		out.append("cursor=%.1f/%.1f" % [float(a.plant_next_slice), float(b.plant_next_slice)])
	for idx in PlantEcologyScript.CELL_COUNT:
		var a_type: int = int(a.plant_type[idx])
		var b_type: int = int(b.plant_type[idx])
		if a_type != b_type:
			out.append("type@%d=%d/%d" % [idx, a_type, b_type])
			continue
		if absf(float(a.plant_biomass[idx]) - float(b.plant_biomass[idx])) > 0.001 \
				or int(a.plant_flags[idx]) != int(b.plant_flags[idx]) \
				or absf(float(a.plant_updated[idx]) - float(b.plant_updated[idx])) > 0.001 \
				or int(a.corruption[idx]) != int(b.corruption[idx]):
			out.append("cell@%d b=%.3f/%.3f f=%d/%d u=%.1f/%.1f c=%d/%d" % [idx,
				float(a.plant_biomass[idx]), float(b.plant_biomass[idx]),
				int(a.plant_flags[idx]), int(b.plant_flags[idx]),
				float(a.plant_updated[idx]), float(b.plant_updated[idx]),
				int(a.corruption[idx]), int(b.corruption[idx])])
			if out.size() >= 6:
				break
	return out


## Deterministic fingerprint of the terrain and plant channels a historical
## replay copies out of a generated baseline.
func _baseline_signature(data: Object) -> Dictionary:
	var plants: int = 0
	var biomass: float = 0.0
	for idx in PlantEcologyScript.CELL_COUNT:
		if int(data.plant_type[idx]) != TypesScript.NONE:
			plants += 1
			biomass += float(data.plant_biomass[idx])
	return {
		"tiles": (data.tiles as PackedByteArray).duplicate(),
		"plant_type": (data.plant_type as PackedByteArray).duplicate(),
		"plant_biomass": (data.plant_biomass as PackedFloat32Array).duplicate(),
		"plant_flags": (data.plant_flags as PackedByteArray).duplicate(),
		"plant_updated": (data.plant_updated as PackedFloat32Array).duplicate(),
		"plants": plants,
		"biomass": biomass,
	}


func _baseline_mismatches(a: Dictionary, b: Dictionary) -> Array:
	var out: Array = []
	for field in ["tiles", "plant_type", "plant_biomass", "plant_flags", "plant_updated"]:
		if a.get(field) != b.get(field):
			out.append(str(field))
	if int(a.get("plants", -1)) != int(b.get("plants", -2)):
		out.append("plant_count")
	if absf(float(a.get("biomass", 0.0)) - float(b.get("biomass", 0.0))) > 0.0001:
		out.append("biomass_sum")
	return out


func _source_map(data: Object, species: int) -> Dictionary:
	var out: Dictionary = {}
	for idx in PlantEcologyScript.CELL_COUNT:
		if int(data.plant_type[idx]) == species:
			out[idx] = Vector2i(int(idx % CoordsScript.CHUNK_SIZE), int(idx / CoordsScript.CHUNK_SIZE))
	return out


func _nearest_source_distance(sources: Dictionary, cell: Vector2i) -> int:
	var best: int = 999
	for idx in sources.keys():
		var source: Vector2i = sources[idx]
		var d: int = maxi(absi(source.x - cell.x), absi(source.y - cell.y))
		if d < best:
			best = d
	return best


func _farthest_unexplored_cell() -> Vector2i:
	var positions: Array = _controller.call("colonist_positions")
	var best_tile := NO_TILE
	var best_distance: float = -1.0
	for y in range(_fixture_min.y, _fixture_max.y + 1):
		for x in range(_fixture_min.x, _fixture_max.x + 1):
			var tile := Vector2i(x, y)
			var data: Object = _controller.call("debug_ecology_chunk", tile)
			if data == null:
				continue
			var local: Vector2i = CoordsScript.world_to_local_tile(tile)
			var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
			if int(data.plant_type[idx]) != TypesScript.NONE or int(data.corruption[idx]) != 0:
				continue
			if _fog_state_at(tile) != 0:
				continue
			var center: Vector2 = _tile_center(tile)
			var distance: float = 99999.0
			for p in positions:
				distance = minf(distance, center.distance_to(p as Vector2))
			if distance > best_distance:
				best_distance = distance
				best_tile = tile
	return best_tile


## Fog state of one tile, read through the controller's own fog memory.
func _fog_state_at(tile: Vector2i) -> int:
	var fog: Object = _controller.get("fog")
	if fog == null:
		return -1
	var state: Object = fog.get("state")
	if state == null:
		return -1
	return int(state.call("get_state", tile))


func _first_plant_tile(chunk: Vector2i) -> Vector2i:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(chunk)
	var data: Object = _controller.call("debug_ecology_chunk", origin)
	if data == null:
		return origin
	for idx in PlantEcologyScript.CELL_COUNT:
		if int(data.plant_type[idx]) != TypesScript.NONE:
			return origin + Vector2i(int(idx % CoordsScript.CHUNK_SIZE), int(idx / CoordsScript.CHUNK_SIZE))
	return origin


func _live_invariant_ok() -> bool:
	var data: Object = _controller.call("debug_ecology_chunk", _fixture_center())
	if data == null:
		return false
	for idx in PlantEcologyScript.CELL_COUNT:
		if int(data.corruption[idx]) != 0 and int(data.plant_type[idx]) != TypesScript.NONE:
			return false
	return true


func _live_invariant_detail() -> String:
	return "no cell is both corrupted and vegetated in chunk %s" % str(_fixture_chunk)


func _chunk_of_record(slot: String) -> Vector2i:
	var raw: Dictionary = _read_raw_slot(slot)
	var chunks: Array = raw.get("modified_chunks", [])
	if chunks.is_empty():
		return Vector2i(2, -1)
	var coord: Array = (chunks[0] as Dictionary).get("coord", [2, -1])
	return Vector2i(int(coord[0]), int(coord[1]))



func _local_index(world_tile: Vector2i) -> int:
	var local: Vector2i = CoordsScript.world_to_local_tile(world_tile)
	return local.y * CoordsScript.CHUNK_SIZE + local.x


func _find_chunk_record(raw: Dictionary, chunk: Vector2i) -> Dictionary:
	for item in (raw.get("modified_chunks", []) as Array):
		if not (item is Dictionary):
			continue
		var record: Dictionary = item as Dictionary
		var coord: Array = record.get("coord", [])
		if coord.size() == 2 and int(coord[0]) == chunk.x and int(coord[1]) == chunk.y:
			return record
	return {}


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
	# make_dir_recursive_absolute reports an error for a directory that is already
	# there, which is the normal case after the first run.
	if not DirAccess.dir_exists_absolute(dir):
		if DirAccess.make_dir_recursive_absolute(dir) != OK:
			return false
	var f: FileAccess = FileAccess.open("%s/world.json" % dir, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return true


func _tile_center(tile: Vector2i) -> Vector2:
	var s: float = float(CoordsScript.TILE_SIZE)
	return Vector2(float(tile.x) * s + s * 0.5, float(tile.y) * s + s * 0.5)


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_active(chunk: Vector2i, max_frames: int = 160) -> bool:
	for i in max_frames:
		if bool(_controller.call("chunk_active", chunk)) \
				and bool(_controller.call("plant_view_has_chunk", chunk)):
			return true
		await get_tree().process_frame
	return bool(_controller.call("chunk_active", chunk)) \
		and bool(_controller.call("plant_view_has_chunk", chunk))


func _check(name: String, ok: bool, detail: String = "") -> void:
	_checks[name] = {"ok": ok, "detail": detail}
	_order.append(name)
	print("[%s] %s%s" % ["PASS" if ok else "FAIL", name, "" if detail == "" else "  (" + detail + ")"])


## legacy and broken exercise the real game-start read, which only happens with
## --uf-autoload-save. Without that flag the scene quietly opens an empty world
## and every assertion below would be measuring nothing, so say what is missing
## instead of reporting a green suite.
func _autoload_ran(slot: String, tag: String, report_path: String) -> bool:
	var result: Variant = _controller.get("session_autoload_result")
	if result is Dictionary and not (result as Dictionary).is_empty():
		return true
	_check("%s_autoload_missing" % tag.to_lower(), false,
		"run with --uf-save-slot=%s --uf-autoload-save" % slot)
	_finish(report_path, tag)
	return false


func _finish(path: String, tag: String) -> void:
	var failed: int = 0
	for name in _order:
		if not bool((_checks[name] as Dictionary).get("ok", false)):
			failed += 1
	_report["checks"] = _checks
	_report["total"] = _order.size()
	_report["failed"] = failed
	_report["ok"] = failed == 0
	_report["world_time"] = float(_controller.call("simulation_time")) if _controller.has_method("simulation_time") else 0.0
	_report["ecology"] = _controller.call("ecology_report") if _controller.has_method("ecology_report") else {}
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()
	print("[%s] total=%d failed=%d ok=%s" % [tag, _order.size(), failed, str(_report["ok"])])
	var exit_code: int = RegressionResultScript.finish(
		_order.size(), _order.size() - failed, failed, bool(_report["ok"]))
	get_tree().quit(exit_code)
