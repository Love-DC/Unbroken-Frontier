extends Node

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
	await _test_dispersal()
	await _test_persistence()
	await _test_fog()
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

	var tile: Vector2i = _find_plantable(TypesScript.GRASS)
	_check("fixture_has_suitable_cell", tile != NO_TILE, "tile=%s" % str(tile))
	if tile == NO_TILE:
		return
	_controller.call("debug_set_plant", tile, TypesScript.GRASS, 8.0, true)
	await _wait_frames(2)
	var placed: Dictionary = _controller.call("plant_info", tile)
	_check("fixture_plant_readable",
		int(placed.get("species", 0)) == TypesScript.GRASS and bool(placed.get("mature", false)),
		"species=%d biomass=%.2f" % [int(placed.get("species", 0)), float(placed.get("biomass", 0.0))])

	# --- harvest keeps the roots ------------------------------------------
	var harvested: Dictionary = _controller.call("harvest_plant", tile, 3.0)
	var after_harvest: Dictionary = _controller.call("plant_info", tile)
	_check("harvest_reduces_biomass",
		bool(harvested.get("ok", false)) and absf(float(after_harvest.get("biomass", 0.0)) - 5.0) < 0.05,
		"taken=%.2f biomass=%.2f" % [float(harvested.get("taken", -1.0)), float(after_harvest.get("biomass", 0.0))])
	_check("harvest_keeps_roots_and_patch",
		int(after_harvest.get("species", 0)) == TypesScript.GRASS and bool(after_harvest.get("roots", false)),
		"species=%d roots=%s" % [int(after_harvest.get("species", 0)), str(after_harvest.get("roots", false))])

	# --- regrowth ---------------------------------------------------------
	_controller.call("debug_advance_ecology", 10.0)
	var grown: Dictionary = _controller.call("plant_info", tile)
	_check("harvest_regrows_over_time",
		float(grown.get("biomass", 0.0)) > 5.0 and float(grown.get("biomass", 0.0)) < 8.0,
		"biomass=%.2f after 10s" % float(grown.get("biomass", 0.0)))
	_controller.call("debug_advance_ecology", 10000.0)
	var full: Dictionary = _controller.call("plant_info", tile)
	_check("growth_capped_at_max",
		absf(float(full.get("biomass", 0.0)) - float(full.get("max_biomass", 0.0))) < 0.01,
		"biomass=%.2f max=%.2f" % [float(full.get("biomass", 0.0)), float(full.get("max_biomass", 0.0))])

	# --- paused simulation does not grow anything -------------------------
	var clock: Object = _controller.get("simulation_clock")
	clock.call("set_paused", true)
	_controller.call("harvest_plant", tile, 4.0)
	var paused_before: float = float((_controller.call("plant_info", tile) as Dictionary).get("biomass", 0.0))
	var paused_time: float = float(_controller.call("simulation_time"))
	await _wait_frames(12)
	var paused_after: float = float((_controller.call("plant_info", tile) as Dictionary).get("biomass", 0.0))
	_check("paused_clock_stops_growth",
		absf(paused_after - paused_before) < 0.01 and float(_controller.call("simulation_time")) == paused_time,
		"biomass %.2f -> %.2f, time=%.1f" % [paused_before, paused_after, paused_time])
	clock.call("set_paused", false)

	# --- uproot is permanent ----------------------------------------------
	var uprooted: Dictionary = _controller.call("clear_plant", tile)
	var cleared: Dictionary = _controller.call("plant_info", tile)
	_check("uproot_removes_patch",
		bool(uprooted.get("ok", false)) and int(cleared.get("species", 0)) == 0 and not bool(cleared.get("roots", true)),
		"species=%d roots=%s" % [int(cleared.get("species", 0)), str(cleared.get("roots", true))])
	_controller.call("debug_advance_ecology", 20000.0)
	var never: Dictionary = _controller.call("plant_info", tile)
	_check("uprooted_does_not_regrow", int(never.get("species", 0)) == 0,
		"species=%d after 20000s" % int(never.get("species", 0)))

	# --- corruption clears in the same transaction ------------------------
	var victim: Vector2i = _find_plantable(TypesScript.SHRUB)
	if victim == NO_TILE:
		victim = _find_plantable(TypesScript.TREE)
	_check("corruption_fixture_cell", victim != NO_TILE, "tile=%s" % str(victim))
	if victim == NO_TILE:
		return
	_controller.call("debug_set_plant", victim, TypesScript.SHRUB, 12.0, true)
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
	_controller.call("debug_advance_ecology", 5000.0)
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

	var empty_target: Vector2i = _find_local_plantable(data, TypesScript.GRASS)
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
	var source: Vector2i = _find_source_local(data, empty_target, TypesScript.GRASS)
	_check("dispersal_source_cell", source != NO_TILE, "local=%s" % str(source))
	if source == NO_TILE:
		return
	_set_local_plant(data, source, TypesScript.GRASS, TypesScript.max_biomass(TypesScript.GRASS), true)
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
	var target: Vector2i = _find_local_plantable(left, TypesScript.GRASS)
	if target != NO_TILE:
		var src: Vector2i = _find_source_local(left, target, TypesScript.GRASS)
		if src == NO_TILE:
			_check("establish_is_deterministic", false, "no source cell in the reference chunk")
			return
		for chunk in [left, right]:
			_set_local_plant(chunk, src, TypesScript.GRASS, TypesScript.max_biomass(TypesScript.GRASS), true)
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

	# --- bounded slice loop ------------------------------------------------
	var meadow: Object = ChunkDataScript.new(Vector2i(12, 4))
	meadow.tiles.fill(TypesScript.TERRAIN_GRASS)
	for y in range(1, 31, 3):
		for x in range(1, 31, 3):
			_set_local_plant(meadow, Vector2i(x, y), TypesScript.GRASS, TypesScript.max_biomass(TypesScript.GRASS), true)
	meadow.plant_next_slice = 0.0
	var before_sources: Dictionary = _source_map(meadow, TypesScript.GRASS)
	var tick: Dictionary = PlantEcologyScript.advance_spread(meadow, 100.0, CoordsScript.SEED)
	var created: Array = tick.get("created", [])
	_check("advance_spread_creates_seedlings",
		created.size() > 0 and int(tick.get("slices", 0)) == PlantEcologyScript.MAX_SPREAD_SLICES_PER_TICK
		and int(tick.get("backlog", 0)) > 0,
		"created=%d slices=%d backlog=%d" % [created.size(), int(tick.get("slices", -1)), int(tick.get("backlog", -1))])
	var range_ok: bool = true
	for idx_v in created:
		var idx: int = int(idx_v)
		var cell := Vector2i(idx % 32, int(idx / 32))
		if _nearest_source_distance(before_sources, cell) > TypesScript.seed_range(TypesScript.GRASS):
			range_ok = false
	_check("spread_respects_seed_range", range_ok, "cells=%d range=%d" % [created.size(),
		TypesScript.seed_range(TypesScript.GRASS)])

	# The backlog is drained slice by slice; once the chunk has reached `now`, a
	# further call at the same time must do nothing at all. Re-running a slice
	# would let a cleared cell germinate from an attempt that already happened.
	var drained: int = 0
	var guard: int = 0
	while guard < 16:
		var step: Dictionary = PlantEcologyScript.advance_spread(meadow, 100.0, CoordsScript.SEED)
		drained += int(step.get("slices", 0))
		guard += 1
		if int(step.get("slices", 0)) == 0:
			break
	var replay: Dictionary = PlantEcologyScript.advance_spread(meadow, 100.0, CoordsScript.SEED)
	_check("spread_slices_not_replayed",
		int(replay.get("slices", -1)) == 0 and (replay.get("created", []) as Array).is_empty() and drained == 3,
		"drained=%d replay_slices=%d created=%d" % [drained, int(replay.get("slices", -1)),
			(replay.get("created", []) as Array).size()])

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
				"species": TypesScript.GRASS,
				"biomass": TypesScript.max_biomass(TypesScript.GRASS),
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


func _test_persistence() -> void:
	var clock: Object = _controller.get("simulation_clock")
	clock.call("set_paused", true)

	var tree_tile: Vector2i = _find_plantable(TypesScript.TREE)
	_check("persistence_fixture_cell", tree_tile != NO_TILE, "tile=%s" % str(tree_tile))
	if tree_tile == NO_TILE:
		clock.call("set_paused", false)
		return
	_controller.call("debug_set_plant", tree_tile, TypesScript.TREE, 30.0, true)
	_controller.call("harvest_plant", tree_tile, 7.0)
	var burned: Vector2i = _find_plantable(TypesScript.GRASS)
	_controller.call("corrupt_tile", burned, 0)
	var expected: float = float((_controller.call("plant_info", tree_tile) as Dictionary).get("biomass", -1.0))

	var saved: bool = bool(_controller.call("save_slot", SLOT_MAIN))
	_check("save_slot_ok", saved, str(_controller.call("last_save_error")))

	var raw: Dictionary = _read_raw_slot(SLOT_MAIN)
	_check("save_records_ecology_version",
		int(raw.get("ecology_version", -1)) == PlantEcologyScript.SCHEMA_VERSION
		and int(raw.get("ecology_generator_version", -1)) == PlantEcologyScript.GENERATOR_VERSION,
		"ecology=%s generator=%s" % [str(raw.get("ecology_version", "?")), str(raw.get("ecology_generator_version", "?"))])

	var record: Dictionary = _find_chunk_record(raw, _fixture_chunk)
	var payload: Dictionary = record.get("ecology", {}) as Dictionary
	var plant_count: int = (payload.get("plants", []) as Array).size()
	_check("save_chunk_carries_ecology",
		not record.is_empty() and int(payload.get("version", -1)) == PlantEcologyScript.SCHEMA_VERSION and plant_count >= 1,
		"record=%s plants=%d" % [str(not record.is_empty()), plant_count])

	# Reload through the real session path: rebind + restore + repaint.
	var loaded: Dictionary = _controller.call("load_slot", SLOT_MAIN)
	_check("load_slot_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	await _wait_active(_fixture_chunk)
	await _wait_frames(2)
	var restored: Dictionary = _controller.call("plant_info", tree_tile)
	_check("load_restores_biomass",
		int(restored.get("species", 0)) == TypesScript.TREE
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
	var after_reload: Dictionary = _controller.call("plant_info", tree_tile)
	_check("unload_reload_preserves_state",
		reloaded and int(after_reload.get("species", 0)) == TypesScript.TREE
		and absf(float(after_reload.get("biomass", 0.0)) - expected) < 0.05,
		"species=%d biomass=%.2f expected=%.2f" % [
			int(after_reload.get("species", 0)), float(after_reload.get("biomass", -1.0)), expected])
	clock.call("set_paused", false)


func _test_fog() -> void:
	# Clean ground again: the fog checks turn on what is actually painted, and a
	# leftover sprite from an earlier check would make "nothing drawn" unprovable.
	_clear_fixture()
	await _wait_frames(2)
	var tile: Vector2i = _find_plantable(TypesScript.TREE)
	if tile == NO_TILE:
		_check("fog_fixture_cell", false, "no plantable tile")
		return
	_check("fog_fixture_cell", true, "tile=%s" % str(tile))
	_controller.call("debug_set_plant", tile, TypesScript.TREE, 30.0, true)
	_controller.call("teleport_colonist", 0, _tile_center(tile))
	await _wait_frames(4)
	var visible_kind: String = str(_controller.call("rendered_plant_kind", tile))
	_check("fog_visible_draws_plant", visible_kind == "tree_mature", "kind=%s" % visible_kind)

	# Walk away just far enough that the tile is EXPLORED but the chunk is still
	# active -- the memory must be used instead of the live value.
	_controller.call("teleport_colonist", 0, _tile_center(tile + Vector2i(0, 20)))
	await _wait_frames(4)
	var dim_kind: String = str(_controller.call("rendered_plant_kind", tile))
	_check("fog_explored_shows_dimmed_memory", dim_kind == "dim_tree_mature", "kind=%s" % dim_kind)

	# Change the world while the tile is hidden: the drawing must not follow,
	# because that would be reading a chunk the player cannot see.
	_controller.call("debug_set_plant", tile, TypesScript.GRASS, 6.0, true)
	await _wait_frames(4)
	var still_dim: String = str(_controller.call("rendered_plant_kind", tile))
	_check("fog_hidden_memory_not_refreshed", still_dim == "dim_tree_mature", "kind=%s" % still_dim)

	# Back in view: the live value, not the memory.
	_controller.call("teleport_colonist", 0, _tile_center(tile))
	await _wait_frames(4)
	var refreshed: String = str(_controller.call("rendered_plant_kind", tile))
	_check("fog_visible_refreshes_from_live", refreshed == "grass_mature" or refreshed == "grass_young",
		"kind=%s" % refreshed)

	# A tile that was never seen keeps its plants hidden entirely.
	var hidden_tile: Vector2i = _farthest_unexplored_cell()
	if hidden_tile == NO_TILE:
		_check("fog_unexplored_draws_nothing", false, "no unexplored cell in the fixture")
		return
	_controller.call("debug_set_plant", hidden_tile, TypesScript.TREE, 30.0, true)
	await _wait_frames(2)
	var hidden_kind: String = str(_controller.call("rendered_plant_kind", hidden_tile))
	var hidden_info: Dictionary = _controller.call("plant_info", hidden_tile)
	_check("fog_unexplored_draws_nothing",
		hidden_kind == "none" and int(hidden_info.get("species", 0)) == TypesScript.TREE,
		"kind=%s data_species=%d tile=%s" % [hidden_kind, int(hidden_info.get("species", 0)), str(hidden_tile)])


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
	for field in ["tiles_b64", "surface_ore_ids_b64", "surface_ore_remaining_b64",
			"ground_ore_ids_b64", "ground_ore_counts_b64"]:
		if str(migrated_record.get(field, "")) != str(fixture_record.get(field, "")):
			same_channels = false
	_check("legacy_terrain_and_ore_preserved", same_channels,
		"chunk=%s" % str(fixture_record.get("key", "?")))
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

	var tile: Vector2i = _find_plantable(TypesScript.TREE)
	var species: int = TypesScript.TREE
	if tile == NO_TILE:
		species = TypesScript.GRASS
		tile = _find_plantable(TypesScript.GRASS)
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
	var name: String = TypesScript.name_for(species)
	var harvested: Dictionary = _controller.call("harvest_plant", tile, TypesScript.max_biomass(species))
	await _wait_frames(4)
	var kind_after: String = str(_controller.call("rendered_plant_kind", tile))
	_check("shot_harvested_is_young", bool(harvested.get("ok", false)) and kind_after == name + "_young",
		"kind=%s biomass=%.1f" % [kind_after, float((_controller.call("plant_info", tile) as Dictionary).get("biomass", 0.0))])
	await _shot("harvested")

	# Corruption next to it: dark ground, no vegetation.
	var corrupt_target: Vector2i = _find_plantable(TypesScript.GRASS)
	if corrupt_target == NO_TILE:
		_check("shot_corruption_drawn", false, "no second cell for the corruption shot")
		_finish(SHOT_REPORT_PATH, "ECO_SHOT")
		return
	_controller.call("debug_set_plant", corrupt_target, TypesScript.GRASS, TypesScript.max_biomass(TypesScript.GRASS), true)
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
## camera is framing. Only the evidence shots care; nothing is asserted on it.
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
	var record: Dictionary = chunk.serialize()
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
		"plants": [[5, TypesScript.GRASS, 4.0, 1, 0.0]],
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
	_check("fixtures_written", written, "6 slots under user://saves/")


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
		if bool(_controller.call("chunk_active", chunk)):
			return true
		await get_tree().process_frame
	return bool(_controller.call("chunk_active", chunk))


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
	get_tree().quit(0 if failed == 0 else 1)
