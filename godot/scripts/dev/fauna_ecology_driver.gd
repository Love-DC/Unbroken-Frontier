extends Node

const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")

## Issue #82 evidence driver: wild herbivore ecology.
## CI entry point: scenes/dev/fauna_ecology_test.tscn (headless, Godot 4.7.2).
##
## Everything runs inside the normal development scene, through the same
## controller, streamer, save session and view the game uses. There is no
## test-only copy of an ecology rule here -- the driver only builds fixtures and
## observes.
##
## Modes (after the command-line "--" separator):
##   full           in-process suite: identity, grazing, breeding, starvation,
##                  corruption, cross-chunk movement, unload/reload, save/load,
##                  migration, slot isolation, fog, pause, regressions; writes the
##                  persistence fixture for the second process;
##   persist_read   NEW Godot process: reads that fixture back and compares every
##                  animal and its plant biomass;
##   migration      real save -> pre-fauna shape -> migration at load;
##   shot           real-window screenshots (needs --uf-mvp-hud).

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const GeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const FaunaEcologyScript = preload("res://scripts/world/fauna_ecology.gd")
const FaunaTypesScript = preload("res://scripts/world/fauna_types.gd")
const PlantEcologyScript = preload("res://scripts/world/plant_ecology.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")
const PlantHistoryViewScript = preload("res://scripts/world/plant_history_view.gd")
const TreeEcologyScript = preload("res://scripts/world/tree_ecology.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")
const PlantHistoryArchiveSourceScript = preload("res://scripts/world/plant_history_archive_source.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")

const REPORT_PATH: String = "user://fauna_ecology_report.json"
const DOOR_REPORT_PATH: String = "user://fauna_door_report.json"
const GRAZE_BARRIER_REPORT_PATH: String = "user://fauna_graze_barrier_report.json"
const PERSIST_REPORT_PATH: String = "user://fauna_ecology_persist_report.json"
const MIGRATION_REPORT_PATH: String = "user://fauna_ecology_migration_report.json"
const CHRONOLOGY_REPORT_PATH: String = "user://fauna_ecology_chronology_report.json"
const HISTORY_ARCHIVE_REPORT_PATH: String = "user://fauna_ecology_history_archive_report.json"
const SHOT_REPORT_PATH: String = "user://fauna_ecology_shot_report.json"
const EXPECTED_PATH: String = "user://fauna_expected.json"

const SLOT_MAIN: String = "fauna_main"
const SLOT_PERSIST: String = "fauna_persist"
const SLOT_ISO_A: String = "fauna_iso_a"
const SLOT_ISO_B: String = "fauna_iso_b"
const SLOT_MIGRATION: String = "fauna_migration"
const SLOT_PRE_FAUNA: String = "fauna_pre_fauna"

## A stale sentinel: world coordinates can be negative, so 0 cannot mean "none".
const NO_TILE: Vector2i = Vector2i(-1000000, -1000000)
## World time the pre-fauna fixture claims to have been written at, so the
## migration rule ("start the animal clock at the file's own world time, simulate
## nothing while the game was closed") is observable instead of collapsing to 0.
const LEGACY_WORLD_TIME: float = 640.0

var _mode: String = "full"
var _controller: Node = null
var _checks: Dictionary = {}
var _order: Array = []
var _report: Dictionary = {}
var _head: String = ""
var _shot_prefix: String = ""
var _active_report_path: String = REPORT_PATH

## The chunk every live test works in: the land-heaviest chunk inside the load
## radius, so no test depends on the fixture happening to be ocean.
var _fixture_chunk: Vector2i = Vector2i(1, 1)
var _fixture_min: Vector2i = Vector2i.ZERO
var _fixture_max: Vector2i = Vector2i.ZERO


func _ready() -> void:
	_controller = get_parent()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-fauna-mode="):
			_mode = str(arg.trim_prefix("--uf-fauna-mode="))
		elif arg.begins_with("--uf-head="):
			_head = str(arg.trim_prefix("--uf-head="))
		elif arg.begins_with("--uf-fauna-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-fauna-shot-prefix="))
	_report = {
		"mode": _mode,
		"head": _head,
		"engine": Engine.get_version_info().get("string", "unknown"),
		"seed": CoordsScript.SEED,
		"fauna_schema": FaunaEcologyScript.SCHEMA_VERSION,
		"fauna_generator": FaunaEcologyScript.GENERATOR_VERSION,
		"checks": _checks,
	}
	call_deferred("_dispatch")


## The test runner advances SimulationClock explicitly through the same
## production tick paths. Disable automatic per-frame advancement so yielding
## for scene/streaming work cannot race a fixture or double-advance one slice.
## Manual debug_advance_fauna(_chunk) remains authoritative in these modes.
func _freeze_automatic_world_ticks() -> void:
	if _controller != null:
		_controller.set("simulation_scale", 0.0)


func _dispatch() -> void:
	match _mode:
		"full":
			_active_report_path = REPORT_PATH
			await _run_full()
		"persist_read":
			_active_report_path = PERSIST_REPORT_PATH
			await _run_persist_read()
		"door":
			_active_report_path = DOOR_REPORT_PATH
			await _run_door()
		"birth_barriers":
			_active_report_path = "user://fauna_birth_barrier_report.json"
			_run_birth_barriers()
		"graze_barriers":
			_active_report_path = GRAZE_BARRIER_REPORT_PATH
			await _run_graze_barriers()
		"chronology":
			_active_report_path = CHRONOLOGY_REPORT_PATH
			await _run_chronology()
		"history_archive":
			_active_report_path = HISTORY_ARCHIVE_REPORT_PATH
			await _run_history_archive()
		"migration":
			_active_report_path = MIGRATION_REPORT_PATH
			await _run_migration()
		"shot":
			_active_report_path = SHOT_REPORT_PATH
			await _run_shot()
		_:
			_check("known_mode", false, _mode)
			_finish(REPORT_PATH, "FAUNA")


# --------------------------------------------------------------------------
# Focused chronological grazing review suite
# --------------------------------------------------------------------------

func _run_birth_barriers() -> void:
	_freeze_automatic_world_ticks()
	_check("birth_does_not_cross_closed_gate", _birth_barrier_case(
		Vector2i(2, 0), [], false))
	_check("birth_uses_far_site_with_open_gate", _birth_barrier_case(
		Vector2i(2, 0), [Vector2i.RIGHT], true))
	_check("birth_does_not_cut_a_diagonal_corner", _birth_barrier_case(
		Vector2i(1, 1), [Vector2i.RIGHT], false))
	_check("birth_uses_diagonal_site_with_both_sides_open", _birth_barrier_case(
		Vector2i(1, 1), [Vector2i.RIGHT, Vector2i.DOWN], true))
	_finish(_active_report_path, "FAUNA_BIRTH_BARRIERS")


func _birth_barrier_case(offset: Vector2i, gaps: Array, expect_birth: bool) -> bool:
	var data: Object = GeneratorScript.generate(Vector2i.ZERO, CoordsScript.SEED)
	data.call("fauna_clear")
	data.set("fauna_next_update", 0.0)
	var mother := Vector2i(12, 12)
	var father := mother + Vector2i.LEFT * 2
	var site: Vector2i = mother + offset
	var open: Dictionary = {site: true}
	for gap: Vector2i in gaps:
		open[mother + gap] = true
	for tile: Vector2i in [mother, father, site]:
		data.tiles[FaunaEcologyScript.cell_index(tile)] = FaunaTypesScript.TERRAIN_GRASS
	# An adjacent gap can be walked through but is not a birth habitat.
	for gap: Vector2i in gaps:
		data.tiles[FaunaEcologyScript.cell_index(mother + gap)] = FaunaTypesScript.TERRAIN_STONE
	# Only the two parents' own plants have food. Field values are real; merely
	# hold regenerated supply constant so unrelated starvation cannot abort this cycle.
	var ctx: Dictionary = {
		"terrain_at": _ctx_terrain,
		"blocked": _birth_fixture_blocked.bind(open),
		"plant_at": _birth_fixture_plant.bind(mother, father),
		"graze_at": _birth_fixture_graze.bind(mother, father),
	}
	# The father's ID sorts before the mother's. His local prospects may never
	# be used as a fallback for a closed site.
	_add_standalone_animal(data, father, 1, FaunaTypesScript.SEX_MALE, 1000.0, 0.0)
	_add_standalone_animal(data, mother, 2, FaunaTypesScript.SEX_FEMALE, 1000.0, 0.0)
	var slice_seconds: float = FaunaEcologyScript.SLICE_SECONDS
	var seed: int = CoordsScript.SEED
	var now: float = slice_seconds
	var started: Dictionary = FaunaEcologyScript.advance(data, now, seed, ctx, 1)
	var active: Dictionary = FaunaEcologyScript.animal_at(data, mother)
	var sire: Dictionary = FaunaEcologyScript.animal_at(data, father)
	var mother_id: String = str(active.get("id", ""))
	var father_id: String = str(sire.get("id", ""))
	if int(started.get("paired", 0)) != 1 or not (father_id < mother_id) \
			or int(active.get("phase", 0)) != FaunaTypesScript.PHASE_BREEDING \
			or str(active.get("partner", "")) != father_id or str(sire.get("partner", "")) != mother_id:
		return false
	while now < slice_seconds + FaunaTypesScript.gestation(FaunaTypesScript.HERBIVORE):
		now += slice_seconds
		var stats: Dictionary = FaunaEcologyScript.advance(data, now, seed, ctx, 1)
		if int(stats.get("born", 0)) != 0 or int(stats.get("aborted", 0)) != 0:
			if now < slice_seconds + FaunaTypesScript.gestation(FaunaTypesScript.HERBIVORE):
				return false
			var resident: Dictionary = FaunaEcologyScript.animal_at(data, site)
			for position: Vector2i in [father, mother]:
				var parent: Dictionary = FaunaEcologyScript.animal_at(data, position)
				var expected_id: String = father_id if position == father else mother_id
				if str(parent.get("id", "")) != expected_id or not str(parent.get("partner", "")).is_empty() \
						or int(parent.get("phase", -1)) != FaunaTypesScript.PHASE_IDLE \
						or float(parent.get("cooldown_until", 0.0)) <= now:
					return false
			if expect_birth:
				return int(stats.get("born", 0)) == 1 and FaunaEcologyScript.count(data) == 3 \\
					and not resident.is_empty() and float(resident.get("age", -1.0)) == 0.0
			return int(stats.get("born", 0)) == 0 and FaunaEcologyScript.count(data) == 2 \\
				and str(stats.get("abort_reason", "")) == "site" and resident.is_empty()
	return false


func _birth_fixture_blocked(tile: Vector2i, open: Dictionary) -> bool:
	return not open.has(tile)


func _birth_fixture_plant(tile: Vector2i, mother: Vector2i, father: Vector2i) -> Dictionary:
	return _ctx_full_food(tile) if tile == mother or tile == father else {
		"species": PlantTypesScript.NONE, "biomass": 0.0, "corrupted": false,
	}


func _birth_fixture_graze(tile: Vector2i, _amount: float, _time: float,
		mother: Vector2i, father: Vector2i) -> bool:
	return tile == mother or tile == father


func _run_graze_barriers() -> void:
	await _wait_frames(3)
	_controller.call("start_new_world", SLOT_MAIN)
	_freeze_automatic_world_ticks()
	await _wait_frames(3)
	_choose_fixture()
	var active: bool = await _wait_active(_fixture_chunk)
	_check("fauna_graze_barrier_fixture_active", active)
	if active:
		await _test_graze_barriers()
	_finish(GRAZE_BARRIER_REPORT_PATH, "FAUNA_GRAZE_BARRIERS")


func _run_door() -> void:
	await _wait_frames(3)
	_controller.call("start_new_world", SLOT_MAIN)
	_freeze_automatic_world_ticks()
	await _wait_frames(3)
	_choose_fixture()
	var active: bool = await _wait_active(_fixture_chunk)
	_check("fauna_door_fixture_active", active)
	if active:
		await _test_wildlife_door()
	_finish(DOOR_REPORT_PATH, "FAUNA_DOOR")


func _run_chronology() -> void:
	await _wait_frames(3)
	_controller.call("start_new_world", SLOT_MAIN)
	_freeze_automatic_world_ticks()
	await _wait_frames(3)
	_choose_fixture()
	var active: bool = await _wait_active(_fixture_chunk)
	_check("chronology_fixture_active", active, "chunk=%s" % str(_fixture_chunk))
	if active:
		await _test_fauna_historic_plant_read()
		await _test_history_event_cursor_order()
		await _test_history_views_share_owner_journal()
		await _test_fauna_historic_cross_chunk_grazing()
	_finish(CHRONOLOGY_REPORT_PATH, "FAUNA_CHRONOLOGY")


func _run_history_archive() -> void:
	await _wait_frames(3)
	_controller.call("start_new_world", SLOT_MAIN)
	_freeze_automatic_world_ticks()
	await _wait_frames(3)
	_choose_fixture()
	var active: bool = await _wait_active(_fixture_chunk)
	_check("history_archive_fixture_active", active, "chunk=%s" % str(_fixture_chunk))
	if active:
		await _test_plant_history_archive_pages()
	_finish(HISTORY_ARCHIVE_REPORT_PATH, "FAUNA_HISTORY_ARCHIVE")


# --------------------------------------------------------------------------
# full suite
# --------------------------------------------------------------------------

func _run_full() -> void:
	await _wait_frames(3)
	_controller.call("start_new_world", SLOT_MAIN)
	_freeze_automatic_world_ticks()
	await _wait_frames(3)
	_choose_fixture()
	var active: bool = await _wait_active(_fixture_chunk)
	_check("fixture_chunk_active", active, "chunk=%s" % str(_fixture_chunk))
	if not active:
		_finish(REPORT_PATH, "FAUNA")
		return

	await _test_schema_and_identity()
	await _test_far_future_id_persistence()
	await _test_initial_population()
	await _test_first_observation_history()
	await _test_mixed_checkpoint_history_liveness()
	await _test_plant_history_rebase_cache_reuse()
	await _test_fauna_historic_corruption_view()
	await _test_grazing_conservation()
	await _test_fauna_historic_plant_read()
	await _test_history_event_cursor_order()
	await _test_history_views_share_owner_journal()
	await _test_fauna_historic_cross_chunk_grazing()
	await _test_plant_history_archive_pages()
	await _test_breeding_cycle()
	await _test_starvation_and_death()
	await _test_corruption_limits()
	await _test_building_blocking()
	await _test_wildlife_door()
	await _test_graze_barriers()
	await _test_cross_chunk_movement()
	await _test_transfer_into_uninitialized_chunk()
	await _test_migrant_history_replay()
	await _test_migrant_ahead_destination()
	await _test_unload_reload()
	await _test_zero_population_persistence()
	await _test_save_load_and_slot_isolation()
	await _test_fog_boundaries()
	await _test_pause_and_no_offline_simulation()
	await _test_long_unload_ecology()
	await _test_existing_regressions()
	await _write_persist_fixture()
	_finish(REPORT_PATH, "FAUNA")


# --------------------------------------------------------------------------
# 1. schema / stable identity
# --------------------------------------------------------------------------

func _test_schema_and_identity() -> void:
	var id: String = FaunaEcologyScript.animal_id(FaunaTypesScript.HERBIVORE, 5, -3, 12000, 1)
	_check("id_shape", id == "f:1:5:-3:12000:1", id)
	var parsed: Dictionary = FaunaEcologyScript.parse_id(id)
	_check("id_roundtrip", bool(parsed.get("ok", false))
		and int(parsed.get("species", -1)) == FaunaTypesScript.HERBIVORE
		and int(parsed.get("birth_wx", 0)) == 5
		and int(parsed.get("birth_wy", 0)) == -3
		and int(parsed.get("birth_ms", 0)) == 12000
		and int(parsed.get("ordinal", 0)) == 1, str(parsed))
	# An identity may not depend on anything but its own fields: no node path,
	# no array index, no global RNG. Every malformed shape is refused here.
	# A legal id is namespace + five integers, so anything with the wrong field
	# count, a foreign namespace, an unknown species, a non-integer field, a
	# negative birth time, ordinal 0 or an out-of-range value is refused.
	var rejects: Array = [
		"", "1:2:3:4:5:6", "f:1:2:3:4", "f:1:2:3:4:5:6:7",
		"g:1:2:3:4:5", "f:0:2:3:4:5", "f:99:2:3:4:5", "f:1:x:3:4:5",
		"f:1:2:3:-4:5", "f:1:2:3:4:0", "f:1:2:3:4:2000000",
		"f:1:2:3:4:1000001", "f:1:2:3:4:1.5",
		# A birth instant is a 64-bit millisecond count: values that wrap or clamp
		# on the way in must be refused rather than silently renamed.
		"f:1:2:3:9223372036854775808:1", "f:1:2:3:99999999999999999999:1",
		"f:1:2:3:+5:1",
	]
	var bad: Array = []
	for candidate in rejects:
		if FaunaEcologyScript.is_valid_id(candidate):
			bad.append(str(candidate))
	_check("id_rejects_malformed", bad.is_empty(), ", ".join(bad))
	# The birth instant is a real sandbox quantity: world seconds x 1000 grows for
	# as long as the colony lives, so the parser must accept what the generator
	# produces at any age of the world. There is no lifetime ceiling any more.
	var old_cap_ms: int = 1000000000
	var beyond: String = FaunaEcologyScript.animal_id(FaunaTypesScript.HERBIVORE, 5, -3, old_cap_ms + 1, 1)
	var beyond_parsed: Dictionary = FaunaEcologyScript.parse_id(beyond)
	_check("id_time_has_no_artificial_cap",
		bool(beyond_parsed.get("ok", false))
		and int(beyond_parsed.get("birth_ms", 0)) == old_cap_ms + 1, beyond)
	# The exact literal the old parser rejected must be a valid identity now:
	# saved animals written before the fix use the same field spelling.
	_check("id_old_cap_value_still_valid",
		FaunaEcologyScript.is_valid_id("f:1:2:3:2000000000:1"),
		"former ceiling must remain readable")
	# Far-future, still inside int64: 2e12 ms is about 63 years of world time.
	var far_ms: int = 2000000000000
	var far: String = FaunaEcologyScript.animal_id(FaunaTypesScript.HERBIVORE, 7, -9, far_ms, 3)
	var far_parsed: Dictionary = FaunaEcologyScript.parse_id(far)
	_check("id_far_future_roundtrip",
		bool(far_parsed.get("ok", false))
		and int(far_parsed.get("birth_ms", 0)) == far_ms
		and int(far_parsed.get("ordinal", 0)) == 3
		and str(far_parsed.get("birth_wx")) == "7"
		and str(far_parsed.get("birth_wy")) == "-9", far)
	_check("id_hash_of_far_future_is_stable",
		FaunaEcologyScript.id_hash({"id": far}) != 0
		and FaunaEcologyScript.id_hash({"id": far}) == FaunaEcologyScript.id_hash({"id": far, "hunger": 50.0}),
		"hash %d" % FaunaEcologyScript.id_hash({"id": far}))
	# The hash used for determinism must come from the id components only, so two
	# dictionaries with equal ids hash equal even with different bookkeeping.
	var a: Dictionary = {"id": id, "species": 1, "hunger": 0.0}
	var b: Dictionary = {"id": id, "species": 1, "hunger": 88.0, "phase": 1}
	_check("id_hash_is_identity_only",
		FaunaEcologyScript.id_hash(a) == FaunaEcologyScript.id_hash(b), "hash equal")


# PR #83 review: a birth instant beyond the old 1e9 ms ceiling must survive the
# whole pipeline, not just parse_id(). The record, the decode and a real save/load
# round-trip all have to keep the exact same identity.
func _test_far_future_id_persistence() -> void:
	await _prepare_clear_chunk()
	var tile: Vector2i = _fixture_center()
	var far_ms: int = 2000000000000
	var id: String = FaunaEcologyScript.animal_id(
		FaunaTypesScript.HERBIVORE, tile.x, tile.y, far_ms, 77)
	_check("far_future_id_is_valid", FaunaEcologyScript.is_valid_id(id), id)
	_controller.call("debug_set_animal", tile, id, FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_FEMALE, 1000.0, 0.0, 1.0)
	var live: Object = _controller.call("debug_ecology_chunk", tile)
	_check("far_future_id_seeded_live", not _find_animal_in_chunk(live, id).is_empty(), id)

	# Wire format: serialize_ecology() -> deserialize_ecology() on a fresh record.
	var record: Dictionary = live.call("serialize_ecology")
	var probe: Object = ChunkDataScript.new(_fixture_chunk)
	var decoded: bool = bool(probe.call("deserialize_ecology", record, false, -1.0, 0, false, _fixture_chunk))
	var from_record: Dictionary = _find_animal_in_chunk(probe, id)
	_check("far_future_id_survives_record", decoded and not from_record.is_empty(),
		"decoded=%s id=%s" % [str(decoded), id])
	_check("far_future_id_keeps_birth_instant",
		int((FaunaEcologyScript.parse_id(str(from_record.get("id", ""))) as Dictionary).get("birth_ms", 0)) == far_ms,
		str(from_record.get("id", "")))

	# Real save slot, same process read-back.
	_check("far_future_id_save_ok", bool(_controller.call("save_slot", SLOT_MAIN)),
		str(_controller.call("last_save_error")))
	var loaded: Dictionary = _controller.call("load_slot", SLOT_MAIN)
	await _wait_frames(3)
	await _wait_active(_fixture_chunk)
	var after: Object = _controller.call("debug_ecology_chunk", tile)
	_check("far_future_id_survives_load",
		bool(loaded.get("ok", false)) and not _find_animal_in_chunk(after, id).is_empty(),
		"load=%s" % str(loaded.get("error", "")))


# --------------------------------------------------------------------------
# 2. deterministic initial population
# --------------------------------------------------------------------------

func _test_initial_population() -> void:
	var seed: int = CoordsScript.SEED
	var a: Object = GeneratorScript.generate(_fixture_chunk, seed)
	var b: Object = GeneratorScript.generate(_fixture_chunk, seed)
	var na: int = FaunaEcologyScript.baseline_animals(a, seed)
	var nb: int = FaunaEcologyScript.baseline_animals(b, seed)
	_check("baseline_count_positive", na > 0, "chunk=%s count=%d" % [str(_fixture_chunk), na])
	_check("baseline_is_deterministic", na == nb
		and FaunaEcologyScript.signature(a) == FaunaEcologyScript.signature(b),
		"%d vs %d" % [na, nb])
	_check("baseline_within_record_bound", na <= FaunaTypesScript.MAX_ANIMALS_PER_CHUNK,
		"count=%d bound=%d" % [na, FaunaTypesScript.MAX_ANIMALS_PER_CHUNK])
	# Every individual sits on habitable, uncorrupted ground, and its id names the
	# very cell it was born on.
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(_fixture_chunk)
	var bad_habitat: int = 0
	var bad_id: int = 0
	var sexes: Dictionary = {}
	var ids: Dictionary = {}
	for animal_v in (a.get("fauna_animals") as Array):
		var animal: Dictionary = animal_v as Dictionary
		var pos: Array = animal.get("pos", [])
		var tile := Vector2i(int(pos[0]), int(pos[1]))
		var local: Vector2i = CoordsScript.world_to_local_tile(tile)
		var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
		if not FaunaTypesScript.terrain_habitable(FaunaTypesScript.HERBIVORE, int(a.tiles[idx])) \
				or int(a.corruption[idx]) != 0:
			bad_habitat += 1
		var parsed: Dictionary = FaunaEcologyScript.parse_id(str(animal.get("id", "")))
		if not bool(parsed.get("ok", false)) \
				or int(parsed.get("birth_wx", 0)) != tile.x \
				or int(parsed.get("birth_wy", 0)) != tile.y:
			bad_id += 1
		ids[str(animal.get("id", ""))] = true
		sexes[int(animal.get("sex", 0))] = true
	_check("baseline_habitat_only", bad_habitat == 0, "violations=%d" % bad_habitat)
	_check("baseline_ids_are_coordinate_stable", bad_id == 0, "violations=%d" % bad_id)
	_check("baseline_ids_unique", ids.size() == na, "unique=%d count=%d" % [ids.size(), na])
	_check("baseline_has_both_sexes", sexes.size() == 2, "sexes=%d" % sexes.size())

	# "It is the same animal" survives an array permutation: identity lives in the
	# record, not in the slot it happens to occupy.
	var shuffled: Object = GeneratorScript.generate(_fixture_chunk, seed)
	FaunaEcologyScript.baseline_animals(shuffled, seed)
	var animals: Array = shuffled.get("fauna_animals")
	animals.reverse()
	_check("identity_independent_of_array_index",
		FaunaEcologyScript.signature(shuffled) == FaunaEcologyScript.signature(a),
		"signature after reversal")


# --------------------------------------------------------------------------
# 2b. first observation: t=0 baseline, deterministic history (design §5)
# --------------------------------------------------------------------------

func _ctx_terrain(_tile: Vector2i) -> int:
	return PlantTypesScript.TERRAIN_FOREST


func _ctx_full_food(_tile: Vector2i) -> Dictionary:
	return {
		"species": PlantTypesScript.WILD,
		"biomass": PlantTypesScript.max_biomass(PlantTypesScript.WILD),
		"corrupted": false,
	}


func _test_first_observation_history() -> void:
	var seed: int = CoordsScript.SEED
	var early: Object = GeneratorScript.generate(_fixture_chunk, seed)
	var late: Object = GeneratorScript.generate(_fixture_chunk, seed)
	var added_early: int = FaunaEcologyScript.ensure_initialized(early, 0.0, seed)
	var added_late: int = FaunaEcologyScript.ensure_initialized(late, 600.0, seed)
	_check("late_first_observe_starts_at_zero",
		added_early > 0 and added_late == added_early
		and absf(float(early.get("fauna_next_update"))) < 0.001
		and absf(float(late.get("fauna_next_update"))) < 0.001,
		"added=%d/%d cursor=%.1f/%.1f" % [added_early, added_late,
			float(early.get("fauna_next_update")), float(late.get("fauna_next_update"))])
	var young: int = 0
	for animal_v in (late.get("fauna_animals") as Array):
		if not FaunaEcologyScript.is_mature(animal_v as Dictionary):
			young += 1
	_check("late_first_observe_no_mature_cohort",
		young == FaunaEcologyScript.count(late),
		"young=%d total=%d" % [young, FaunaEcologyScript.count(late)])

	var ctx: Dictionary = {"seed": seed, "terrain_at": Callable(self, "_ctx_terrain")}
	# One world observed from t=0, another first seen at t=600. Both must replay
	# exactly the same 60 slices instead of the late one skipping history.
	for i in 60:
		FaunaEcologyScript.advance(early, float(i + 1) * FaunaEcologyScript.SLICE_SECONDS, seed, ctx)
	for _i in 60:
		FaunaEcologyScript.advance(late, 600.0, seed, ctx)
	_check("late_first_observe_matches_continuous",
		FaunaEcologyScript.signature(early) == FaunaEcologyScript.signature(late)
		and absf(float(early.get("fauna_next_update")) - 600.0) < 0.001
		and absf(float(late.get("fauna_next_update")) - 600.0) < 0.001,
		"cursors=%.1f/%.1f counts=%d/%d" % [float(early.get("fauna_next_update")),
			float(late.get("fauna_next_update")), FaunaEcologyScript.count(early),
			FaunaEcologyScript.count(late)])
	_check("late_first_observe_cursor_persists",
		absf(float(late.get("fauna_next_update")) - 600.0) < 0.001
		and int(float(late.get("fauna_next_update"))) == 600,
		"cursor=%s" % str(late.get("fauna_next_update")))



func _test_mixed_checkpoint_history_liveness() -> void:
	var owner_tile: Vector2i = _fixture_center()
	var owner: Object = _controller.call("debug_ecology_chunk", owner_tile)
	var streamer: Object = _controller.get("_streamer") as Object
	var saved: Array[Dictionary] = []
	var resolved: bool = owner != null
	if owner != null:
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var source: Object = streamer.call(
					"_plant_history_source_for", owner.coord + Vector2i(dx, dy))
				if source == null:
					resolved = false
					continue
				saved.append({
					"data": source,
					"checkpoint": float(source.get("plant_history_checkpoint_time")),
					"cursor": float(source.get("plant_next_slice")),
				})
	if saved.size() == 9:
		(saved[0]["data"] as Object).set("plant_history_checkpoint_time", 40.0)
		(saved[1]["data"] as Object).set("plant_history_checkpoint_time", -1.0)
		(saved[1]["data"] as Object).set("plant_next_slice", -1.0)
	for item in saved:
		var source: Object = item["data"] as Object
		item["expected_checkpoint"] = float(source.get("plant_history_checkpoint_time"))
		item["expected_cursor"] = float(source.get("plant_next_slice"))
	var history_map: Dictionary = streamer.get("_fauna_history_by_chunk") as Dictionary
	var owner_key: String = CoordsScript.chunk_key(owner.coord) if owner != null else ""
	var had_old_entry: bool = history_map.has(owner_key) if owner != null else false
	var old_entry: Variant = history_map.get(owner_key, null) if owner != null else null
	var view: Object = streamer.call("_prepare_fauna_history", owner, 0.0, 60.0) if owner != null else null
	var view_clock: float = float(view.call("clock")) if view != null else -1.0
	if view != null:
		view.call("begin_tick", 1)
	var replayed: int = int(view.call("advance_to", 20.0, 1)) if view != null else 0
	var cursors_unchanged: bool = saved.size() == 9
	for item in saved:
		var source: Object = item["data"] as Object
		if absf(float(source.get("plant_history_checkpoint_time")) - float(item["expected_checkpoint"])) > 0.0001 \
				or absf(float(source.get("plant_next_slice")) - float(item["expected_cursor"])) > 0.0001:
			cursors_unchanged = false
	for item in saved:
		var source: Object = item["data"] as Object
		source.set("plant_history_checkpoint_time", float(item["checkpoint"]))
		source.set("plant_next_slice", float(item["cursor"]))
	if owner != null:
		if had_old_entry:
			history_map[owner_key] = old_entry
		else:
			history_map.erase(owner_key)
	_check("mixed_checkpoint_neighbour_history_view_created",
		resolved and saved.size() == 9 and view != null and absf(view_clock) < 0.001,
		"resolved=%s chunks=%d view=%s clock=%.2f" % [
			str(resolved), saved.size(), str(view != null), view_clock])
	_check("mixed_checkpoint_history_replay_is_bounded_and_live",
		replayed == 1 and view != null and absf(float(view.call("clock")) - 20.0) < 0.001,
		"replayed=%d clock=%.2f" % [replayed,
			float(view.call("clock")) if view != null else -1.0])
	_check("mixed_checkpoint_view_does_not_jump_live_chunks",
		cursors_unchanged, "chunks=%d unchanged=%s" % [saved.size(), str(cursors_unchanged)])



func _test_plant_history_rebase_cache_reuse() -> void:
	var owner: Object = _controller.call("debug_ecology_chunk", _fixture_center())
	var streamer: Object = _controller.get("_streamer") as Object
	var history_map: Dictionary = streamer.get("_ecology_history_by_chunk") as Dictionary
	var old_history: Object = streamer.get("_ecology_history")
	var owner_key: String = CoordsScript.chunk_key(owner.coord) if owner != null else ""
	var had_old_entry: bool = history_map.has(owner_key) if owner != null else false
	var old_entry: Variant = history_map.get(owner_key, null) if owner != null else null
	var view: Object = streamer.call("_prepare_ecology_history", owner, 0.0, 100.0, true) if owner != null else null
	var initial_clock: float = float(view.call("clock")) if view != null else -1.0
	var advanced: int = 0
	var resumed: Object = null
	var resumed_clock: float = -1.0
	if view != null:
		view.call("begin_tick", 2)
		advanced = int(view.call("advance_to", 100.0, 2))
		var partial_clock: float = float(view.call("clock"))
		resumed = streamer.call("_prepare_ecology_history", owner, 0.0, 100.0, true)
		resumed_clock = float(resumed.call("clock")) if resumed != null else -1.0
		_check("plant_history_rebase_view_makes_bounded_progress",
			advanced == 2 and partial_clock == 40.0,
			"advanced=%d clock=%.1f" % [advanced, partial_clock])
		_check("plant_history_rebase_reuses_ahead_view",
			resumed == view and absf(resumed_clock - partial_clock) < 0.001,
			"same=%s clock=%.1f/%.1f" % [
				str(resumed == view), resumed_clock, partial_clock])
	else:
		_check("plant_history_rebase_view_makes_bounded_progress", false, "view missing")
		_check("plant_history_rebase_reuses_ahead_view", false, "view missing")
	if owner != null:
		if had_old_entry:
			history_map[owner_key] = old_entry
		else:
			history_map.erase(owner_key)
	streamer.set("_ecology_history", old_history)



func _test_fauna_historic_corruption_view() -> void:
	await _prepare_clear_chunk()
	var owner_tile: Vector2i = _fixture_center()
	var data: Object = _controller.call("debug_ecology_chunk", owner_tile)
	var streamer: Object = _controller.get("_streamer") as Object
	var owner_key: String = CoordsScript.chunk_key(data.coord)
	var baseline: Object = (streamer.get("_ecology_baseline_cache") as Dictionary).get(owner_key, null)
	if baseline == null:
		baseline = streamer.call("_cache_ecology_baseline", owner_key, data.coord)

	var best_idx: int = -1
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	for idx in PlantEcologyScript.CELL_COUNT:
		if int(baseline.plant_type[idx]) == PlantTypesScript.NONE \
				or int(baseline.corruption[idx]) != 0:
			continue
		if not FaunaTypesScript.terrain_habitable(
				FaunaTypesScript.HERBIVORE, int(baseline.tiles[idx])):
			continue
		best_idx = idx
		break
	if best_idx < 0:
		_check("fauna_historic_corruption_fixture_has_site", false, str(data.coord))
		_check("fauna_future_applied_corruption_uses_history", false, "no fixture")
		_check("fauna_history_reports_corruption_at_its_time", false, "no fixture")
		_check("fauna_birth_site_uses_slice_time_corruption", false, "no fixture")
		return

	var tile: Vector2i = origin + Vector2i(
		best_idx % CoordsScript.CHUNK_SIZE, int(best_idx / CoordsScript.CHUNK_SIZE))
	var saved_type: PackedByteArray = (data.plant_type as PackedByteArray).duplicate()
	var saved_biomass: PackedFloat32Array = (data.plant_biomass as PackedFloat32Array).duplicate()
	var saved_flags: PackedByteArray = (data.plant_flags as PackedByteArray).duplicate()
	var saved_updated: PackedFloat32Array = (data.plant_updated as PackedFloat32Array).duplicate()
	var saved_corruption: PackedByteArray = (data.corruption as PackedByteArray).duplicate()
	var saved_events: Array[Dictionary] = []
	for event_v in (data.get("plant_history_events") as Array):
		saved_events.append((event_v as Dictionary).duplicate(true))
	var saved_sequence: int = int(data.get("plant_history_next_sequence"))
	var saved_plant_cursor: float = float(data.get("plant_next_slice"))
	var saved_checkpoint: float = float(data.get("plant_history_checkpoint_time"))
	var saved_dirty: bool = bool(data.get("ecology_dirty"))
	var saved_animals: Array[Dictionary] = []
	for animal_v in (data.get("fauna_animals") as Array):
		saved_animals.append((animal_v as Dictionary).duplicate(true))
	var saved_fauna_cursor: float = float(data.get("fauna_next_update"))
	var history_map: Dictionary = streamer.get("_fauna_history_by_chunk") as Dictionary
	var had_history: bool = history_map.has(owner_key)
	var old_history: Variant = history_map.get(owner_key, null)

	# Simulate a future corruption already applied to live arrays while the
	# temporal journal says it occurs at t=40.
	data.call("fauna_clear")
	data.plant_type[best_idx] = PlantTypesScript.NONE
	data.plant_biomass[best_idx] = 0.0
	data.plant_flags[best_idx] = 0
	data.plant_updated[best_idx] = 0.0
	data.corruption[best_idx] = 1
	data.plant_next_slice = 20.0
	data.plant_history_checkpoint_time = -1.0
	(data.get("plant_history_events") as Array).clear()
	data.set("plant_history_next_sequence", 0)
	var recorded: Dictionary = data.call("record_plant_history_event",
		40.0, best_idx, PlantEcologyScript.HISTORY_CORRUPTION, 0.0, true)
	history_map.erase(owner_key)
	var view: Object = streamer.call("_prepare_fauna_history", data, 0.0, 60.0)
	if view != null:
		view.call("begin_tick", 2)
	var live_projection_valid_at_twenty: bool = bool(streamer.call(
		"_fauna_live_plant_projection_is_current", data, best_idx, 20.0))
	var history_required_at_twenty: bool = bool(streamer.call(
		"_fauna_chunk_needs_history", data, 20.0, 20.0))
	var before: Dictionary = streamer.call("_fauna_plant_at_at_time", tile, 20.0, data)
	var after: Dictionary = streamer.call("_fauna_plant_at_at_time", tile, 40.0, data)

	# Every legal birth candidate in this local region becomes corrupted at t=40.
	var mother_local: Vector2i = CoordsScript.world_to_local_tile(tile)
	var radius: int = FaunaTypesScript.birth_radius(FaunaTypesScript.HERBIVORE)
	var candidate_tiles: Array = []
	var baseline_corrupted_tiles: Array = []
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var local := mother_local + Vector2i(dx, dy)
			var candidate_idx: int = PlantEcologyScript.cell_index(local)
			if candidate_idx < 0:
				continue
			if not FaunaTypesScript.terrain_habitable(
					FaunaTypesScript.HERBIVORE, int(baseline.tiles[candidate_idx])):
				continue
			var candidate_tile: Vector2i = origin + local
			if int(baseline.corruption[candidate_idx]) != 0:
				baseline_corrupted_tiles.append(candidate_tile)
			else:
				candidate_tiles.append(candidate_tile)
	var mother: Dictionary = {"id": "historic-corruption-mother",
		"pos": [tile.x, tile.y], "species": FaunaTypesScript.HERBIVORE}
	var birth_ctx: Dictionary = {
		"terrain_at": Callable(streamer, "_fauna_terrain_at"),
		"plant_at_at_time": Callable(self, "_ctx_birth_corruption").bind(
			candidate_tiles, baseline_corrupted_tiles, 40.0),
	}
	var birth_before: Vector2i = FaunaEcologyScript._birth_cell(
		data, tile, FaunaEcologyScript.slice_index_of(20.0),
		20.0, CoordsScript.SEED, mother, birth_ctx)
	var birth_after: Vector2i = FaunaEcologyScript._birth_cell(
		data, tile, FaunaEcologyScript.slice_index_of(40.0),
		40.0, CoordsScript.SEED, mother, birth_ctx)

	_check("fauna_historic_corruption_fixture_has_site", bool(recorded.get("ok", false))
		and not candidate_tiles.is_empty(), "candidates=%d event=%s" % [
		candidate_tiles.size(), str(recorded.get("ok", false))])
	_check("fauna_future_applied_corruption_uses_history",
		view != null and not live_projection_valid_at_twenty and history_required_at_twenty
			and int(before.get("species", PlantTypesScript.NONE)) == int(baseline.plant_type[best_idx])
			and not bool(before.get("corrupted", true)),
		"view=%s live_valid=%s needs_history=%s before=%s" % [
			str(view != null), str(live_projection_valid_at_twenty),
			str(history_required_at_twenty), str(before)])
	_check("fauna_history_reports_corruption_at_its_time",
		view != null and int(after.get("species", PlantTypesScript.NONE)) == PlantTypesScript.NONE
			and bool(after.get("corrupted", false)),
		"after=%s" % str(after))
	_check("fauna_birth_site_uses_slice_time_corruption",
		birth_before != Vector2i(-1000000, -1000000)
			and birth_after == Vector2i(-1000000, -1000000),
		"before=%s after=%s candidates=%d" % [
			str(birth_before), str(birth_after), candidate_tiles.size()])

	# Restore the live fixture and any previously cached history entry.
	data.plant_type = saved_type
	data.plant_biomass = saved_biomass
	data.plant_flags = saved_flags
	data.plant_updated = saved_updated
	data.corruption = saved_corruption
	data.set("plant_history_events", saved_events)
	data.set("plant_history_next_sequence", saved_sequence)
	data.plant_next_slice = saved_plant_cursor
	data.plant_history_checkpoint_time = saved_checkpoint
	data.call("fauna_set", saved_animals)
	data.set("fauna_next_update", saved_fauna_cursor)
	data.set("ecology_dirty", saved_dirty)
	if had_history:
		history_map[owner_key] = old_history
	else:
		history_map.erase(owner_key)


func _ctx_birth_corruption(world_tile: Vector2i, at_time: float,
		future_corruption_tiles: Array, baseline_corrupted_tiles: Array,
		corruption_time: float) -> Dictionary:
	return {
		"species": PlantTypesScript.NONE,
		"biomass": 0.0,
		"corrupted": baseline_corrupted_tiles.has(world_tile) \
			or (at_time + 0.0001 >= corruption_time and future_corruption_tiles.has(world_tile)),
}


# --------------------------------------------------------------------------
# 3. grazing consumes real plant biomass
# --------------------------------------------------------------------------

func _test_grazing_conservation() -> void:
	await _prepare_clear_chunk()
	var tile: Vector2i = _fixture_center()
	var plant_tile: Vector2i = tile
	_controller.call("debug_set_plant", plant_tile, PlantTypesScript.WILD, 20.0, true)
	var placed: bool = bool(_controller.call("debug_set_animal", plant_tile, _id_for(plant_tile, 1),
		FaunaTypesScript.HERBIVORE, FaunaTypesScript.SEX_FEMALE, 1000.0, 90.0, 1.0))
	var local_count: int = FaunaEcologyScript.count(_controller.call("debug_ecology_chunk", plant_tile))
	_check("graze_fixture_placed", placed and local_count == 1,
		"placed=%s local=%d" % [str(placed), local_count])
	await _wait_frames(2)
	# Hold this cell's recovery timestamp exactly at the next fauna slice. The
	# test measures one bite, not the net of one bite plus ten seconds of growth.
	var plant_owner: Object = _controller.call("debug_ecology_chunk", plant_tile)
	var plant_local: Vector2i = CoordsScript.world_to_local_tile(plant_tile)
	var plant_idx: int = plant_local.y * CoordsScript.CHUNK_SIZE + plant_local.x
	var graze_start: float = float(_controller.call("simulation_time"))
	plant_owner.set("fauna_next_update", graze_start)
	plant_owner.plant_next_slice = graze_start
	plant_owner.plant_updated[plant_idx] = graze_start + FaunaEcologyScript.SLICE_SECONDS
	var before: float = _plant_biomass(plant_tile)
	var result: Dictionary = _controller.call("debug_advance_fauna_chunk", FaunaEcologyScript.SLICE_SECONDS, plant_tile)
	var after: float = _plant_biomass(plant_tile)
	var stats: Dictionary = result.get("stats", {}) as Dictionary
	var eaten: float = float(stats.get("biomass_eaten", 0.0))
	_check("graze_consumes_real_biomass", eaten > 0.0 and before - after > 0.0,
		"eaten=%.2f before=%.2f after=%.2f" % [eaten, before, after])
	# Cell-level conservation: this cell lost exactly one bite, and the world-wide
	# counter can only be larger (other chunks have their own animals). There is
	# no second biomass number to compare against -- this is the plant layer.
	var bite: float = FaunaTypesScript.bite_biomass(FaunaTypesScript.HERBIVORE)
	_check("graze_conservation_exact",
		absf((before - after) - bite) < 0.001 and eaten >= before - after - 0.001,
		"delta=%.4f bite=%.2f reported=%.2f" % [before - after, bite, eaten])
	_check("graze_keeps_plant_roots",
		int(_plant_species(plant_tile)) == PlantTypesScript.WILD,
		"species=%d" % _plant_species(plant_tile))
	_check("graze_biomass_never_negative", after >= 0.0, "after=%.2f" % after)
	# The bite is the plant layer's own unit: it must not create a second stock.
	var items: Dictionary = _controller.call("ground_items_at", plant_tile)
	_check("graze_produces_no_item", (items.get("items", []) as Array).is_empty(),
		"items=%d" % (items.get("items", []) as Array).size())
	var animal: Dictionary = _controller.call("fauna_info", plant_tile)
	_check("graze_relieves_hunger", bool(animal.get("present", false))
		and float(animal.get("hunger", 100.0)) < 90.0,
		"hunger=%.1f" % float(animal.get("hunger", -1.0)))

	# A repeated attempt cannot over-consume: drain the cell to below one bite and
	# prove the animal simply stops eating there.
	_controller.call("debug_set_plant", plant_tile, PlantTypesScript.WILD, 0.4, true)
	var reject_start: float = float(_controller.call("simulation_time"))
	plant_owner.set("fauna_next_update", reject_start)
	plant_owner.plant_next_slice = reject_start
	plant_owner.plant_updated[plant_idx] = reject_start + FaunaEcologyScript.SLICE_SECONDS
	var empty_before: float = _plant_biomass(plant_tile)
	var drained: Dictionary = _controller.call("debug_advance_fauna_chunk", FaunaEcologyScript.SLICE_SECONDS, plant_tile)
	_check("graze_refuses_cell_below_one_bite",
		absf(_plant_biomass(plant_tile) - empty_before) < 0.001
		and float((drained.get("stats", {}) as Dictionary).get("biomass_eaten", 0.0)) >= 0.0,
		"biomass=%.2f" % _plant_biomass(plant_tile))


func _test_fauna_historic_plant_read() -> void:
	await _prepare_clear_chunk()
	var owner_tile: Vector2i = _fixture_center()
	var data: Object = _controller.call("debug_ecology_chunk", owner_tile)
	var streamer: Object = _controller.get("_streamer") as Object
	var owner_key: String = CoordsScript.chunk_key(data.coord)
	var baseline: Object = (streamer.get("_ecology_baseline_cache") as Dictionary).get(owner_key, null)
	if baseline == null:
		baseline = streamer.call("_cache_ecology_baseline", owner_key, data.coord)
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var best_idx: int = -1
	var best_distance: int = 999999
	var center_local: Vector2i = CoordsScript.world_to_local_tile(owner_tile)
	for idx in PlantEcologyScript.CELL_COUNT:
		var species: int = int(baseline.plant_type[idx])
		if species == PlantTypesScript.NONE:
			continue
		var local := Vector2i(idx % CoordsScript.CHUNK_SIZE, int(idx / CoordsScript.CHUNK_SIZE))
		if local.x < 3 or local.x > 28 or local.y < 3 or local.y > 28:
			continue
		if not FaunaTypesScript.terrain_habitable(FaunaTypesScript.HERBIVORE, int(baseline.tiles[idx])):
			continue
		var distance: int = absi(local.x - center_local.x) + absi(local.y - center_local.y)
		if distance < best_distance:
			best_distance = distance
			best_idx = idx
	if best_idx < 0:
		_check("fauna_temporal_fixture_has_baseline_plant", false, str(data.coord))
		return

	var tile := Vector2i(origin.x + best_idx % CoordsScript.CHUNK_SIZE,
		origin.y + int(best_idx / CoordsScript.CHUNK_SIZE))
	var species_id: int = int(baseline.plant_type[best_idx])
	var maximum: float = PlantTypesScript.max_biomass(species_id)
	var baseline_biomass: float = float(baseline.plant_biomass[best_idx])
	var bite: float = FaunaTypesScript.bite_biomass(FaunaTypesScript.HERBIVORE)
	var biomass_at_forty: float = minf(maximum,
		baseline_biomass + PlantTypesScript.regrow_rate(species_id) * 40.0)
	var future_biomass: float = 0.25
	var harvest_amount: float = biomass_at_forty - future_biomass
	_check("fauna_temporal_fixture_has_historic_food",
		baseline_biomass > 0.0 and minf(maximum,
			baseline_biomass + PlantTypesScript.regrow_rate(species_id) * 10.0) >= bite * 2.0,
		"species=%d biomass_t0=%.3f max=%.3f bite=%.3f" % [
			species_id, baseline_biomass, maximum, bite])

	# The live plant owner already represents t=40, after a player harvest. The
	# journal keeps that event at t=40 while fauna is deliberately replayed at
	# t=10 and t=20. A correct result must not deduct those old bites directly
	# from this future live projection.
	data.call("fauna_clear")
	data.set("fauna_next_update", 0.0)
	data.plant_type[best_idx] = species_id
	data.plant_biomass[best_idx] = future_biomass
	data.plant_flags[best_idx] = PlantTypesScript.FLAG_ROOTS
	data.plant_updated[best_idx] = 40.0
	data.corruption[best_idx] = 0
	data.plant_next_slice = 40.0
	(data.get("plant_history_events") as Array).clear()
	data.set("plant_history_next_sequence", 0)
	var harvest_record: Dictionary = data.call(
		"record_plant_history_event", 40.0, best_idx,
		PlantEcologyScript.HISTORY_HARVEST, harvest_amount, true)
	_check("fauna_temporal_fixture_future_harvest_recorded",
		bool(harvest_record.get("ok", false))
			and absf(float(data.plant_biomass[best_idx]) - future_biomass) < 0.001,
		str(harvest_record))

	var animal_id: String = _id_for(tile, 96)
	var placed: bool = bool(_controller.call("debug_set_animal", tile, animal_id,
		FaunaTypesScript.HERBIVORE, FaunaTypesScript.SEX_FEMALE, 1000.0, 0.0, 1.0))
	var animal: Dictionary = _find_animal_in_chunk(data, animal_id)
	if not animal.is_empty():
		animal["updated"] = 0.0
	# Prepare the owner's deterministic t=0 replay before querying a historical
	# slice. The gameplay tick normally does this preflight itself; this direct
	# provider assertion must establish the same context explicitly.
	var history_view: Object = streamer.call("_prepare_fauna_history", data, 0.0)
	_check("fauna_temporal_history_view_prepared",
		history_view != null and absf(float(history_view.call("clock"))) < 0.001,
		"clock=%.3f" % (float(history_view.call("clock")) if history_view != null else -1.0))
	if history_view != null:
		history_view.call("begin_tick", FaunaEcologyScript.MAX_SLICES_PER_TICK + 2)
	var historical_before_bite: Dictionary = streamer.call(
		"_fauna_plant_at_at_time", tile, 10.0, data)
	_check("fauna_historic_read_uses_slice_time",
		placed
			and int(historical_before_bite.get("species", PlantTypesScript.NONE)) == species_id
			and float(historical_before_bite.get("biomass", 0.0)) >= bite * 2.0
			and absf(float(historical_before_bite.get("biomass", -1.0)) - future_biomass) > 1.0,
		"historical=%s live_biomass=%.3f" % [str(historical_before_bite), future_biomass])

	var stats: Dictionary = streamer.call("_empty_fauna_stats", 1)
	streamer.call("_tick_fauna_chunk", data, 20.0, stats)
	var events: Array = data.get("plant_history_events") as Array
	var graze_events: Array = []
	for event_v in events:
		var event: Dictionary = event_v as Dictionary
		if int(event.get("kind", 0)) == PlantEcologyScript.HISTORY_GRAZE:
			graze_events.append(event)
	_check("fauna_historic_grazing_records_two_ordered_bites",
		int(stats.get("fed", 0)) == 2 and graze_events.size() == 2
			and absf(float((graze_events[0] as Dictionary).get("time", -1.0)) - 10.0) < 0.001
			and absf(float((graze_events[1] as Dictionary).get("time", -1.0)) - 20.0) < 0.001,
		"fed=%d journal=%s" % [int(stats.get("fed", 0)), str(graze_events)])
	_check("fauna_historic_bites_do_not_mutate_future_projection",
		absf(float(data.plant_biomass[best_idx]) - future_biomass) < 0.001
			and not bool((graze_events[0] as Dictionary).get("projection_applied", true))
			and not bool((graze_events[1] as Dictionary).get("projection_applied", true)),
		"live=%.3f future=%.3f" % [float(data.plant_biomass[best_idx]), future_biomass])

	# Independent chronological reference for the same plant cell: t=10 bite,
	# grow to t=20 and bite again, grow to t=40, then commit the t=40 harvest.
	var chronological: Object = ChunkDataScript.new(data.coord)
	chronological.plant_type = (baseline.plant_type as PackedByteArray).duplicate()
	chronological.plant_biomass = (baseline.plant_biomass as PackedFloat32Array).duplicate()
	chronological.plant_flags = (baseline.plant_flags as PackedByteArray).duplicate()
	chronological.plant_updated = (baseline.plant_updated as PackedFloat32Array).duplicate()
	chronological.corruption = (baseline.corruption as PackedByteArray).duplicate()
	PlantEcologyScript.catch_up_cell(chronological, best_idx, 10.0)
	PlantEcologyScript.apply_history_event(chronological, {
		"time": 10.0, "sequence": 1, "cell": best_idx,
		"kind": PlantEcologyScript.HISTORY_GRAZE, "amount": bite,
	})
	PlantEcologyScript.catch_up_cell(chronological, best_idx, 20.0)
	PlantEcologyScript.apply_history_event(chronological, {
		"time": 20.0, "sequence": 2, "cell": best_idx,
		"kind": PlantEcologyScript.HISTORY_GRAZE, "amount": bite,
	})
	PlantEcologyScript.catch_up_cell(chronological, best_idx, 40.0)
	PlantEcologyScript.apply_history_event(chronological, {
		"time": 40.0, "sequence": 3, "cell": best_idx,
		"kind": PlantEcologyScript.HISTORY_HARVEST, "amount": harvest_amount,
	})
	# _tick_ecology_chunk consumes the same stat keys as update_ecology_all;
	# build the minimal per-chunk accumulator here instead of calling a nonexistent
	# private factory on ChunkStreamer.
	var rebase_stats: Dictionary = {
		"chunks": 0,
		"grown": 0,
		"spreads": 0,
		"slices": 0,
		"backlog": 0,
		"initialized": 0,
		"history_slices": 0,
		"history_view_created": 0,
		"history_budget_deferred": 0,
		"history_rebased": 0,
	}
	streamer.call("_tick_ecology_chunk", data, 40.0, rebase_stats, 2)
	_check("fauna_historic_rebase_completes_with_bounded_history",
		not bool(data.call("has_unapplied_plant_history_events"))
			and int(rebase_stats.get("history_rebased", 0)) == 1
			and int(rebase_stats.get("history_slices", 0)) <= 2,
		str(rebase_stats))
	_check("fauna_historic_live_projection_matches_chronological",
		absf(float(data.plant_biomass[best_idx])
			- float(chronological.plant_biomass[best_idx])) < 0.01
			and int(data.plant_type[best_idx]) == int(chronological.plant_type[best_idx])
			and absf(float(data.plant_updated[best_idx])
				- float(chronological.plant_updated[best_idx])) < 0.01,
		"replayed=%.3f chronological=%.3f updated=%.2f/%.2f" % [
			float(data.plant_biomass[best_idx]), float(chronological.plant_biomass[best_idx]),
			float(data.plant_updated[best_idx]), float(chronological.plant_updated[best_idx])])
	_check("fauna_historic_bites_then_harvest_preserve_single_live_plant_stock",
		absf(float(data.plant_biomass[best_idx])
			- float(chronological.plant_biomass[best_idx])) < 0.01
			and absf(float(data.plant_updated[best_idx]) - 40.0) < 0.01,
		"biomass=%.3f chronological=%.3f updated=%.1f" % [
			float(data.plant_biomass[best_idx]),
			float(chronological.plant_biomass[best_idx]),
			float(data.plant_updated[best_idx])])

	# The event journal must persist and decode as a single ecology state. The
	# replay of the saved journal at t=40 must agree with the live projection.
	# This scenario intentionally records a harvest at t=40 after two bites
	# at t=10/t=20. The save validator correctly rejects future events, so bring
	# the actual shared world clock to the scenario's final instant before taking
	# the serialized snapshot. Do not lie to the decoder about root world time.
	var clock: Object = _controller.call("simulation_clock_service")
	var now: float = float(_controller.call("simulation_time"))
	if clock != null and now < 40.0:
		clock.call("advance", 40.0 - now)
	var saved_world_time: float = float(_controller.call("simulation_time"))
	var serialized: Dictionary = data.call("serialize_ecology")
	var decoded: Object = ChunkDataScript.new(data.coord)
	var decoded_ok: bool = bool(decoded.call(
		"deserialize_ecology", serialized, false, saved_world_time, 0, false, data.coord))
	_check("fauna_plant_history_journal_survives_serialization",
		decoded_ok and not bool(decoded.call("has_unapplied_plant_history_events"))
			and (decoded.get("plant_history_events") as Array).size() == events.size(),
		"decoded=%s events=%d/%d saved_world_time=%.3f" % [
			str(decoded_ok), (decoded.get("plant_history_events") as Array).size(),
			events.size(), saved_world_time])

	# Build a new history view from the journal and prove that t=10 still contains
	# the first bite and t=40 contains the future harvest, independent of load order.
	(streamer.get("_fauna_history_by_chunk") as Dictionary).erase(owner_key)
	var reloaded_view: Object = streamer.call("_prepare_fauna_history", decoded, 0.0)
	# cell_at() is intentionally bounded by the view's current tick budget.
	# Give this fresh view the two slices needed to reach t=40.
	reloaded_view.call("begin_tick", 2)
	var at_ten: Dictionary = reloaded_view.call("cell_at", tile, 10.0)
	var at_forty: Dictionary = reloaded_view.call("cell_at", tile, 40.0)
	var expected_at_ten: float = minf(maximum,
		baseline_biomass + PlantTypesScript.regrow_rate(species_id) * 10.0) - bite
	_check("fauna_plant_history_replay_keeps_past_and_future_events",
		int(at_ten.get("species", PlantTypesScript.NONE)) == species_id
			and absf(float(at_ten.get("biomass", -1.0)) - expected_at_ten) < 0.01
			and absf(float(at_forty.get("biomass", -1.0))
				- float(chronological.plant_biomass[best_idx])) < 0.01,
		"t10=%s expected_t10=%.3f t40=%s chronological_t40=%.3f" % [
			str(at_ten), expected_at_ten, str(at_forty),
			float(chronological.plant_biomass[best_idx])])
	# Plant and fauna chunks are advanced by separate round-robin cursors. Model
	# the real case where fauna processes t=10 and t=20 while this plant chunk is
	# still at t=0. Cursor lag alone must trigger historical replay even though
	# no individual plant timestamp is in the future.
	var saved_plant_types: PackedByteArray = (data.plant_type as PackedByteArray).duplicate()
	var saved_plant_biomass: PackedFloat32Array = (data.plant_biomass as PackedFloat32Array).duplicate()
	var saved_plant_flags: PackedByteArray = (data.plant_flags as PackedByteArray).duplicate()
	var saved_plant_updated: PackedFloat32Array = (data.plant_updated as PackedFloat32Array).duplicate()
	var saved_plant_corruption: PackedByteArray = (data.corruption as PackedByteArray).duplicate()
	var saved_plant_cursor: float = float(data.get("plant_next_slice"))
	var saved_events: Array = (data.get("plant_history_events") as Array).duplicate(true)
	var saved_event_sequence: int = int(data.get("plant_history_next_sequence"))
	var saved_ecology_dirty: bool = bool(data.get("ecology_dirty"))
	data.plant_type = (baseline.plant_type as PackedByteArray).duplicate()
	data.plant_biomass = (baseline.plant_biomass as PackedFloat32Array).duplicate()
	data.plant_flags = (baseline.plant_flags as PackedByteArray).duplicate()
	data.plant_updated = (baseline.plant_updated as PackedFloat32Array).duplicate()
	data.corruption = (baseline.corruption as PackedByteArray).duplicate()
	data.plant_next_slice = 0.0
	(data.get("plant_history_events") as Array).clear()
	data.set("plant_history_next_sequence", 0)

	var active_map: Dictionary = streamer.get("_active") as Dictionary
	var cached_map: Dictionary = streamer.get("_cached") as Dictionary
	var fauna_history_map: Dictionary = streamer.get("_fauna_history_by_chunk") as Dictionary
	var ecology_history_map: Dictionary = streamer.get("_ecology_history_by_chunk") as Dictionary
	var active_backup: Dictionary = active_map.duplicate()
	var cached_backup: Dictionary = cached_map.duplicate()
	var fauna_history_backup: Dictionary = fauna_history_map.duplicate()
	var ecology_history_backup: Dictionary = ecology_history_map.duplicate()
	active_map.clear()
	active_map[owner_key] = data
	cached_map.clear()
	fauna_history_map.clear()
	ecology_history_map.clear()

	var lag_requires_history: bool = bool(streamer.call(
		"_fauna_chunk_needs_history", data, 10.0, 20.0))
	var lag_view: Object = streamer.call("_prepare_fauna_history", data, 0.0)
	lag_view.call("begin_tick", 2)
	var lagged_at_twenty: Dictionary = streamer.call(
		"_fauna_plant_at_at_time", tile, 20.0, data)
	var expected_at_twenty: float = minf(maximum,
		baseline_biomass + PlantTypesScript.regrow_rate(species_id) * 20.0)
	var live_before_lagged_bite: float = float(data.plant_biomass[best_idx])
	var lagged_bite_succeeded: bool = bool(streamer.call(
		"_fauna_graze_at", tile, bite, 20.0, data))
	var lagged_event: Dictionary = {}
	var lag_events: Array = data.get("plant_history_events") as Array
	if not lag_events.is_empty():
		lagged_event = (lag_events[lag_events.size() - 1] as Dictionary)
	var lagged_after_bite: Dictionary = streamer.call(
		"_fauna_plant_at_at_time", tile, 20.0, data)
	_check("fauna_plant_cursor_behind_second_slice_uses_historical_replay",
		lag_requires_history
			and int(lagged_at_twenty.get("species", PlantTypesScript.NONE)) == species_id
			and absf(float(lagged_at_twenty.get("biomass", -1.0)) - expected_at_twenty) < 0.01,
		"history=%s t20=%s expected=%.3f" % [
			str(lag_requires_history), str(lagged_at_twenty), expected_at_twenty])
	_check("fauna_lagged_boundary_bite_waits_for_plant_rebase",
		lagged_bite_succeeded
			and is_equal_approx(float(data.plant_biomass[best_idx]), live_before_lagged_bite)
			and not bool(lagged_event.get("projection_applied", true))
			and absf(float(lagged_after_bite.get("biomass", -1.0))
				- (expected_at_twenty - bite)) < 0.01,
		"live=%.3f event=%s historical_after=%s" % [
			float(data.plant_biomass[best_idx]), str(lagged_event), str(lagged_after_bite)])

	active_map.clear()
	active_map.merge(active_backup, true)
	cached_map.clear()
	cached_map.merge(cached_backup, true)
	fauna_history_map.clear()
	fauna_history_map.merge(fauna_history_backup, true)
	ecology_history_map.clear()
	ecology_history_map.merge(ecology_history_backup, true)
	data.plant_type = saved_plant_types
	data.plant_biomass = saved_plant_biomass
	data.plant_flags = saved_plant_flags
	data.plant_updated = saved_plant_updated
	data.corruption = saved_plant_corruption
	data.plant_next_slice = saved_plant_cursor
	(data.get("plant_history_events") as Array).clear()
	for event_v in saved_events:
		(data.get("plant_history_events") as Array).append(event_v)
	data.set("plant_history_next_sequence", saved_event_sequence)
	data.set("ecology_dirty", saved_ecology_dirty)
	fauna_history_map.erase(owner_key)

	# A historical bite can remain unapplied when the plant rebase exhausts its
	# per-tick history budget. Even when the plant cursor equals the fauna-required
	# boundary, that live projection is incomplete until the journal is rebased.
	var pending_saved_types: PackedByteArray = (data.plant_type as PackedByteArray).duplicate()
	var pending_saved_biomass: PackedFloat32Array = (data.plant_biomass as PackedFloat32Array).duplicate()
	var pending_saved_flags: PackedByteArray = (data.plant_flags as PackedByteArray).duplicate()
	var pending_saved_updated: PackedFloat32Array = (data.plant_updated as PackedFloat32Array).duplicate()
	var pending_saved_corruption: PackedByteArray = (data.corruption as PackedByteArray).duplicate()
	var pending_saved_cursor: float = float(data.get("plant_next_slice"))
	var pending_saved_events: Array = (data.get("plant_history_events") as Array).duplicate(true)
	var pending_saved_sequence: int = int(data.get("plant_history_next_sequence"))
	var pending_saved_dirty: bool = bool(data.get("ecology_dirty"))
	data.plant_type = (baseline.plant_type as PackedByteArray).duplicate()
	data.plant_biomass = (baseline.plant_biomass as PackedFloat32Array).duplicate()
	data.plant_flags = (baseline.plant_flags as PackedByteArray).duplicate()
	data.plant_updated = (baseline.plant_updated as PackedFloat32Array).duplicate()
	data.corruption = (baseline.corruption as PackedByteArray).duplicate()
	data.plant_next_slice = 20.0
	(data.get("plant_history_events") as Array).clear()
	data.set("plant_history_next_sequence", 0)
	var pending_first_event: Dictionary = data.call(
		"record_plant_history_event", 15.0, best_idx,
		PlantEcologyScript.HISTORY_GRAZE, bite, false)

	var pending_active_backup: Dictionary = active_map.duplicate()
	var pending_cached_backup: Dictionary = cached_map.duplicate()
	var pending_fauna_history_backup: Dictionary = fauna_history_map.duplicate()
	var pending_ecology_history_backup: Dictionary = ecology_history_map.duplicate()
	active_map.clear()
	active_map[owner_key] = data
	cached_map.clear()
	fauna_history_map.clear()
	ecology_history_map.clear()
	var pending_requires_history: bool = bool(streamer.call(
		"_fauna_chunk_needs_history", data, 30.0, 30.0))
	var pending_view: Object = streamer.call("_prepare_fauna_history", data, 20.0)
	pending_view.call("begin_tick", 2)
	var pending_before_bite: Dictionary = streamer.call(
		"_fauna_plant_at_at_time", tile, 30.0, data)
	var pending_at_fifteen: float = minf(maximum,
		baseline_biomass + PlantTypesScript.regrow_rate(species_id) * 15.0) - bite
	var pending_expected_before: float = minf(maximum,
		pending_at_fifteen + PlantTypesScript.regrow_rate(species_id) * 15.0)
	var pending_live_before: float = float(data.plant_biomass[best_idx])
	var pending_second_bite_succeeded: bool = bool(streamer.call(
		"_fauna_graze_at", tile, bite, 30.0, data))
	var pending_journal: Array = data.get("plant_history_events") as Array
	var pending_second_event: Dictionary = {}
	if pending_journal.size() >= 2:
		pending_second_event = pending_journal[pending_journal.size() - 1] as Dictionary
	var pending_after_bite: Dictionary = streamer.call(
		"_fauna_plant_at_at_time", tile, 30.0, data)
	var pending_expected_after: float = pending_expected_before - bite
	_check("fauna_unapplied_history_forces_historical_read_at_matching_cursor",
		bool(pending_first_event.get("ok", false))
			and pending_requires_history
			and int(pending_before_bite.get("species", PlantTypesScript.NONE)) == species_id
			and absf(float(pending_before_bite.get("biomass", -1.0))
				- pending_expected_before) < 0.01,
		"history=%s pending=%s read=%s expected=%.3f" % [
			str(pending_requires_history), str(pending_first_event),
			str(pending_before_bite), pending_expected_before])
	_check("fauna_new_bite_stays_unapplied_behind_older_history_event",
		pending_second_bite_succeeded
			and is_equal_approx(float(data.plant_biomass[best_idx]), pending_live_before)
			and pending_journal.size() == 2
			and not bool(pending_second_event.get("projection_applied", true))
			and absf(float(pending_after_bite.get("biomass", -1.0))
				- pending_expected_after) < 0.01,
		"live=%.3f second=%s after=%s expected=%.3f" % [
			float(data.plant_biomass[best_idx]), str(pending_second_event),
			str(pending_after_bite), pending_expected_after])

	active_map.clear()
	active_map.merge(pending_active_backup, true)
	cached_map.clear()
	cached_map.merge(pending_cached_backup, true)
	fauna_history_map.clear()
	fauna_history_map.merge(pending_fauna_history_backup, true)
	ecology_history_map.clear()
	ecology_history_map.merge(pending_ecology_history_backup, true)
	data.plant_type = pending_saved_types
	data.plant_biomass = pending_saved_biomass
	data.plant_flags = pending_saved_flags
	data.plant_updated = pending_saved_updated
	data.corruption = pending_saved_corruption
	data.plant_next_slice = pending_saved_cursor
	(data.get("plant_history_events") as Array).clear()
	for event_v in pending_saved_events:
		(data.get("plant_history_events") as Array).append(event_v)
	data.set("plant_history_next_sequence", pending_saved_sequence)
	data.set("ecology_dirty", pending_saved_dirty)
	fauna_history_map.erase(owner_key)




## The history view should only inspect newly reached events, and a late event
## that falls behind an already-applied timestamp must invalidate the view.
func _test_history_event_cursor_order() -> void:
	var coord: Vector2i = _fixture_chunk
	var baseline: Object = GeneratorScript.generate(coord, CoordsScript.SEED)
	var best_idx: int = -1
	var bite: float = FaunaTypesScript.bite_biomass(FaunaTypesScript.HERBIVORE)
	for idx in PlantEcologyScript.CELL_COUNT:
		if int(baseline.plant_type[idx]) != PlantTypesScript.NONE \
				and int(baseline.corruption[idx]) == 0 \
				and float(baseline.plant_biomass[idx]) >= bite * 2.0:
			best_idx = idx
			break
	if best_idx < 0:
		_check("fauna_history_cursor_fixture_has_food", false, str(coord))
		return
	var tile: Vector2i = CoordsScript.chunk_to_world_origin(coord) + Vector2i(
		best_idx % CoordsScript.CHUNK_SIZE, int(best_idx / CoordsScript.CHUNK_SIZE))
	var species: int = int(baseline.plant_type[best_idx])
	var later_event: Dictionary = {
		"time": 10.0, "sequence": 1, "cell": best_idx,
		"kind": PlantEcologyScript.HISTORY_GRAZE, "amount": bite,
	}
	var earlier_event: Dictionary = {
		"time": 5.0, "sequence": 2, "cell": best_idx,
		"kind": PlantEcologyScript.HISTORY_GRAZE, "amount": bite,
	}

	var late_view: Object = PlantHistoryViewScript.new(CoordsScript.SEED)
	late_view.call("add_chunk", baseline)
	var later_accepted: bool = bool(late_view.call("record_event", coord, later_event))
	var out_of_order_accepted: bool = bool(late_view.call("record_event", coord, earlier_event))
	_check("fauna_history_rejects_event_behind_applied_frontier",
		later_accepted and not out_of_order_accepted,
		"later=%s out_of_order=%s" % [str(later_accepted), str(out_of_order_accepted)])

	var ordered_data: Object = GeneratorScript.generate(coord, CoordsScript.SEED)
	ordered_data.call("record_plant_history_event", 5.0, best_idx,
		PlantEcologyScript.HISTORY_GRAZE, bite, true)
	ordered_data.call("record_plant_history_event", 10.0, best_idx,
		PlantEcologyScript.HISTORY_GRAZE, bite, true)
	var ordered_view: Object = PlantHistoryViewScript.new(CoordsScript.SEED)
	ordered_view.call("add_chunk", ordered_data)
	ordered_view.call("begin_tick", 2)
	var actual: Dictionary = ordered_view.call("cell_at", tile, 10.0)

	var chronological: Object = GeneratorScript.generate(coord, CoordsScript.SEED)
	PlantEcologyScript.catch_up_cell(chronological, best_idx, 5.0)
	PlantEcologyScript.apply_history_event(chronological, earlier_event)
	PlantEcologyScript.catch_up_cell(chronological, best_idx, 10.0)
	PlantEcologyScript.apply_history_event(chronological, later_event)
	var expected_biomass: float = float(chronological.plant_biomass[best_idx])
	var history_key: String = CoordsScript.chunk_key(coord)
	var cursor_map: Dictionary = ordered_view.get("_event_cursor_by_chunk") as Dictionary
	var cursor: int = int(cursor_map.get(history_key, -1))
	var applied_map: Dictionary = ordered_view.get("_applied_event_sequences") as Dictionary
	var retained_applied: int = (applied_map.get(history_key, {}) as Dictionary).size()
	_check("fauna_history_cursor_replays_each_event_once_in_time_order",
		int(actual.get("species", PlantTypesScript.NONE)) == species
			and absf(float(actual.get("biomass", -1.0)) - expected_biomass) < 0.01
			and cursor == 2,
		"actual=%s expected=%.3f cursor=%d" % [
			str(actual), expected_biomass, cursor])
	_check("fauna_history_releases_replayed_event_markers",
		retained_applied == 0,
		"retained=%d cursor=%d" % [retained_applied, cursor])


## Multiple replay views over one owner must share the same sorted journal buffer.
## A later append refreshes the buffer in place, so an idle sibling view sees the
## event immediately without receiving another deep copy of the history.
func _test_history_views_share_owner_journal() -> void:
	var coord: Vector2i = _fixture_chunk
	var owner: Object = GeneratorScript.generate(coord, CoordsScript.SEED)
	var origin: Object = GeneratorScript.generate(coord, CoordsScript.SEED)
	var cell: int = -1
	for idx in PlantEcologyScript.CELL_COUNT:
		if int(owner.plant_type[idx]) != PlantTypesScript.NONE \
				and int(owner.corruption[idx]) == 0:
			cell = idx
			break
	if cell < 0:
		_check("history_views_shared_fixture_has_plant", false, str(coord))
		return
	for event_time in [10.0, 5.0]:
		var recorded: Dictionary = owner.call("record_plant_history_event",
			event_time, cell, PlantEcologyScript.HISTORY_CLEAR, 0.0, true)
		if not bool(recorded.get("ok", false)):
			_check("history_views_shared_fixture_records", false, str(recorded))
			return
	origin.call("set_plant_history_event_source", owner)
	var first: Object = PlantHistoryViewScript.new(CoordsScript.SEED)
	var second: Object = PlantHistoryViewScript.new(CoordsScript.SEED)
	first.call("add_chunk", origin)
	second.call("add_chunk", origin)
	var key: String = CoordsScript.chunk_key(coord)
	var first_events: Array = (first.get("_events_by_chunk") as Dictionary).get(key, []) as Array
	var second_events: Array = (second.get("_events_by_chunk") as Dictionary).get(key, []) as Array
	_check("history_views_start_with_shared_sorted_journal",
		first_events.size() == 2 and second_events.size() == 2
			and int((first_events[0] as Dictionary).get("sequence", 0)) == 2
			and int((first_events[1] as Dictionary).get("sequence", 0)) == 1,
		"first=%s second=%s" % [str(first_events), str(second_events)])
	var late_added: Dictionary = owner.call("record_plant_history_event",
		7.0, cell, PlantEcologyScript.HISTORY_CLEAR, 0.0, true)
	if not bool(late_added.get("ok", false)):
		_check("history_views_shared_late_append_succeeds", false, str(late_added))
		return
	# This is the same single refresh the live ChunkStreamer performs before
	# publishing the batch to any view.
	owner.call("plant_history_events_in_time_order")
	var accepted_late: bool = bool(first.call("record_event", coord,
		late_added.get("event", {}) as Dictionary))
	var late_after: Array = (first.get("_events_by_chunk") as Dictionary).get(key, []) as Array
	var late_sibling: Array = (second.get("_events_by_chunk") as Dictionary).get(key, []) as Array
	_check("history_views_share_late_timestamp_reorder",
		accepted_late and late_after.size() == 3 and late_sibling.size() == 3
			and int((late_sibling[0] as Dictionary).get("sequence", 0)) == 2
			and int((late_sibling[1] as Dictionary).get("sequence", 0)) == 3
			and int((late_sibling[2] as Dictionary).get("sequence", 0)) == 1,
		"accepted=%s first=%s sibling=%s" % [
			str(accepted_late), str(late_after), str(late_sibling)])
	var added: Dictionary = owner.call("record_plant_history_event",
		15.0, cell, PlantEcologyScript.HISTORY_CLEAR, 0.0, true)
	if not bool(added.get("ok", false)):
		_check("history_views_shared_append_succeeds", false, str(added))
		return
	var accepted_first: bool = bool(first.call("record_event", coord,
		added.get("event", {}) as Dictionary))
	var first_after: Array = (first.get("_events_by_chunk") as Dictionary).get(key, []) as Array
	var second_after: Array = (second.get("_events_by_chunk") as Dictionary).get(key, []) as Array
	_check("history_views_share_event_array_after_owner_append",
		accepted_first and first_after.size() == 4 and second_after.size() == 4
			and int((second_after[3] as Dictionary).get("sequence", 0)) == 4,
		"accepted=%s first=%d second=%d" % [
			str(accepted_first), first_after.size(), second_after.size()])
	var accepted_second: bool = bool(second.call("record_event", coord,
		added.get("event", {}) as Dictionary))
	var duplicate_second: bool = bool(second.call("record_event", coord,
		added.get("event", {}) as Dictionary))
	_check("history_views_shared_event_is_consumed_once_per_view",
		accepted_second and duplicate_second
			and int((second_after[3] as Dictionary).get("sequence", 0)) == 4,
		"accepted=%s duplicate=%s events=%d" % [
			str(accepted_second), str(duplicate_second), second_after.size()])


## Legacy-save compatibility: an older fauna cursor may replay a full ordered
## t=0 plant journal when no checkpoint metadata exists. The remote plant's one
## journal records bites at t=10/t=20 before a later t=40 harvest.
func _test_fauna_historic_cross_chunk_grazing() -> void:
	await _prepare_clear_chunk()
	var source_chunk: Vector2i = _fixture_chunk
	var source_key: String = CoordsScript.chunk_key(source_chunk)
	var target_chunk: Vector2i = source_chunk + Vector2i(1, 0)
	if CoordsScript.chunk_key(target_chunk) < source_key:
		target_chunk = source_chunk + Vector2i(-1, 0)
	var target_active: bool = await _wait_active(target_chunk)
	_check("fauna_cross_chunk_fixture_target_active", target_active, str(target_chunk))
	if not target_active:
		return

	var source_origin: Vector2i = CoordsScript.chunk_to_world_origin(source_chunk)
	var target_origin: Vector2i = CoordsScript.chunk_to_world_origin(target_chunk)
	var direction: int = 1 if target_chunk.x > source_chunk.x else -1
	var source_edge_x: int = CoordsScript.CHUNK_SIZE - 1 if direction > 0 else 0
	var target_edge_x: int = 0 if direction > 0 else CoordsScript.CHUNK_SIZE - 1
	var streamer: Object = _controller.get("_streamer") as Object
	var baseline_cache: Dictionary = streamer.get("_ecology_baseline_cache") as Dictionary
	var source_baseline: Object = baseline_cache.get(source_key, null)
	if source_baseline == null:
		source_baseline = streamer.call("_cache_ecology_baseline", source_key, source_chunk)
	var target_key: String = CoordsScript.chunk_key(target_chunk)
	var target_baseline: Object = baseline_cache.get(target_key, null)
	if target_baseline == null:
		target_baseline = streamer.call("_cache_ecology_baseline", target_key, target_chunk)

	var source_tile: Vector2i = source_origin + Vector2i(source_edge_x, int(CoordsScript.CHUNK_SIZE / 2))
	var source: Object = _controller.call("debug_ecology_chunk", source_tile)
	var target_tile: Vector2i = target_origin + Vector2i(target_edge_x, int(CoordsScript.CHUNK_SIZE / 2))
	var target: Object = _controller.call("debug_ecology_chunk", target_tile)
	if source == null or target == null or source_baseline == null or target_baseline == null:
		_check("fauna_cross_chunk_fixture_records_resolved", false)
		return

	# This scenario intentionally exercises the pre-checkpoint save format.
	# New saves anchor first observation at the current time and must not replay
	# an invented t=0 history. Temporarily remove checkpoint metadata from the
	# entire 3x3 neighbourhood so this test covers only legacy journal replay.
	var saved_checkpoint_records: Dictionary = {}
	for checkpoint_dy in range(-1, 2):
		for checkpoint_dx in range(-1, 2):
			var history_source: Object = streamer.call(
				"_plant_history_source_for",
				source_chunk + Vector2i(checkpoint_dx, checkpoint_dy))
			if history_source == null:
				continue
			var history_key: String = CoordsScript.chunk_key(history_source.coord)
			saved_checkpoint_records[history_key] = {
				"data": history_source,
				"checkpoint": float(history_source.get("plant_history_checkpoint_time")),
			}
			history_source.set("plant_history_checkpoint_time", -1.0)

	var radius: int = FaunaTypesScript.activity_radius(FaunaTypesScript.HERBIVORE)
	var bite: float = FaunaTypesScript.bite_biomass(FaunaTypesScript.HERBIVORE)
	var best_idx: int = -1
	var best_distance: int = 999999
	var best_local: Vector2i = Vector2i.ZERO
	for idx in PlantEcologyScript.CELL_COUNT:
		var species: int = int(target_baseline.plant_type[idx])
		if species == PlantTypesScript.NONE:
			continue
		if int(target_baseline.corruption[idx]) != 0:
			continue
		if not FaunaTypesScript.terrain_habitable(
				FaunaTypesScript.HERBIVORE, int(target_baseline.tiles[idx])):
			continue
		var local := Vector2i(idx % CoordsScript.CHUNK_SIZE, int(idx / CoordsScript.CHUNK_SIZE))
		var dx: int = local.x + 1 if direction > 0 else CoordsScript.CHUNK_SIZE - local.x
		var dy: int = absi(local.y - int(CoordsScript.CHUNK_SIZE / 2))
		var distance: int = maxi(dx, dy)
		if distance > radius:
			continue
		var source_idx: int = local.y * CoordsScript.CHUNK_SIZE + source_edge_x
		if int(source_baseline.corruption[source_idx]) != 0 or not FaunaTypesScript.terrain_habitable(
				FaunaTypesScript.HERBIVORE, int(source_baseline.tiles[source_idx])):
			continue
		var at_ten: float = minf(PlantTypesScript.max_biomass(species),
			float(target_baseline.plant_biomass[idx])
				+ PlantTypesScript.regrow_rate(species) * 10.0)
		if at_ten + 0.0001 < bite * 2.0:
			continue
		if distance < best_distance:
			best_distance = distance
			best_idx = idx
			best_local = local
	if best_idx < 0:
		_check("fauna_cross_chunk_fixture_has_remote_food", false,
			"target=%s radius=%d" % [str(target_chunk), radius])
		return

	var food_tile: Vector2i = target_origin + best_local
	source_tile = source_origin + Vector2i(source_edge_x, best_local.y)
	var animal_tile: Vector2i = source_tile
	var species_id: int = int(target_baseline.plant_type[best_idx])
	var baseline_biomass: float = float(target_baseline.plant_biomass[best_idx])
	var maximum: float = PlantTypesScript.max_biomass(species_id)
	var future_biomass: float = 0.25
	var biomass_at_forty: float = minf(maximum,
		baseline_biomass + PlantTypesScript.regrow_rate(species_id) * 40.0)
	var harvest_amount: float = biomass_at_forty - future_biomass

	# Save only the live records this focused fixture changes. The test restores
	# them after its assertions so it cannot alter the player's running world.
	var saved_source_fauna: Array = (source.get("fauna_animals") as Array).duplicate(true)
	var saved_source_fauna_cursor: float = float(source.get("fauna_next_update"))
	var saved_source_events: Array = (source.get("plant_history_events") as Array).duplicate(true)
	var saved_source_sequence: int = int(source.get("plant_history_next_sequence"))
	var saved_source_dirty: bool = bool(source.get("ecology_dirty"))
	var saved_source_modified: bool = bool(source.get("modified"))
	var saved_target_types: PackedByteArray = (target.plant_type as PackedByteArray).duplicate()
	var saved_target_biomass: PackedFloat32Array = (target.plant_biomass as PackedFloat32Array).duplicate()
	var saved_target_flags: PackedByteArray = (target.plant_flags as PackedByteArray).duplicate()
	var saved_target_updated: PackedFloat32Array = (target.plant_updated as PackedFloat32Array).duplicate()
	var saved_target_corruption: PackedByteArray = (target.corruption as PackedByteArray).duplicate()
	var saved_target_cursor: float = float(target.get("plant_next_slice"))
	var saved_target_events: Array = (target.get("plant_history_events") as Array).duplicate(true)
	var saved_target_sequence: int = int(target.get("plant_history_next_sequence"))
	var saved_target_dirty: bool = bool(target.get("ecology_dirty"))
	var saved_target_modified: bool = bool(target.get("modified"))

	# The legacy origin is the generated t=0 baseline plus pending events.
	# Keep these clears unapplied so the compatibility view includes even events
	# at its start time; new checkpointed saves never use this t=0 path.
	(source.get("plant_history_events") as Array).clear()
	source.set("plant_history_next_sequence", 0)
	var source_events_added: int = 0
	for idx in PlantEcologyScript.CELL_COUNT:
		if int(source_baseline.plant_type[idx]) == PlantTypesScript.NONE:
			continue
		var local := Vector2i(idx % CoordsScript.CHUNK_SIZE, int(idx / CoordsScript.CHUNK_SIZE))
		if maxi(absi(local.x - source_edge_x), absi(local.y - best_local.y)) > radius:
			continue
		var cleared: Dictionary = source.call("record_plant_history_event", 0.0, idx,
			PlantEcologyScript.HISTORY_CLEAR, 0.0, false)
		if bool(cleared.get("ok", false)):
			source_events_added += 1

	# Give the target a known t=40 live projection, but retain the generated t=0
	# origin and timestamped clear/harvest operations as its sole history source.
	target.plant_type = (target_baseline.plant_type as PackedByteArray).duplicate()
	target.plant_biomass = (target_baseline.plant_biomass as PackedFloat32Array).duplicate()
	target.plant_flags = (target_baseline.plant_flags as PackedByteArray).duplicate()
	target.plant_updated = (target_baseline.plant_updated as PackedFloat32Array).duplicate()
	target.corruption = (target_baseline.corruption as PackedByteArray).duplicate()
	(target.get("plant_history_events") as Array).clear()
	target.set("plant_history_next_sequence", 0)
	var target_events_added: int = 0
	for idx in PlantEcologyScript.CELL_COUNT:
		if idx == best_idx or int(target_baseline.plant_type[idx]) == PlantTypesScript.NONE:
			continue
		var local := Vector2i(idx % CoordsScript.CHUNK_SIZE, int(idx / CoordsScript.CHUNK_SIZE))
		var dx: int = local.x + 1 if direction > 0 else CoordsScript.CHUNK_SIZE - local.x
		if maxi(dx, absi(local.y - best_local.y)) > radius:
			continue
		var cleared: Dictionary = target.call("record_plant_history_event", 0.0, idx,
			PlantEcologyScript.HISTORY_CLEAR, 0.0, false)
		if bool(cleared.get("ok", false)):
			target_events_added += 1
		target.plant_type[idx] = PlantTypesScript.NONE
		target.plant_biomass[idx] = 0.0
		target.plant_flags[idx] = 0
		target.plant_updated[idx] = 0.0
	target.plant_type[best_idx] = species_id
	target.plant_biomass[best_idx] = future_biomass
	target.plant_flags[best_idx] = PlantTypesScript.FLAG_ROOTS
	target.plant_updated[best_idx] = 40.0
	target.corruption[best_idx] = 0
	target.plant_next_slice = 40.0
	var harvest_record: Dictionary = target.call("record_plant_history_event", 40.0, best_idx,
		PlantEcologyScript.HISTORY_HARVEST, harvest_amount, true)

	source.call("fauna_clear")
	source.set("fauna_next_update", 0.0)
	var animal_id: String = _id_for(animal_tile, 97)
	var placed: bool = bool(_controller.call("debug_set_animal", animal_tile, animal_id,
		FaunaTypesScript.HERBIVORE, FaunaTypesScript.SEX_FEMALE, 1000.0, 0.0, 1.0))
	var animal: Dictionary = _find_animal_in_chunk(source, animal_id)
	if not animal.is_empty():
		animal["updated"] = 0.0

	var history_view: Object = streamer.call("_prepare_fauna_history", source, 0.0)
	if history_view != null:
		history_view.call("begin_tick", FaunaEcologyScript.MAX_SLICES_PER_TICK + 2)
	var historical_food: Dictionary = streamer.call(
		"_fauna_plant_at_at_time", food_tile, 10.0, source)
	_check("fauna_cross_chunk_history_reads_remote_pre_harvest_food",
		placed and bool(harvest_record.get("ok", false))
			and int(historical_food.get("species", PlantTypesScript.NONE)) == species_id
			and float(historical_food.get("biomass", 0.0)) >= bite * 2.0,
		"food=%s live_biomass=%.3f clears=%d/%d" % [
			str(historical_food), future_biomass, source_events_added, target_events_added])

	var stats: Dictionary = streamer.call("_empty_fauna_stats", 1)
	streamer.call("_tick_fauna_chunk", source, 20.0, stats)
	var graze_events: Array = []
	for event_v in (target.get("plant_history_events") as Array):
		var event: Dictionary = event_v as Dictionary
		if int(event.get("kind", 0)) == PlantEcologyScript.HISTORY_GRAZE:
			graze_events.append(event)
	_check("fauna_cross_chunk_records_two_remote_historical_bites",
		int(stats.get("fed", 0)) == 2 and graze_events.size() == 2
			and absf(float((graze_events[0] as Dictionary).get("time", -1.0)) - 10.0) < 0.001
			and absf(float((graze_events[1] as Dictionary).get("time", -1.0)) - 20.0) < 0.001,
		"fed=%d journal=%s" % [int(stats.get("fed", 0)), str(graze_events)])
	_check("fauna_cross_chunk_keeps_future_live_projection_until_rebase",
		absf(float(target.plant_biomass[best_idx]) - future_biomass) < 0.001
			and graze_events.size() == 2
			and not bool((graze_events[0] as Dictionary).get("projection_applied", true))
			and not bool((graze_events[1] as Dictionary).get("projection_applied", true)),
		"live=%.3f future=%.3f" % [float(target.plant_biomass[best_idx]), future_biomass])

	var chronological: Object = ChunkDataScript.new(target_chunk)
	chronological.plant_type = (target_baseline.plant_type as PackedByteArray).duplicate()
	chronological.plant_biomass = (target_baseline.plant_biomass as PackedFloat32Array).duplicate()
	chronological.plant_flags = (target_baseline.plant_flags as PackedByteArray).duplicate()
	chronological.plant_updated = (target_baseline.plant_updated as PackedFloat32Array).duplicate()
	chronological.corruption = (target_baseline.corruption as PackedByteArray).duplicate()
	PlantEcologyScript.catch_up_cell(chronological, best_idx, 10.0)
	PlantEcologyScript.apply_history_event(chronological, {
		"time": 10.0, "sequence": 1, "cell": best_idx,
		"kind": PlantEcologyScript.HISTORY_GRAZE, "amount": bite,
	})
	PlantEcologyScript.catch_up_cell(chronological, best_idx, 20.0)
	PlantEcologyScript.apply_history_event(chronological, {
		"time": 20.0, "sequence": 2, "cell": best_idx,
		"kind": PlantEcologyScript.HISTORY_GRAZE, "amount": bite,
	})
	PlantEcologyScript.catch_up_cell(chronological, best_idx, 40.0)
	PlantEcologyScript.apply_history_event(chronological, {
		"time": 40.0, "sequence": 3, "cell": best_idx,
		"kind": PlantEcologyScript.HISTORY_HARVEST, "amount": harvest_amount,
	})
	var rebase_stats: Dictionary = {
		"chunks": 0,
		"grown": 0,
		"spreads": 0,
		"slices": 0,
		"backlog": 0,
		"initialized": 0,
		"history_slices": 0,
		"history_view_created": 0,
		"history_budget_deferred": 0,
		"history_rebased": 0,
	}
	streamer.call("_tick_ecology_chunk", target, 40.0, rebase_stats, 2)
	_check("fauna_cross_chunk_rebase_matches_continuous_chronology",
		not bool(target.call("has_unapplied_plant_history_events"))
			and int(rebase_stats.get("history_rebased", 0)) == 1
			and absf(float(target.plant_biomass[best_idx])
				- float(chronological.plant_biomass[best_idx])) < 0.01
			and int(target.plant_type[best_idx]) == int(chronological.plant_type[best_idx])
			and absf(float(target.plant_updated[best_idx])
				- float(chronological.plant_updated[best_idx])) < 0.01,
		"stats=%s replayed=%.3f chronological=%.3f" % [
			str(rebase_stats), float(target.plant_biomass[best_idx]),
			float(chronological.plant_biomass[best_idx])])

	# The plant owner has exactly one authoritative stock. Its replayed result
	# includes both historical fauna bites and the later player harvest.
	var target_record: Dictionary = target.call("serialize_ecology")
	var decoded_target: Object = ChunkDataScript.new(target_chunk)
	var decoded_ok: bool = bool(decoded_target.call(
		"deserialize_ecology", target_record, false, 40.0, 0, false, target_chunk))
	_check("fauna_cross_chunk_journal_roundtrips_one_owner_stock",
		decoded_ok and not bool(decoded_target.call("has_unapplied_plant_history_events"))
			and (decoded_target.get("plant_history_events") as Array).size()
				== (target.get("plant_history_events") as Array).size(),
		"decoded=%s events=%d/%d" % [
			str(decoded_ok), (decoded_target.get("plant_history_events") as Array).size(),
			(target.get("plant_history_events") as Array).size()])

	# Restore all touched state and discard synthetic history views.
	source.set("fauna_animals", saved_source_fauna)
	source.set("fauna_next_update", saved_source_fauna_cursor)
	var source_event_array: Array = source.get("plant_history_events") as Array
	source_event_array.clear()
	for event_v in saved_source_events:
		source_event_array.append((event_v as Dictionary).duplicate(true))
	source.set("plant_history_next_sequence", saved_source_sequence)
	source.set("ecology_dirty", saved_source_dirty)
	source.set("modified", saved_source_modified)
	target.plant_type = saved_target_types
	target.plant_biomass = saved_target_biomass
	target.plant_flags = saved_target_flags
	target.plant_updated = saved_target_updated
	target.corruption = saved_target_corruption
	target.plant_next_slice = saved_target_cursor
	var target_events: Array = target.get("plant_history_events") as Array
	target_events.clear()
	for event_v in saved_target_events:
		target_events.append((event_v as Dictionary).duplicate(true))
	target.set("plant_history_next_sequence", saved_target_sequence)
	target.set("ecology_dirty", saved_target_dirty)
	target.set("modified", saved_target_modified)
	for checkpoint_record_v in saved_checkpoint_records.values():
		var checkpoint_record: Dictionary = checkpoint_record_v as Dictionary
		var checkpoint_data: Object = checkpoint_record.get("data", null) as Object
		if checkpoint_data != null:
			checkpoint_data.set(
				"plant_history_checkpoint_time",
				float(checkpoint_record.get("checkpoint", -1.0)))
	(streamer.get("_fauna_history_by_chunk") as Dictionary).clear()
	(streamer.get("_ecology_history_by_chunk") as Dictionary).clear()
	if streamer.has_method("refresh_fauna_tile"):
		streamer.call("refresh_fauna_tile", animal_tile)
	if streamer.has_method("refresh_plant_tile"):
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				streamer.call("refresh_plant_tile", food_tile + Vector2i(dx, dy))


# --------------------------------------------------------------------------
# Lossless, paged plant-history save archive
# --------------------------------------------------------------------------

func _test_plant_history_archive_pages() -> void:
	await _prepare_clear_chunk()
	var tile: Vector2i = _fixture_center()
	var data: Object = _controller.call("debug_ecology_chunk", tile)
	if data == null:
		_check("history_archive_chunk_resolved", false)
		return
	var local: Vector2i = CoordsScript.world_to_local_tile(tile)
	var cell: int = local.y * CoordsScript.CHUNK_SIZE + local.x
	var now: float = float(_controller.call("simulation_time"))
	const EVENT_COUNT: int = 8193
	for _i in EVENT_COUNT:
		var recorded: Dictionary = data.call("record_plant_history_event", now, cell,
			PlantEcologyScript.HISTORY_CLEAR, 0.0, true)
		if not bool(recorded.get("ok", false)):
			_check("history_archive_fixture_records_all_events", false, str(recorded))
			return
	_check("history_archive_fixture_records_all_events",
		(data.get("plant_history_events") as Array).size() == EVENT_COUNT,
		"pending=%d expected=%d" % [
			(data.get("plant_history_events") as Array).size(), EVENT_COUNT])

	var saved: bool = bool(_controller.call("save_slot", SLOT_MAIN))
	_check("history_archive_save_succeeds", saved, str(_controller.call("last_save_error")))
	if not saved:
		return
	var root: Dictionary = _read_slot_root(SLOT_MAIN)
	var archive_manifest: Dictionary = root.get("plant_history_archive_manifest", {}) as Dictionary
	var archive_chunks: Dictionary = archive_manifest.get("chunks", {}) as Dictionary
	var saved_ecology: Dictionary = {}
	for row_v in (root.get("modified_chunks", []) as Array):
		var row: Dictionary = row_v as Dictionary
		var coord_v: Variant = ChunkDataScript.coord_from_record(row)
		if coord_v is Vector2i and (coord_v as Vector2i) == data.coord:
			saved_ecology = row.get("ecology", {}) as Dictionary
			break
	var chunk_manifest: Dictionary = archive_chunks.get(str(data.key), {}) as Dictionary
	var page_descriptors: Array = chunk_manifest.get("pages", []) as Array
	var saved_event_count: int = int(chunk_manifest.get("count", -1))
	var save_probe: Object = WorldSaveScript.new(SLOT_MAIN)
	var validation: Dictionary = save_probe.call(
		"_read_plant_history_archive_manifest_v3", archive_manifest, float(root.get("world_time", -1.0)))
	_check("history_archive_pagewise_validation",
		bool(validation.get("ok", false))
			and int(validation.get("chunk_count", -1)) == archive_chunks.size()
			and not validation.has("records"),
		"ok=%s chunks=%s materialized=%s" % [
			str(validation.get("ok", false)), str(validation.get("chunk_count", -1)),
			str(validation.has("records"))])
	_check("history_archive_root_marker",
		int(root.get("plant_history_archive_version", -1)) == 3
			and int(archive_manifest.get("version", -1)) == 3
			and chunk_manifest.has("count") and saved_event_count >= EVENT_COUNT,
		"version=%s manifest=%s chunk=%s" % [
			str(root.get("plant_history_archive_version")), str(archive_manifest.keys()),
			str(chunk_manifest.keys())])
	_check("history_archive_pages_cross_bound",
		page_descriptors.size() == 2 and saved_event_count >= EVENT_COUNT,
		"pages=%d events=%s" % [page_descriptors.size(), str(saved_event_count)])
	var page_files_exist: bool = page_descriptors.size() == 2
	for page_v in page_descriptors:
		if not (page_v is Dictionary):
			page_files_exist = false
			continue
		page_files_exist = page_files_exist and FileAccess.file_exists(
			"user://saves/%s/%s" % [SLOT_MAIN, str((page_v as Dictionary).get("file", ""))])
	_check("history_archive_sidecar_exists", page_files_exist, str(page_descriptors))
	_check("history_archive_json_uses_page_manifest",
		not saved_ecology.has("plant_history_events")
			and int(saved_ecology.get("plant_history_event_count", -1)) == saved_event_count
			and int(saved_ecology.get("plant_history_next_sequence", -1)) == saved_event_count,
		"fields=%s count=%s sequence=%s" % [
			str(saved_ecology.keys()), str(saved_ecology.get("plant_history_event_count", -1)),
			str(saved_ecology.get("plant_history_next_sequence", -1))])

	var loaded: Dictionary = _controller.call("load_slot", SLOT_MAIN)
	await _wait_frames(3)
	await _wait_active(_fixture_chunk)
	var restored: Object = _controller.call("debug_ecology_chunk", tile)
	_check("history_archive_load_succeeds",
		bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	var restored_events: Array = [] if restored == null else restored.get("plant_history_events") as Array
	var restored_source: Object = null if restored == null else restored.get("_plant_history_archive_source") as Object
	var restored_key: String = "" if restored == null else str(restored.get("_plant_history_archive_key"))
	var first_event: Dictionary = {} if restored_source == null else restored_source.call(
		"event_at", restored_key, 0, float(restored.get("plant_history_checkpoint_time"))) as Dictionary
	var last_event: Dictionary = {} if restored_source == null else restored_source.call(
		"event_at", restored_key, EVENT_COUNT - 1,
		float(restored.get("plant_history_checkpoint_time"))) as Dictionary
	_check("history_archive_load_is_page_backed",
		restored != null and restored_events.is_empty()
			and restored_source != null
			and int(restored_source.call("event_count", restored_key)) == saved_event_count
			and int(restored.get("plant_history_next_sequence")) == saved_event_count,
		"resident_events=%d archive_count=%d next=%s" % [
			restored_events.size(),
			0 if restored_source == null else int(restored_source.call("event_count", restored_key)),
			str(restored.get("plant_history_next_sequence")) if restored != null else "null"])
	_check("history_archive_lazy_page_reads_preserve_sequence",
		int(first_event.get("sequence", -1)) == 1
			and int(last_event.get("sequence", -1)) == EVENT_COUNT
			and int(restored_source.call("cached_page_count")) <= 8,
		"first=%s last=%s cached=%s" % [
			str(first_event.get("sequence", -1)), str(last_event.get("sequence", -1)),
			str(restored_source.call("cached_page_count")) if restored_source != null else "null"])

	if restored != null:
		var replay_origin: Object = GeneratorScript.generate(restored.coord, CoordsScript.SEED)
		replay_origin.call("set_plant_history_event_source", restored)
		var replay_view: Object = PlantHistoryViewScript.new(CoordsScript.SEED)
		replay_view.call("add_chunk", replay_origin, 0.0, true)
		var replayed: bool = bool(replay_view.call("apply_events_to", restored.coord, now))
		var replay_cursors: Dictionary = replay_view.get("_archive_cursor_by_chunk") as Dictionary
		var replay_key: String = str(restored.coord.x) + "," + str(restored.coord.y)
		_check("history_archive_t0_first_observation_replays_every_page",
			replayed and int(replay_cursors.get(replay_key, -1)) == EVENT_COUNT,
			"replayed=%s cursor=%s" % [
				str(replayed), str(replay_cursors.get(replay_key, -1))])

	# A subsequent live mutation is kept in the pending journal and merged with
	# the archived stream on the next atomic save, without flattening old pages.
	if restored != null:
		var append_result: Dictionary = restored.call("record_plant_history_event",
			now, cell, PlantEcologyScript.HISTORY_CLEAR, 0.0, true)
		_check("history_archive_new_event_stays_pending",
			bool(append_result.get("ok", false))
				and (restored.get("plant_history_events") as Array).size() == 1
				and int(restored.get("plant_history_next_sequence")) == EVENT_COUNT + 1,
			str(append_result))
		var resaved: bool = bool(_controller.call("save_slot", SLOT_MAIN))
		_check("history_archive_stream_merge_save_succeeds",
			resaved, str(_controller.call("last_save_error")))
		if resaved:
			var merged_root: Dictionary = _read_slot_root(SLOT_MAIN)
			var merged_manifest: Dictionary = merged_root.get(
				"plant_history_archive_manifest", {}) as Dictionary
			var merged_chunks: Dictionary = merged_manifest.get("chunks", {}) as Dictionary
			var merged_entry: Dictionary = merged_chunks.get(restored_key, {}) as Dictionary
			var merged_count: int = int(merged_entry.get("count", -1))
			var merged_source: Object = restored.get("_plant_history_archive_source") as Object
			var merged_last: Dictionary = merged_source.call(
				"event_at", restored_key, merged_count - 1,
				float(restored.get("plant_history_checkpoint_time"))) as Dictionary
			_check("history_archive_stream_merge_is_chronological",
				merged_count == EVENT_COUNT + 1
					and int(merged_last.get("sequence", -1)) == EVENT_COUNT + 1
					and (restored.get("plant_history_events") as Array).is_empty(),
				"count=%s last_sequence=%s pending=%d" % [
					str(merged_count), str(merged_last.get("sequence", -1)),
					(restored.get("plant_history_events") as Array).size()])

	_test_history_archive_cache_bound()


func _test_history_archive_cache_bound() -> void:
	var cache_slot: String = "fauna_history_cache"
	var cache_save: Object = WorldSaveScript.new(cache_slot)
	DirAccess.make_dir_recursive_absolute(str(cache_save.call("slot_dir")))
	var manifest: Dictionary = {"version": 3, "chunks": {}}
	var chunks: Dictionary = manifest["chunks"] as Dictionary
	var written: Array[String] = []
	var generation: int = Time.get_ticks_usec()
	for i in 9:
		var key: String = "cache_%d" % i
		var file_name: String = "plant_history_cache_%d_%d.bin" % [generation, i]
		var event: Dictionary = {
			"time": float(i), "sequence": 1, "cell": 0,
			"kind": PlantEcologyScript.HISTORY_CLEAR, "amount": 0.0,
			"projection_applied": true,
		}
		var page: Array = [event]
		var write_result: Dictionary = cache_save.call(
			"_write_plant_history_page", file_name, page)
		if not bool(write_result.get("ok", false)):
			_check("history_archive_cache_fixture_write", false, str(write_result))
			return
		written.append(file_name)
		chunks[key] = {"count": 1, "pages": [{"file": file_name, "count": 1}]}
	var cache_source: Object = PlantHistoryArchiveSourceScript.new(str(cache_save.call("slot_dir")))
	var configured: bool = bool(cache_source.call("configure", str(cache_save.call("slot_dir")), manifest))
	_check("history_archive_cache_fixture_configured", configured)
	if configured:
		for i in 9:
			var event: Dictionary = cache_source.call("event_at", "cache_%d" % i, 0) as Dictionary
			if int(event.get("sequence", -1)) != 1:
				_check("history_archive_cache_fixture_read_%d" % i, false, str(event))
		_check("history_archive_shared_page_cache_is_bounded",
			int(cache_source.call("cached_page_count")) == 8
				and not bool(cache_source.call("is_page_cached", written[0])),
			"cached=%s first_page_retained=%s" % [
				str(cache_source.call("cached_page_count")),
				str(bool(cache_source.call("is_page_cached", written[0])))])
		var first_again: Dictionary = cache_source.call("event_at", "cache_0", 0) as Dictionary
		_check("history_archive_evicted_page_reloads",
			int(first_again.get("sequence", -1)) == 1
				and int(cache_source.call("cached_page_count")) == 8,
			str(first_again))
	for file_name in written:
		DirAccess.remove_absolute("%s/%s" % [str(cache_save.call("slot_dir")), file_name])

# --------------------------------------------------------------------------
# 4. paired breeding through a real cycle
# --------------------------------------------------------------------------

func _test_breeding_cycle() -> void:
	await _prepare_clear_chunk()
	var origin: Vector2i = _fixture_center()
	var male_tile: Vector2i = origin + Vector2i(-1, 0)
	var female_tile: Vector2i = origin
	_seed_food_patch(origin, 5, 22.0)
	var male_id: String = _id_for(male_tile, 11)
	var female_id: String = _id_for(female_tile, 12)
	_controller.call("debug_set_animal", male_tile, male_id, FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_MALE, 1000.0, 0.0, 1.0)
	_controller.call("debug_set_animal", female_tile, female_id, FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_FEMALE, 1000.0, 0.0, 1.0)
	await _wait_frames(2)
	var before_ids: Array = _population_ids(_fixture_chunk)
	var paired: Dictionary = _controller.call("debug_advance_fauna_chunk", FaunaEcologyScript.SLICE_SECONDS, origin)
	_check("breeding_pairs_male_and_female",
		int((paired.get("stats", {}) as Dictionary).get("paired", 0)) >= 1,
		"paired=%d" % int((paired.get("stats", {}) as Dictionary).get("paired", 0)))
	var male: Dictionary = _controller.call("fauna_info", male_tile)
	var female: Dictionary = _controller.call("fauna_info", female_tile)
	_check("breeding_partners_are_mutual",
		bool(male.get("present", false)) and bool(female.get("present", false))
		and int(male.get("phase", 0)) == FaunaTypesScript.PHASE_BREEDING
		and int(female.get("phase", 0)) == FaunaTypesScript.PHASE_BREEDING
		and str(male.get("partner", "")) == female_id
		and str(female.get("partner", "")) == male_id,
		"%s <-> %s" % [str(male.get("partner", "")), str(female.get("partner", ""))])

	# A cycle is a real elapsed period, not a timer: nothing may be born early.
	var early: Dictionary = _controller.call("debug_advance_fauna_chunk",
		FaunaTypesScript.gestation(FaunaTypesScript.HERBIVORE) * 0.5, origin)
	_check("breeding_no_birth_before_cycle",
		int((early.get("stats", {}) as Dictionary).get("born", 0)) == 0
		and _population_ids(_fixture_chunk).size() == before_ids.size(),
		"ids=%d" % _population_ids(_fixture_chunk).size())

	# Keep them fed through the cycle: a breeding pair still has to eat.
	var born: int = 0
	for i in 30:
		_seed_food_patch(origin, 5, 22.0)
		var step: Dictionary = _controller.call("debug_advance_fauna_chunk", FaunaEcologyScript.SLICE_SECONDS, origin)
		var local_born: int = int((step.get("stats", {}) as Dictionary).get("born", 0))
		born += local_born
		if _population_ids(_fixture_chunk).size() > before_ids.size():
			break
	await _wait_frames(2)
	var after_ids: Array = _population_ids(_fixture_chunk)
	_check("breeding_produces_offspring",
		after_ids.size() == before_ids.size() + 1, "ids=%d before=%d born=%d" % [
			after_ids.size(), before_ids.size(), born])
	_check("offspring_has_independent_id",
		after_ids.size() == before_ids.size() + 1
		and _contains(after_ids, male_id)
		and _contains(after_ids, female_id)
		and not _has_duplicate_ids(after_ids),
		"ids=%d before=%d" % [after_ids.size(), before_ids.size()])
	var newborn_id: String = _newborn_id(before_ids, after_ids)
	var newborn: Dictionary = FaunaEcologyScript.parse_id(newborn_id)
	_check("offspring_id_is_birth_time_stable", bool(newborn.get("ok", false))
		and int(newborn.get("birth_ms", 0)) > 0,
		newborn_id)
	# Both parents are on cooldown, so a second cycle cannot start immediately.
	var cooldown_step: Dictionary = _controller.call("debug_advance_fauna_chunk",
		FaunaEcologyScript.SLICE_SECONDS, origin)
	_check("breeding_cooldown_blocks_repeat",
		int((cooldown_step.get("stats", {}) as Dictionary).get("paired", 0)) == 0,
		"paired=%d" % int((cooldown_step.get("stats", {}) as Dictionary).get("paired", 0)))


# --------------------------------------------------------------------------
# 5. starvation: breeding stops, condition falls, the animal dies
# --------------------------------------------------------------------------

func _test_starvation_and_death() -> void:
	await _prepare_clear_chunk()
	var tile: Vector2i = _fixture_center()
	# The animal must have no historical food in reach. Clearing only the live
	# biomass arrays is insufficient: a lagged fauna pass may reconstruct the
	# deterministic t=0 plant baseline, so journal the fixture's clear operation.
	_record_historical_clear_area(tile, 9)
	var id: String = _id_for(tile, 21)
	await _wait_frames(2)
	var placed: bool = bool(_controller.call("debug_set_animal", tile, id, FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_FEMALE, 1000.0, 60.0, 1.0))
	_check("starvation_fixture_placed", placed and _local_count(tile) == 1,
		"local=%d" % _local_count(tile))
	var starvation_chunk: Object = _controller.call("debug_ecology_chunk", tile)
	var fauna_cursor_before: float = float(starvation_chunk.get("fauna_next_update"))
	var hunger_before: float = float((_controller.call("fauna_info", tile) as Dictionary).get("hunger", -1.0))
	var starved: Dictionary = _controller.call("debug_advance_fauna_chunk", FaunaEcologyScript.SLICE_SECONDS * 3.0, tile)
	var starved_stats: Dictionary = starved.get("stats", {}) as Dictionary
	var fauna_cursor_after: float = float(starvation_chunk.get("fauna_next_update"))
	_check("fauna_debug_driver_advances_each_elapsed_slice",
		int(starved_stats.get("simulation_passes", 0)) == 3
			and fauna_cursor_after >= fauna_cursor_before + FaunaEcologyScript.SLICE_SECONDS * 3.0 - 0.001,
		"passes=%s cursor=%.3f->%.3f" % [
			str(starved_stats.get("simulation_passes", -1)),
			fauna_cursor_before, fauna_cursor_after])
	# Read by stable identity: the animal may legitimately wander off the exact
	# fixture tile, and hunger must be checked on the same individual.
	var hunger_after: float = float((_controller.call("fauna_lookup", id) as Dictionary).get("hunger", -1.0))
	_check("starvation_hunger_rises", hunger_after > hunger_before,
		"%.1f -> %.1f" % [hunger_before, hunger_after])
	_check("starvation_stops_breeding",
		int((starved.get("stats", {}) as Dictionary).get("paired", 0)) == 0,
		"hunger=%.1f breed_max=%.1f" % [hunger_after,
			FaunaTypesScript.hunger_breed_max(FaunaTypesScript.HERBIVORE)])

	# A breeding pair whose food disappears must abort, not complete the cycle.
	await _prepare_clear_chunk()
	var male_tile: Vector2i = tile + Vector2i(-1, 0)
	_seed_food_patch(tile, 4, 22.0)
	_controller.call("debug_set_animal", male_tile, _id_for(male_tile, 31),
		FaunaTypesScript.HERBIVORE, FaunaTypesScript.SEX_MALE, 1000.0, 0.0, 1.0)
	_controller.call("debug_set_animal", tile, _id_for(tile, 32),
		FaunaTypesScript.HERBIVORE, FaunaTypesScript.SEX_FEMALE, 1000.0, 0.0, 1.0)
	await _wait_frames(2)
	var pair_male: String = _id_for(male_tile, 31)
	var pair_female: String = _id_for(tile, 32)
	_controller.call("debug_advance_fauna_chunk", FaunaEcologyScript.SLICE_SECONDS, tile)
	var aborted: bool = false
	var phase_seen: String = ""
	for i in 12:
		_controller.call("debug_strip_plants", _fixture_min, _fixture_max)
		# Record the actual removal at this slice time so the historical provider
		# does not reconstruct the t=0 baseline food during a later fauna backlog.
		_record_historical_clear_area(tile, 9)
		_controller.call("debug_advance_fauna_chunk", FaunaEcologyScript.SLICE_SECONDS, tile)
		var m: Dictionary = _controller.call("fauna_lookup", pair_male)
		var f: Dictionary = _controller.call("fauna_lookup", pair_female)
		phase_seen = "%d/%d" % [int(m.get("phase", -1)), int(f.get("phase", -1))]
		if not m.is_empty() and not f.is_empty() \
				and int(m.get("phase", 1)) == FaunaTypesScript.PHASE_IDLE \
				and int(f.get("phase", 1)) == FaunaTypesScript.PHASE_IDLE:
			aborted = true
			break
	_check("breeding_aborts_without_food", aborted, "phases=%s" % phase_seen)
	_check("breeding_abort_does_not_create_offspring", _local_count(tile) == 2,
		"local=%d" % _local_count(tile))

	# Long-term starvation ends in death, and the population does not refill.
	await _prepare_clear_chunk()
	_controller.call("debug_strip_plants", _fixture_min, _fixture_max)
	# A starving animal can wander several tiles before death. The clear events
	# keep the historical food view empty throughout its reachable search area.
	_record_historical_clear_area(tile, 11)
	var death_id: String = _id_for(tile, 41)
	_controller.call("debug_set_animal", tile, death_id, FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_MALE, 1000.0, 95.0, 0.2)
	await _wait_frames(2)
	var died: int = 0
	var target_removed: bool = false
	for i in 40:
		var step: Dictionary = _controller.call("debug_advance_fauna_chunk", FaunaEcologyScript.SLICE_SECONDS, tile)
		died += int((step.get("stats", {}) as Dictionary).get("died", 0))
		# Other baseline animals can die first; this regression follows the
		# specific starving individual rather than stopping on an unrelated death.
		if (_controller.call("fauna_lookup", death_id) as Dictionary).is_empty():
			target_removed = true
			break
	_check("starvation_ends_in_death", died >= 1 and target_removed,
		"died=%d target_removed=%s" % [died, str(target_removed)])
	var death_lookup: Dictionary = _controller.call("fauna_lookup", death_id)
	_check("death_removes_the_individual", death_lookup.is_empty(),
		"id=%s remaining=%s" % [death_id, str(death_lookup)])
	# Simulating again must not recreate this stable identity. Other legitimate
	# individuals can enter the same chunk, so chunk population is not the oracle.
	for i in 5:
		_controller.call("debug_advance_fauna_chunk", FaunaEcologyScript.SLICE_SECONDS, tile)
	var death_chunk: Object = _controller.call("debug_ecology_chunk", tile)
	_check("dead_population_does_not_refill",
		_controller.call("fauna_lookup", death_id).is_empty()
		and death_chunk != null and bool(death_chunk.call("fauna_simulated")),
		"id=%s simulated=%s" % [death_id, str(death_chunk.call("fauna_simulated") if death_chunk != null else false)])


# --------------------------------------------------------------------------
# 6. corrupted ground
# --------------------------------------------------------------------------

func _test_corruption_limits() -> void:
	await _prepare_clear_chunk()
	# No baseline animal may ever spawn on corrupted ground.
	var generated: Object = GeneratorScript.generate(_fixture_chunk)
	for idx in 40:
		generated.corruption[idx] = 1
	var spawned: int = FaunaEcologyScript.baseline_animals(generated, CoordsScript.SEED)
	var on_corrupt: int = 0
	for animal_v in (generated.get("fauna_animals") as Array):
		var pos: Array = (animal_v as Dictionary).get("pos", [])
		var local: Vector2i = CoordsScript.world_to_local_tile(Vector2i(int(pos[0]), int(pos[1])))
		if int(generated.corruption[local.y * CoordsScript.CHUNK_SIZE + local.x]) != 0:
			on_corrupt += 1
	_check("baseline_never_spawns_on_corruption", spawned > 0 and on_corrupt == 0,
		"spawned=%d on_corrupt=%d" % [spawned, on_corrupt])

	# An animal standing on corrupted ground cannot feed there, even if a plant
	# record survived (the plant channel would normally have been cleared).
	var tile: Vector2i = _fixture_center()
	_controller.call("debug_set_plant", tile, PlantTypesScript.WILD, 20.0, true)
	_controller.call("corrupt_tile", tile, 0)
	await _wait_frames(2)
	var corrupt_grazed: bool = FaunaEcologyScript._graze(
		_controller.call("debug_ecology_chunk", tile), tile, FaunaTypesScript.HERBIVORE, 10.0, {})
	_check("graze_refuses_corrupted_cell", not corrupt_grazed, "graze returned false")
	_check("corruption_clears_plant_food", _plant_biomass(tile) <= 0.0,
		"biomass=%.2f" % _plant_biomass(tile))


# --------------------------------------------------------------------------
# 6b. movement obeys the shared Walkability/ColonyState building rule
# --------------------------------------------------------------------------

## Retrieve the generator-owned t=0 plant snapshot for a chunk. Tests that
## edit the live arrays must also update the temporal journal; otherwise fauna
## history correctly reconstructs the deterministic baseline and ignores the
## test's unjournaled edits.
func _plant_baseline_for_chunk(data: Object) -> Object:
	var streamer: Object = _controller.get("_streamer") as Object
	var key: String = CoordsScript.chunk_key(data.coord)
	var cache: Dictionary = streamer.get("_ecology_baseline_cache") as Dictionary
	var baseline: Object = cache.get(key, null)
	if baseline == null:
		baseline = streamer.call("_cache_ecology_baseline", key, data.coord)
	return baseline


## Retain only selected cells from the deterministic baseline and write explicit
## clear events at the fixture's simulated time for every other baseline plant.
## Isolated rule tests pass the aligned world time; historical chronology tests
## keep the default t=0. This keeps the fixture honest for the history-aware
## fauna reader without introducing a second plant stock.
## Keep exactly one food tile in the whole 3x3 fauna neighbourhood. Ambient
## baseline plants in unloaded neighbours are a legitimate food source in the
## real world, but a border-crossing assertion must not depend on which distant
## chunk happens to have a closer bush.
func _seed_fauna_food_island(center_tile: Vector2i, keep_tile: Vector2i,
		at_time: float) -> bool:
	var center_chunk: Vector2i = CoordsScript.world_to_chunk(center_tile)
	var seeded: bool = false
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var coord: Vector2i = center_chunk + Vector2i(dx, dy)
			if not await _wait_active(coord):
				continue
			var sample: Vector2i = CoordsScript.chunk_to_world_origin(coord) \
				+ Vector2i(16, 16)
			var data: Object = _controller.call("debug_ecology_chunk", sample)
			if data == null:
				continue
			var keep: Array = []
			if CoordsScript.world_to_chunk(keep_tile) == coord:
				keep.append(keep_tile)
			if _seed_history_fixture_plants(data, keep, at_time):
				seeded = true
	return seeded and CoordsScript.world_to_chunk(keep_tile) != center_chunk


func _find_food_near(data: Object, tile: Vector2i) -> bool:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var probe: Vector2i = tile + Vector2i(dx, dy)
			if CoordsScript.world_to_chunk(probe) != data.coord:
				continue
			var local: Vector2i = CoordsScript.world_to_local_tile(probe)
			var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
			if int(data.plant_type[idx]) != PlantTypesScript.NONE \
					and float(data.plant_biomass[idx]) >= 1.0:
				return true
	return false


func _count_plant_grazes(data: Object) -> int:
	var count: int = 0
	for event_v in (data.get("plant_history_events") as Array):
		var event: Dictionary = event_v as Dictionary
		if int(event.get("kind", 0)) == PlantEcologyScript.HISTORY_GRAZE:
			count += 1
	return count


func _seed_history_fixture_plants(data: Object, keep_tiles: Array,
		at_time: float = 0.0) -> bool:
	var baseline: Object = _plant_baseline_for_chunk(data)
	var seed_time: float = maxf(0.0, at_time)
	if baseline == null:
		return false
	var keep: Dictionary = {}
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	for tile_v in keep_tiles:
		if not (tile_v is Vector2i):
			return false
		var tile: Vector2i = tile_v as Vector2i
		var local: Vector2i = CoordsScript.world_to_local_tile(tile)
		var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
		if idx < 0 or idx >= PlantEcologyScript.CELL_COUNT \
				or int(baseline.plant_type[idx]) == PlantTypesScript.NONE \
				or int(data.corruption[idx]) != 0:
			return false
		keep[idx] = true
	_reset_fixture_history_archive(data)
	(data.get("plant_history_events") as Array).clear()
	data.set("plant_history_next_sequence", 0)
	data.set("plant_history_checkpoint_time", -1.0)
	for idx in PlantEcologyScript.CELL_COUNT:
		data.plant_type[idx] = PlantTypesScript.NONE
		data.plant_biomass[idx] = 0.0
		data.plant_flags[idx] = 0
		data.plant_updated[idx] = 0.0
		if int(baseline.plant_type[idx]) == PlantTypesScript.NONE:
			continue
		if keep.has(idx):
			data.plant_type[idx] = int(baseline.plant_type[idx])
			data.plant_biomass[idx] = float(baseline.plant_biomass[idx])
			data.plant_flags[idx] = int(baseline.plant_flags[idx])
			data.plant_updated[idx] = 0.0
		else:
			var clear: Dictionary = data.call("record_plant_history_event", seed_time,
				idx, PlantEcologyScript.HISTORY_CLEAR, 0.0, true)
			if not bool(clear.get("ok", false)):
				return false
	data.plant_next_slice = seed_time
	data.set("ecology_dirty", true)
	data.set("modified", true)
	var streamer: Object = _controller.get("_streamer") as Object
	# A fauna owner's 3x3 replay view contains neighbouring plant-owner chunks.
	# Invalidate every cached view, not only the mutated chunk's own key, so a
	# source fauna chunk cannot retain an old snapshot of a newly seeded target.
	(streamer.get("_ecology_history_by_chunk") as Dictionary).clear()
	(streamer.get("_fauna_history_by_chunk") as Dictionary).clear()
	return true


## Find a deterministic baseline plant inside a bounded local rectangle. The
## chosen cell must be genuinely present in the generator snapshot so a
## history-only replay can see it at any requested time.
func _find_baseline_food_tile(data: Object, min_local: Vector2i,
		max_local: Vector2i, reference_tile: Vector2i,
		min_distance: int = 2, max_distance: int = 6) -> Vector2i:
	var baseline: Object = _plant_baseline_for_chunk(data)
	if baseline == null:
		return NO_TILE
	var best: Vector2i = NO_TILE
	var best_distance: int = 999999
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	for y in range(maxi(0, min_local.y), mini(CoordsScript.CHUNK_SIZE - 1, max_local.y) + 1):
		for x in range(maxi(0, min_local.x), mini(CoordsScript.CHUNK_SIZE - 1, max_local.x) + 1):
			var idx: int = y * CoordsScript.CHUNK_SIZE + x
			if int(baseline.plant_type[idx]) == PlantTypesScript.NONE \
					or int(baseline.corruption[idx]) != 0 or int(data.corruption[idx]) != 0:
				continue
			var tile: Vector2i = origin + Vector2i(x, y)
			var distance: int = maxi(absi(tile.x - reference_tile.x),
				absi(tile.y - reference_tile.y))
			if distance < min_distance or distance > max_distance:
				continue
			if distance < best_distance or (distance == best_distance and _world_before(tile, best)):
				best = tile
				best_distance = distance
	return best


## Select an actual t=0 plant on the neighbour's entry edge and a second
## plant several cells deeper. The first bite occurs at t=10; a journaled clear
## between t=10 and t=20 makes the migrant seek the deeper patch and exercise
## the destination-ahead wait gate instead of grazing forever at the border.
func _find_migrant_ahead_food_pair(data: Object, direction: int,
		reference_y: int) -> Array:
	var baseline: Object = _plant_baseline_for_chunk(data)
	if baseline == null:
		return []
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var edge_x: int = 0 if direction > 0 else CoordsScript.CHUNK_SIZE - 1
	var food_min_x: int = 2 if direction > 0 else 25
	var food_max_x: int = 6 if direction > 0 else 29
	var best_across: Vector2i = NO_TILE
	var best_food: Vector2i = NO_TILE
	var best_score: int = 999999
	for y in range(4, CoordsScript.CHUNK_SIZE - 4):
		var idx: int = y * CoordsScript.CHUNK_SIZE + edge_x
		if int(baseline.plant_type[idx]) == PlantTypesScript.NONE \
				or int(baseline.corruption[idx]) != 0 or int(data.corruption[idx]) != 0:
			continue
		var across: Vector2i = origin + Vector2i(edge_x, y)
		var food: Vector2i = _find_baseline_food_tile(data,
			Vector2i(food_min_x, y - 3), Vector2i(food_max_x, y + 3),
			across, 2, 6)
		if food == NO_TILE:
			continue
		var score: int = absi(y - reference_y)
		if score < best_score:
			best_score = score
			best_across = across
			best_food = food
	return [] if best_across == NO_TILE or best_food == NO_TILE else [best_across, best_food]


func _world_before(a: Vector2i, b: Vector2i) -> bool:
	if b == NO_TILE:
		return true
	if a.y != b.y:
		return a.y < b.y
	return a.x < b.x


func _find_movement_fixture_origin() -> Vector2i:
	var data: Object = _controller.call("debug_ecology_chunk", _fixture_center())
	if data == null:
		return NO_TILE
	var baseline: Object = _plant_baseline_for_chunk(data)
	if baseline == null:
		return NO_TILE
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	var center: Vector2i = CoordsScript.world_to_local_tile(_fixture_center())
	var best: Vector2i = NO_TILE
	var best_distance: int = 999999
	for y in range(4, CoordsScript.CHUNK_SIZE - 4):
		for x in range(4, CoordsScript.CHUNK_SIZE - 4):
			var east_idx: int = y * CoordsScript.CHUNK_SIZE + x + 2
			var diagonal_idx: int = (y + 2) * CoordsScript.CHUNK_SIZE + x + 2
			if int(baseline.plant_type[east_idx]) == PlantTypesScript.NONE \
					or int(baseline.plant_type[diagonal_idx]) == PlantTypesScript.NONE \
					or int(baseline.corruption[east_idx]) != 0 \
					or int(baseline.corruption[diagonal_idx]) != 0:
				continue
			var distance: int = absi(x - center.x) + absi(y - center.y)
			if distance < best_distance:
				best_distance = distance
				best = origin + Vector2i(x, y)
	return best


func _finish_wall(tile: Vector2i, created: Array) -> String:
	# place_building() is the legacy instant-complete path. A finished wall is
	# exactly what it creates, so no blueprint/material fixture is needed here.
	var placed: Dictionary = _controller.call("place_building", "wood_wall", tile)
	if not bool(placed.get("ok", false)):
		return ""
	var id: String = str(placed.get("id", ""))
	created.append(id)
	return id


func _test_building_blocking() -> void:
	var colony: Object = _controller.call("colony_object") as Object
	var walk: Object = _controller.call("walkability_service") as Object
	var created: Array = []
	await _prepare_clear_chunk()
	var origin: Vector2i = _find_movement_fixture_origin()
	_check("fauna_movement_fixture_has_historical_food", origin != NO_TILE, str(origin))
	if origin == NO_TILE:
		return
	var animal_id: String = _id_for(origin, 71)
	var corner_tiles: Array = [origin, origin + Vector2i(1, 0), origin + Vector2i(2, 0),
		origin + Vector2i(0, 1), origin + Vector2i(1, 1), origin + Vector2i(2, 2)]

	# The fixture chunk is land-heavy, not uniformly land. Force a known walkable
	# 2x2 pocket so a failed step can only be caused by a building rule.
	for t in corner_tiles:
		_set_terrain(t as Vector2i, PlantTypesScript.TERRAIN_GRASS)

	# A blueprint owns the cell but must stay passable, exactly as for colonists.
	await _prepare_clear_chunk()
	var wall_tile: Vector2i = origin + Vector2i(1, 0)
	var bp: Dictionary = colony.call("place_blueprint", "wood_wall", wall_tile)
	var bp_ok: bool = bool(bp.get("ok", false))
	var blueprint_food_tile: Vector2i = origin + Vector2i(2, 0)
	var blueprint_history_ok: bool = _seed_history_fixture_plants(
		_controller.call("debug_ecology_chunk", origin), [blueprint_food_tile],
		float(_controller.call("simulation_time")))
	_check("fauna_blueprint_history_food_seeded", blueprint_history_ok, str(blueprint_food_tile))
	if bp_ok:
		created.append(str(bp.get("id", "")))
	_check("fauna_blueprint_placed", bp_ok, str(bp.get("error", "")))
	if bp_ok:
		_check("fauna_blueprint_stays_walkable",
			not bool(_controller.call("fauna_tile_blocked", wall_tile)),
			"blocked=%s" % str(_controller.call("fauna_tile_blocked", wall_tile)))
		_controller.call("debug_set_animal", origin, animal_id, FaunaTypesScript.HERBIVORE,
			FaunaTypesScript.SEX_FEMALE, 1000.0, 0.0, 1.0)
		await _wait_frames(2)
		_controller.call("debug_advance_fauna_chunk", FaunaEcologyScript.SLICE_SECONDS, origin)
		var moved: Array = (_controller.call("fauna_lookup", animal_id) as Dictionary).get("pos", [])
		_check("fauna_walks_over_blueprint",
			moved.size() == 2 and Vector2i(int(moved[0]), int(moved[1])) == wall_tile,
			"pos=%s" % str(moved))

	# The finished wall is a real blocker, not a decoy tile in a private map.
	await _prepare_clear_chunk()
	if colony != null and bp_ok:
		colony.call("remove_building", str(bp.get("id", "")))
	if walk != null:
		walk.call("invalidate")
	await _wait_frames(2)
	var wall_id: String = _finish_wall(wall_tile, created)
	_check("fauna_finished_wall_recorded", not wall_id.is_empty(), wall_id)
	_check("fauna_finished_wall_blocks",
		bool(_controller.call("fauna_tile_blocked", wall_tile)),
		"colony_blocks=%s" % str(_controller.call("tile_blocks_movement", wall_tile)))
	if not wall_id.is_empty():
		var wall_food_seeded: bool = _seed_history_fixture_plants(
			_controller.call("debug_ecology_chunk", origin), [origin + Vector2i(2, 0)],
			float(_controller.call("simulation_time")))
		_check("fauna_finished_wall_history_food_seeded", wall_food_seeded)
		_controller.call("debug_set_animal", origin, animal_id, FaunaTypesScript.HERBIVORE,
			FaunaTypesScript.SEX_FEMALE, 1000.0, 0.0, 1.0)
		var wall_owner: Object = _controller.call("debug_ecology_chunk", origin)
		var bites_before: int = _count_plant_grazes(wall_owner)
		await _wait_frames(2)
		_controller.call("debug_advance_fauna_chunk", FaunaEcologyScript.SLICE_SECONDS, origin)
		var stayed: Array = (_controller.call("fauna_lookup", animal_id) as Dictionary).get("pos", [])
		# Regrowth legitimately changes live biomass between slices; the rule under
		# test is that no bite is taken behind a finished wall.
		_check("fauna_finished_wall_stops_step",
			stayed.size() == 2 and Vector2i(int(stayed[0]), int(stayed[1])) == origin
			and _count_plant_grazes(wall_owner) == bites_before,
			"pos=%s bites=%d/%d" % [str(stayed), _count_plant_grazes(wall_owner), bites_before])

	# Two finished walls make a sealed corner. Without the diagonal gate an
	# animal slips through the one-tile gap between them.
	await _prepare_clear_chunk()
	if colony != null and not wall_id.is_empty():
		colony.call("remove_building", wall_id)
	if walk != null:
		walk.call("invalidate")
	await _wait_frames(2)
	var side_a: Vector2i = origin + Vector2i(1, 0)
	var side_b: Vector2i = origin + Vector2i(0, 1)
	var diagonal: Vector2i = origin + Vector2i(2, 2)
	var id_a: String = _finish_wall(side_a, created)
	var id_b: String = _finish_wall(side_b, created)
	var corner_food_seeded: bool = _seed_history_fixture_plants(
		_controller.call("debug_ecology_chunk", origin), [diagonal],
		float(_controller.call("simulation_time")))
	_check("fauna_corner_history_food_seeded", corner_food_seeded)
	_check("fauna_corner_walls_complete", not id_a.is_empty() and not id_b.is_empty(),
		"%s/%s" % [id_a, id_b])
	_controller.call("debug_set_animal", origin, animal_id, FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_FEMALE, 1000.0, 0.0, 1.0)
	await _wait_frames(2)
	_controller.call("debug_advance_fauna_chunk", FaunaEcologyScript.SLICE_SECONDS, origin)
	var corner_pos: Array = (_controller.call("fauna_lookup", animal_id) as Dictionary).get("pos", [])
	_check("fauna_no_diagonal_corner_cut",
		corner_pos.size() == 2 and Vector2i(int(corner_pos[0]), int(corner_pos[1])) == origin,
		"pos=%s" % str(corner_pos))
	# Opening one side must not keep the animal imprisoned by the other wall.
	if colony != null and not id_a.is_empty():
		colony.call("remove_building", id_a)
	if walk != null:
		walk.call("invalidate")
	await _wait_frames(2)
	# Keep exactly one reachable meal beyond grazing distance. Natural dispersal
	# can legitimately regrow a neighbouring bush during the earlier blocked
	# slices, which would let the animal eat without exercising the opened gate.
	_controller.call("debug_strip_plants", origin - Vector2i(3, 3),
		diagonal + Vector2i(3, 3))
	_controller.call("debug_set_plant", diagonal, PlantTypesScript.WILD, 24.0, true)
	var opened_data: Object = _controller.call("debug_ecology_chunk", origin)
	var opened_slice: float = float(_controller.call("simulation_time")) \
		+ FaunaEcologyScript.SLICE_SECONDS
	opened_data.plant_next_slice = floor(
		opened_slice / PlantEcologyScript.SPREAD_INTERVAL) \
		* PlantEcologyScript.SPREAD_INTERVAL
	_controller.call("debug_advance_fauna_chunk",
		FaunaEcologyScript.SLICE_SECONDS, origin)
	var opened_pos: Array = (_controller.call("fauna_lookup", animal_id) as Dictionary).get("pos", [])
	_check("fauna_moves_after_corner_opens",
		opened_pos.size() == 2 and Vector2i(int(opened_pos[0]), int(opened_pos[1])) != origin,
		"pos=%s blocked=%s/%s food=%.1f" % [str(opened_pos),
			str(_controller.call("fauna_tile_blocked", side_a)),
			str(_controller.call("fauna_tile_blocked", side_b)), _plant_biomass(diagonal)])

	# Leave no blueprints or buildings for later suites.
	if colony != null:
		for made in created:
			colony.call("remove_building", str(made))
	await _wait_frames(2)


func _test_graze_barriers() -> void:
	await _check_graze_edge("fauna_wildlife_wall_blocks_diagonal_bite", "wood_wall", false, false)
	await _check_graze_edge("fauna_wildlife_door_blocks_diagonal_bite", "wood_door", false, false)
	await _check_graze_edge("fauna_open_blueprint_allows_diagonal_bite", "wood_door", true, true)
	await _check_graze_edge("fauna_open_cardinal_bite_unchanged", "", false, true)


func _check_graze_edge(label: String, barrier: String, blueprint: bool, bites: bool) -> void:
	await _prepare_clear_chunk()
	# The usual building test finds an actual historically projected plant two
	# diagonal tiles away. Put a known animal one step from that same plant.
	var anchor: Vector2i = _find_movement_fixture_origin()
	var owner: Object = _controller.call("debug_ecology_chunk", _fixture_center())
	var colony: Object = _controller.call("colony_object")
	var walk: Object = _controller.call("walkability_service")
	if anchor == NO_TILE or owner == null or colony == null or walk == null:
		_check(label, false)
		return
	var meal: Vector2i = anchor + Vector2i(2, 2)
	var origin: Vector2i = anchor + (Vector2i(1, 2) if barrier.is_empty() else Vector2i(1, 1))
	var flank: Vector2i = anchor + Vector2i(2, 1)
	for tile: Vector2i in [meal, origin, flank, anchor + Vector2i(1, 2)]:
		_set_terrain(tile, PlantTypesScript.TERRAIN_GRASS)
	walk.call("invalidate")
	var placed: Dictionary = {"ok": true}
	if not barrier.is_empty():
		placed = colony.call("place_blueprint" if blueprint else "place_building", barrier, flank)
	var id: String = _id_for(origin, 80)
	var seeded: bool = _seed_history_fixture_plants(owner, [meal], float(_controller.call("simulation_time")))
	var spawned: bool = bool(_controller.call("debug_set_animal", origin, id, FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_FEMALE, 1000.0, 12.0, 1.0))
	var before: int = _count_plant_grazes(owner)
	_controller.call("debug_advance_fauna_chunk", FaunaEcologyScript.SLICE_SECONDS, origin)
	var animal: Dictionary = _controller.call("fauna_lookup", id)
	var delta: int = _count_plant_grazes(owner) - before
	var hunger_changed: bool = not animal.is_empty() and (float(animal.get("hunger", 12.0)) < 12.0 if bites \
		else float(animal.get("hunger", 12.0)) > 12.0)
	_check(label, bool(placed.get("ok", false)) and seeded and spawned and hunger_changed and delta == int(bites))
	if not barrier.is_empty() and bool(placed.get("ok", false)):
		colony.call("remove_building", str(placed.get("id", "")))
	_controller.call("debug_remove_animal", id)
	walk.call("invalidate")


func _test_wildlife_door() -> void:
	await _prepare_clear_chunk()
	var gate: Vector2i = _fixture_center()
	var left: Vector2i = gate + Vector2i.LEFT
	var right: Vector2i = gate + Vector2i.RIGHT
	for tile: Vector2i in [left, gate, right]:
		_set_terrain(tile, PlantTypesScript.TERRAIN_GRASS)
	var colony: Object = _controller.call("colony_object")
	var walk: Object = _controller.call("walkability_service")
	var data: Object = _controller.call("debug_ecology_chunk", left)
	var streamer: Object = _controller.get("_streamer")
	if colony == null or walk == null or data == null or streamer == null:
		_check("fauna_installed_door_scene_available", false)
		return
	walk.call("invalidate")
	var blueprint: Dictionary = colony.call("place_blueprint", "wood_door", gate)
	var id: String = _id_for(left, 79)
	var created: bool = bool(_controller.call("debug_set_animal", left, id, FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_FEMALE, 1000.0, 0.0, 1.0))
	var animal: Dictionary = {}
	if created:
		for record: Dictionary in data.get("fauna_animals"):
			if str(record.get("id", "")) == id:
				animal = record
				break
	var ctx: Dictionary = {"terrain_at": Callable(streamer, "_fauna_terrain_at"),
		"blocked": Callable(streamer, "_fauna_blocked")}
	var stats: Dictionary = {"moved": 0}
	var now: float = float(_controller.call("simulation_time"))
	var blueprint_open: bool = bool(blueprint.get("ok", false)) and not animal.is_empty() \
		and FaunaEcologyScript._try_step(data, animal, gate, now, ctx, stats) \
		and animal.get("pos") == [gate.x, gate.y]
	_check("fauna_crosses_unfinished_door", blueprint_open)
	if bool(blueprint.get("ok", false)):
		colony.call("remove_building", str(blueprint.get("id", "")))
	var built: Dictionary = colony.call("place_building", "wood_door", gate)
	walk.call("invalidate")
	var route: Dictionary = _controller.call("find_path", left, right, 64)
	_check("resident_path_crosses_finished_door",
		bool(built.get("ok", false)) and bool(route.get("ok", false)) and (route.get("path", []) as Array).has(gate))
	var left_gate: bool = blueprint_open and bool(built.get("ok", false)) \
		and FaunaEcologyScript._try_step(data, animal, right, now, ctx, stats) \
		and animal.get("pos") == [right.x, right.y]
	_check("fauna_can_leave_a_door_finished_under_it", left_gate)
	_check("fauna_cannot_enter_finished_door",
		left_gate and not FaunaEcologyScript._try_step(data, animal, gate, now, ctx, stats) \
		and animal.get("pos") == [right.x, right.y] and int(stats.get("moved", 0)) == 2)
	if bool(built.get("ok", false)):
		colony.call("remove_building", str(built.get("id", "")))
	_controller.call("debug_remove_animal", id)
	walk.call("invalidate")


# --------------------------------------------------------------------------
# 7. cross-chunk movement (one identity, no copy, no loss)
# --------------------------------------------------------------------------

func _test_cross_chunk_movement() -> void:
	# A border cell in the fixture chunk and its eastern neighbour. The animal has
	# food just across the line, so the deterministic movement step is a crossing.
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(_fixture_chunk)
	var east_chunk: Vector2i = _fixture_chunk + Vector2i(1, 0)
	var east_active: bool = await _wait_active(east_chunk)
	_check("cross_chunk_neighbour_active", east_active, "chunk=%s" % str(east_chunk))
	if not east_active:
		return
	await _prepare_clear_chunk()
	var border_tile := Vector2i(origin.x + 31, origin.y + 16)
	var across_tile: Vector2i = border_tile + Vector2i(1, 0)
	_set_terrain(border_tile, PlantTypesScript.TERRAIN_GRASS)
	_set_terrain(across_tile, PlantTypesScript.TERRAIN_GRASS)
	var west_chunk: Object = _controller.call("debug_ecology_chunk", border_tile)
	var east: Object = _controller.call("debug_ecology_chunk", across_tile)
	if west_chunk == null or east == null:
		_check("cross_chunk_fixture_chunks_resolved", false)
		return
	var food_tile: Vector2i = _find_baseline_food_tile(east,
		Vector2i(2, 8), Vector2i(6, 24), border_tile, 2, 6)
	_check("cross_chunk_fixture_has_historical_food", food_tile != NO_TILE, str(food_tile))
	if food_tile == NO_TILE:
		return
	_set_terrain(food_tile, PlantTypesScript.TERRAIN_GRASS)
	var source_history_seeded: bool = _seed_history_fixture_plants(west_chunk, [])
	var target_history_seeded: bool = _seed_history_fixture_plants(east, [food_tile])
	_check("cross_chunk_fixture_history_seeded",
		source_history_seeded and target_history_seeded,
		"source=%s target=%s food=%s" % [
			str(source_history_seeded), str(target_history_seeded), str(food_tile)])
	var destination_fixture_tile: Vector2i = origin + Vector2i(33, 16)
	_controller.call("debug_clear_fauna", destination_fixture_tile)
	# This regression explicitly exercises a resident, already-simulated empty
	# destination; first-observation baseline collision is covered separately.
	_controller.call("debug_set_fauna_cursor", destination_fixture_tile,
		float(_controller.call("simulation_time")))
	var id: String = _id_for(border_tile, 51)
	_controller.call("debug_set_animal", border_tile, id, FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_MALE, 1000.0, 90.0, 1.0)
	await _wait_frames(2)
	var before_total: int = (_controller.call("fauna_population") as Array).size()
	var west_before: int = FaunaEcologyScript.count(west_chunk)
	var east_before: int = FaunaEcologyScript.count(east)

	# A chunk-local occupancy check is insufficient at a world-chunk border:
	# the destination owner must also reserve its own resident and just-arrived
	# occupants. Keep this fixture isolated and restore the destination exactly.
	var saved_east_fauna: Array = (east.get("fauna_animals") as Array).duplicate(true)
	var saved_east_cursor: float = float(east.get("fauna_next_update"))
	var saved_east_dirty: bool = bool(east.get("ecology_dirty"))
	var arrival_time: float = float(_controller.call("simulation_time"))
	var streamer: Object = _controller.get("_streamer") as Object

	# A same-slice migrant is not processed twice, but it still consumes the
	# destination's population capacity. Otherwise a native pair can begin a
	# birth while the migrant is present and push the record over its hard cap.
	var cap_probe: Object = ChunkDataScript.new(east_chunk)
	var cap_origin: Vector2i = CoordsScript.chunk_to_world_origin(east_chunk)
	var cap_first: Dictionary = {}
	for cap_index in FaunaTypesScript.MAX_ANIMALS_PER_CHUNK - 1:
		var cap_tile: Vector2i = cap_origin + Vector2i(cap_index + 1, 1)
		var cap_animal: Dictionary = {
			"id": _id_for(cap_tile, 700 + cap_index),
			"species": FaunaTypesScript.HERBIVORE,
			"sex": FaunaTypesScript.SEX_MALE if cap_index % 2 == 0 else FaunaTypesScript.SEX_FEMALE,
			"age": 1000.0,
			"pos": [cap_tile.x, cap_tile.y],
			"hunger": 0.0,
			"condition": 1.0,
			"phase": FaunaTypesScript.PHASE_IDLE,
			"breed_started": 0.0,
			"partner": "",
			"cooldown_until": 0.0,
			"updated": arrival_time if cap_index == 0 else maxf(0.0,
				arrival_time - FaunaEcologyScript.SLICE_SECONDS),
		}
		cap_probe.fauna_animals.append(cap_animal)
		if cap_index == 0:
			cap_first = cap_animal
	var incoming_tile: Vector2i = cap_origin + Vector2i(30, 30)
	cap_probe.fauna_animals.append({
		"id": _id_for(incoming_tile, 799),
		"species": FaunaTypesScript.HERBIVORE,
		"sex": FaunaTypesScript.SEX_MALE,
		"age": 1000.0,
		"pos": [incoming_tile.x, incoming_tile.y],
		"hunger": 0.0,
		"condition": 1.0,
		"phase": FaunaTypesScript.PHASE_IDLE,
		"breed_started": 0.0,
		"partner": "",
		"cooldown_until": 0.0,
		"updated": arrival_time + FaunaEcologyScript.TRANSFER_ARRIVAL_OFFSET,
	})
	var cap_count_at_arrival: int = FaunaEcologyScript._count_at(cap_probe, arrival_time)
	var cap_pair_stats: Dictionary = {"paired": 0}
	FaunaEcologyScript._try_pair(cap_probe, cap_first, arrival_time,
		{"plant_at": Callable(self, "_ctx_full_food")}, cap_pair_stats)
	_check("cross_chunk_arrival_counts_toward_same_slice_cap",
		cap_count_at_arrival == FaunaTypesScript.MAX_ANIMALS_PER_CHUNK
			and int(cap_pair_stats.get("paired", 0)) == 0
			and int(cap_first.get("phase", -1)) == FaunaTypesScript.PHASE_IDLE
			and str(cap_first.get("partner", "")) == "",
		"count=%d cap=%d paired=%d" % [cap_count_at_arrival,
			FaunaTypesScript.MAX_ANIMALS_PER_CHUNK, int(cap_pair_stats.get("paired", 0))])

	# The movement gate sees an uninitialized destination as empty. Landing
	# initializes its deterministic baseline, so the final transaction must
	# recheck the arrival tile against that newly created native population.
	var baseline_collision_probe: Object = ChunkDataScript.new(east_chunk)
	baseline_collision_probe.tiles = east.tiles.duplicate()
	baseline_collision_probe.corruption = east.corruption.duplicate()
	var baseline_collision_count: int = FaunaEcologyScript.baseline_animals(
		baseline_collision_probe, CoordsScript.SEED)
	var baseline_collision_blocked: bool = false
	if baseline_collision_count > 0:
		var baseline_animal: Dictionary = (baseline_collision_probe.get("fauna_animals") as Array)[0]
		var baseline_pos: Vector2i = FaunaEcologyScript._pos_of(baseline_animal)
		east.call("fauna_clear")
		east.set("fauna_next_update", -1.0)
		var baseline_gate_open: bool = bool(streamer.call(
			"_fauna_can_enter_at_time", baseline_pos, arrival_time, _fixture_chunk))
		_check("cross_chunk_uninitialized_baseline_blocks_entry_at_gate",
			not baseline_gate_open
				and FaunaEcologyScript.is_simulated(east)
				and FaunaEcologyScript.count(east) == baseline_collision_count
				and FaunaEcologyScript._occupied(east, baseline_pos, "incoming", arrival_time),
			"gate=%s count=%d expected=%d tile=%s" % [
				str(baseline_gate_open), FaunaEcologyScript.count(east),
				baseline_collision_count, str(baseline_pos)])
		# Restore the empty, never-simulated target so the final landing guard is
		# exercised independently of the early movement gate.
		east.call("fauna_clear")
		east.set("fauna_next_update", -1.0)
		var baseline_migrant_id: String = _id_for(baseline_pos, 511)
		var baseline_migrant: Dictionary = {
			"id": baseline_migrant_id,
			"species": FaunaTypesScript.HERBIVORE,
			"sex": FaunaTypesScript.SEX_MALE,
			"age": 1000.0,
			"pos": [baseline_pos.x, baseline_pos.y],
			"hunger": 0.0,
			"condition": 1.0,
			"phase": FaunaTypesScript.PHASE_IDLE,
			"breed_started": 0.0,
			"partner": "",
			"cooldown_until": 0.0,
			"updated": arrival_time,
			"_from": [border_tile.x, border_tile.y],
			"_leaving": true,
		}
		baseline_collision_blocked = not bool(streamer.call(
			"_land_fauna_transfer", baseline_migrant, west_chunk, arrival_time))
		_check("cross_chunk_uninitialized_baseline_blocks_occupied_tile",
			baseline_collision_blocked
				and FaunaEcologyScript.count(east) == baseline_collision_count
				and FaunaEcologyScript.is_simulated(east)
				and FaunaEcologyScript._occupied(east, baseline_pos, "incoming", arrival_time),
			"count=%d expected=%d tile=%s" % [
				FaunaEcologyScript.count(east), baseline_collision_count, str(baseline_pos)])
	else:
		_check("cross_chunk_uninitialized_baseline_blocks_occupied_tile", false,
			"fixture baseline unexpectedly empty")
	east.set("fauna_animals", saved_east_fauna)
	east.set("fauna_next_update", saved_east_cursor)
	east.set("ecology_dirty", saved_east_dirty)
	streamer.call("refresh_fauna_tile", across_tile)

	east.call("fauna_clear")
	east.set("fauna_next_update", arrival_time)
	var blocker_id: String = _id_for(across_tile, 510)
	var blocker_placed: bool = bool(_controller.call("debug_set_animal", across_tile,
		blocker_id, FaunaTypesScript.HERBIVORE, FaunaTypesScript.SEX_MALE, 1000.0, 0.0, 1.0))
	var blocker: Dictionary = _find_animal_in_chunk(east, blocker_id)
	if not blocker.is_empty():
		blocker["updated"] = arrival_time + FaunaEcologyScript.TRANSFER_ARRIVAL_OFFSET
	var occupied_gate: bool = bool(streamer.call(
		"_fauna_can_enter_at_time", across_tile, arrival_time, _fixture_chunk))
	_check("cross_chunk_occupied_destination_blocks_entry",
		blocker_placed and not occupied_gate
			and FaunaEcologyScript._occupied(east, across_tile, "incoming", arrival_time),
			"occupied resident tile must refuse a migrant")
	if not blocker.is_empty():
		blocker["updated"] = arrival_time + FaunaEcologyScript.SLICE_SECONDS \
			+ FaunaEcologyScript.TRANSFER_ARRIVAL_OFFSET
	var future_gate: bool = bool(streamer.call(
		"_fauna_can_enter_at_time", across_tile, arrival_time, _fixture_chunk))
	_check("cross_chunk_future_arrival_does_not_block_earlier_slice",
		blocker_placed and future_gate
			and not FaunaEcologyScript._occupied(east, across_tile, "incoming", arrival_time),
		"an occupant arriving in a later slice is not visible in this one")
	east.set("fauna_animals", saved_east_fauna)
	east.set("fauna_next_update", saved_east_cursor)
	east.set("ecology_dirty", saved_east_dirty)
	streamer.call("refresh_fauna_tile", across_tile)
	var moved: int = 0
	# The real gate must be open before the crossing is even attempted: this
	# fixture intentionally uses a resident, already-simulated empty destination.
	# First-observation native population and occupied-tile rejection are covered
	# by the dedicated cases above, so do not restore an ambient baseline animal
	# into the cell this migration test is supposed to enter.
	east.call("fauna_clear")
	east.set("fauna_next_update", arrival_time)
	east.set("ecology_dirty", true)
	east.set("modified", true)
	streamer.call("refresh_fauna_tile", across_tile)
	var gate: Dictionary = _controller.call("debug_fauna_probe", across_tile)
	_check("cross_chunk_gate_open",
		bool(gate.get("can_enter", false)) and int(gate.get("terrain", -1)) >= 0
		and bool(gate.get("active", false)), str(gate))
	for i in 8:
		var step: Dictionary = _controller.call(
			"debug_advance_fauna_chunk", FaunaEcologyScript.SLICE_SECONDS, border_tile)
		moved += int((step.get("stats", {}) as Dictionary).get("transfers", 0))
		if FaunaEcologyScript.count(east) > east_before:
			break
	_check("cross_chunk_transfer_happened", moved >= 1 and FaunaEcologyScript.count(east) > east_before,
		"transfers=%d east=%d->%d failures=%s" % [moved, east_before,
			FaunaEcologyScript.count(east),
			str((_controller.call("fauna_stats") as Dictionary).get("land_failures", {}))])
	var migrant_occurrences: int = 0
	for animal_v in (_controller.call("fauna_population") as Array):
		if str((animal_v as Dictionary).get("id", "")) == id:
			migrant_occurrences += 1
	_check("cross_chunk_no_duplicate", migrant_occurrences == 1,
		"migrant_id_occurrences=%d west=%d east=%d" % [migrant_occurrences,
			FaunaEcologyScript.count(west_chunk), FaunaEcologyScript.count(east)])
	var landed: Dictionary = _find_animal_in_chunk(east, id)
	_check("cross_chunk_keeps_same_id", not landed.is_empty(), id)
	_check("cross_chunk_removed_from_source", _find_animal_in_chunk(west_chunk, id).is_empty(),
		"source still holds it" if not _find_animal_in_chunk(west_chunk, id).is_empty() else "source clear")
	var pos: Array = landed.get("pos", [])
	_check("cross_chunk_position_inside_owner",
		pos.size() == 2
		and CoordsScript.world_to_chunk(Vector2i(int(pos[0]), int(pos[1]))) == east_chunk,
		str(pos))
	_check("cross_chunk_record_bound_respected",
		FaunaEcologyScript.count(east) <= FaunaTypesScript.MAX_ANIMALS_PER_CHUNK,
		"east=%d" % FaunaEcologyScript.count(east))
	# The wire format must round-trip across the boundary: the destination record
	# decodes with the individual on its own side.
	var record: Dictionary = east.call("serialize_ecology")
	var probe: Object = ChunkDataScript.new(east_chunk)
	_check("cross_chunk_record_decodes",
		bool(probe.call("deserialize_ecology", record, false, -1.0, 0, false, east_chunk)),
		"decoded=%d" % FaunaEcologyScript.count(probe))


# PR #83 review: a resident destination may never have been simulated. Appending
# an immigrant into such a record would permanently suppress its deterministic
# baseline -- "simulated with one animal" is indistinguishable from a herd that
# really died out. Pick the neighbour whose chunk key sorts after the source so
# the source ticks first in update_fauna_all and the destination is still
# uninitialized at the moment of the crossing.
func _test_transfer_into_uninitialized_chunk() -> void:
	var source_key: String = CoordsScript.chunk_key(_fixture_chunk)
	var dir: Vector2i = Vector2i(1, 0)
	if CoordsScript.chunk_key(_fixture_chunk + dir) < source_key:
		dir = Vector2i(-1, 0)
	var neighbour: Vector2i = _fixture_chunk + dir
	_check("uninit_neighbour_key_after_source",
		CoordsScript.chunk_key(neighbour) > source_key,
		"source=%s neighbour=%s" % [source_key, CoordsScript.chunk_key(neighbour)])
	var resident: bool = await _wait_active(neighbour)
	_check("uninit_neighbour_active", resident, "chunk=%s" % str(neighbour))
	if not resident:
		return
	await _prepare_clear_chunk()

	var origin: Vector2i = CoordsScript.chunk_to_world_origin(_fixture_chunk)
	var norigin: Vector2i = CoordsScript.chunk_to_world_origin(neighbour)
	var source_edge_x: int = 31 if dir.x > 0 else 0
	var target_edge_x: int = 0 if dir.x > 0 else CoordsScript.CHUNK_SIZE - 1
	var source: Object = _controller.call("debug_ecology_chunk",
		origin + Vector2i(source_edge_x, 8))
	_check("uninit_source_chunk_resolved", source != null,
		"fixture=%s dir=%s" % [str(_fixture_chunk), str(dir)])
	if source == null:
		return
	var target: Object = _controller.call("debug_ecology_chunk",
		norigin + Vector2i(target_edge_x, 8))
	if target == null:
		_check("uninit_target_chunk_resolved", false)
		return
	target.call("fauna_clear")
	# Keep one half habitable so native fauna are deterministic but leave room.
	for idx in PlantEcologyScript.CELL_COUNT:
		var local := Vector2i(idx % CoordsScript.CHUNK_SIZE, idx / CoordsScript.CHUNK_SIZE)
		if local.y >= 16:
			target.corruption[idx] = 1
	# This fixture's corruption mask describes the generated t=0 world, not a
	# future in-game corruption event. Mirror it into the cached deterministic
	# baseline used by _ecology_origin_for(), and restore the shared cache when
	# this isolated transfer fixture is finished. Production history must keep
	# using the immutable baseline plus timestamped corruption events.
	var target_baseline: Object = _plant_baseline_for_chunk(target)
	var original_baseline_corruption: PackedByteArray = target_baseline.corruption.duplicate()
	target_baseline.corruption = target.corruption.duplicate()

	# Choose the final entry + food tiles together, then compute the exact
	# t=0 native population from the completed terrain/corruption snapshot. This
	# avoids selecting an empty tile before a later terrain edit changes baseline
	# spawning in that very cell.
	var border_tile: Vector2i = NO_TILE
	var across_tile: Vector2i = NO_TILE
	var food_tile: Vector2i = NO_TILE
	var expected_baseline: int = 0
	for row in range(0, 16):
		var candidate_border: Vector2i = origin + Vector2i(31 if dir.x > 0 else 0, row)
		var candidate_across: Vector2i = candidate_border + dir
		var candidate_food: Vector2i = _find_baseline_food_tile(target,
			Vector2i(2 if dir.x > 0 else 25, maxi(0, row - 4)),
			Vector2i(6 if dir.x > 0 else 29, mini(15, row + 4)),
			candidate_across, 2, 6)
		if candidate_food == NO_TILE:
			continue
		var source_local: Vector2i = CoordsScript.world_to_local_tile(candidate_border)
		var target_local: Vector2i = CoordsScript.world_to_local_tile(candidate_across)
		var food_local: Vector2i = CoordsScript.world_to_local_tile(candidate_food)
		var source_idx: int = source_local.y * CoordsScript.CHUNK_SIZE + source_local.x
		var entry_idx: int = target_local.y * CoordsScript.CHUNK_SIZE + target_local.x
		var food_idx: int = food_local.y * CoordsScript.CHUNK_SIZE + food_local.x
		var old_source_terrain: int = int(source.tiles[source_idx])
		var old_entry_terrain: int = int(target.tiles[entry_idx])
		var old_entry_corruption: int = int(target.corruption[entry_idx])
		var old_food_terrain: int = int(target.tiles[food_idx])
		_set_terrain(candidate_border, PlantTypesScript.TERRAIN_GRASS)
		_set_terrain(candidate_across, PlantTypesScript.TERRAIN_GRASS)
		target.corruption[entry_idx] = 0
		_set_terrain(candidate_food, PlantTypesScript.TERRAIN_GRASS)
		var baseline_probe: Object = ChunkDataScript.new(neighbour)
		baseline_probe.tiles = target.tiles.duplicate()
		baseline_probe.corruption = target.corruption.duplicate()
		var candidate_baseline_count: int = FaunaEcologyScript.baseline_animals(
			baseline_probe, CoordsScript.SEED)
		var entry_occupied: bool = false
		for animal_v in (baseline_probe.get("fauna_animals") as Array):
			if FaunaEcologyScript._pos_of(animal_v as Dictionary) == candidate_across:
				entry_occupied = true
				break
		if not entry_occupied:
			border_tile = candidate_border
			across_tile = candidate_across
			food_tile = candidate_food
			expected_baseline = candidate_baseline_count
			break
		# Restore failed candidates so each attempt is evaluated against a stable
		# target, not a growing set of accidental terrain edits.
		source.tiles[source_idx] = old_source_terrain
		target.tiles[entry_idx] = old_entry_terrain
		target.corruption[entry_idx] = old_entry_corruption
		target.tiles[food_idx] = old_food_terrain
	_check("uninit_fixture_finds_unoccupied_baseline_entry",
		border_tile != NO_TILE and across_tile != NO_TILE and food_tile != NO_TILE,
		"border=%s across=%s food=%s" % [
			str(border_tile), str(across_tile), str(food_tile)])
	if border_tile == NO_TILE or across_tile == NO_TILE or food_tile == NO_TILE:
		target_baseline.corruption = original_baseline_corruption
		return
	target.set("ecology_dirty", true)
	target.set("modified", true)
	var fixture_time: float = float(_controller.call("simulation_time"))
	var island_seeded: bool = await _seed_fauna_food_island(
		border_tile, food_tile, fixture_time)
	_check("uninit_fixture_history_seeded",
		island_seeded and not _find_food_near(source, border_tile)
			and not _find_food_near(target, across_tile),
		"island=%s food=%s" % [str(island_seeded), str(food_tile)])
	target.set("fauna_next_update", -1.0)
	target.set("ecology_dirty", true)
	target.set("modified", true)

	# Inspect the raw destination record before asking the movement gate.
	# debug_fauna_probe() intentionally calls the real gate, and that gate
	# initializes a never-observed destination's deterministic t=0 population.
	# Calling it first would mutate the very state this assertion is measuring.
	var target_animals_before_gate: int = FaunaEcologyScript.count(target)
	var target_simulated_before_gate: bool = FaunaEcologyScript.is_simulated(target)
	var target_cursor_before_gate: float = float(target.get("fauna_next_update"))
	_check("uninit_target_empty_and_never_simulated",
		target_animals_before_gate == 0
			and not target_simulated_before_gate
			and target_cursor_before_gate < 0.0,
		"animals=%d simulated=%s cursor=%.3f" % [
			target_animals_before_gate, str(target_simulated_before_gate),
			target_cursor_before_gate])

	# Expected baseline is computed from the final live terrain/corruption the
	# transfer path sees, including the chosen empty arrival cell and food corridor.
	_check("uninit_baseline_leaves_room",
		expected_baseline > 0 and expected_baseline < FaunaTypesScript.MAX_ANIMALS_PER_CHUNK,
		"baseline=%d cap=%d entry=(%s)" % [
			expected_baseline, FaunaTypesScript.MAX_ANIMALS_PER_CHUNK, str(across_tile)])

	var id: String = _id_for(border_tile, 83)
	# A transferred adult already carries non-zero age, hunger and reduced
	# condition from its source chunk; destination replay must not age it again.
	_controller.call("debug_set_animal", border_tile, id, FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_MALE, 1000.0, 35.0, 0.8)
	var landed: Dictionary = {}
	for i in 4:
		_controller.call("debug_advance_fauna_chunk",
			FaunaEcologyScript.SLICE_SECONDS, border_tile)
		landed = _find_animal_in_chunk(target, id)
		if not landed.is_empty():
			break
	_check("uninit_transfer_landed", not landed.is_empty(),
		"failures=%s" % str((_controller.call("fauna_stats") as Dictionary).get("land_failures", {})))
	var after: Object = _controller.call("debug_ecology_chunk", across_tile)
	var count: int = FaunaEcologyScript.count(after)
	_check("uninit_baseline_and_immigrant_coexist",
		count == expected_baseline + 1,
		"count=%d expected=%d+1" % [count, expected_baseline])
	_check("uninit_cursor_initialized",
		float(after.get("fauna_next_update")) >= 0.0,
		"cursor=%s" % str(after.get("fauna_next_update")))
	_check("uninit_cap_respected",
		count <= FaunaTypesScript.MAX_ANIMALS_PER_CHUNK, "count=%d" % count)
	_check("uninit_immigrant_keeps_id", str(landed.get("id", "")) == id, id)
	var pos: Array = landed.get("pos", [])
	_check("uninit_immigrant_inside_owner",
		pos.size() == 2 and CoordsScript.world_to_chunk(
			Vector2i(int(pos[0]), int(pos[1]))) == neighbour, str(pos))
	var source_after: Object = _controller.call("debug_ecology_chunk", border_tile)
	var source_clear: bool = _find_animal_in_chunk(source_after, id).is_empty()
	_check("uninit_source_released_identity", source_clear,
		"source clear" if source_clear else "source still holds the id")
	var occurrences: int = 0
	for animal_v in (_controller.call("fauna_population") as Array):
		if str((animal_v as Dictionary).get("id", "")) == id:
			occurrences += 1
	_check("uninit_no_duplicate_identity", occurrences == 1, "occurrences=%d" % occurrences)

	var record: Dictionary = after.call("serialize_ecology")
	var decoded: Object = ChunkDataScript.new(neighbour)
	var decoded_ok: bool = bool(decoded.call("deserialize_ecology", record, false, -1.0, 0, false, neighbour))
	_check("uninit_record_decodes",
		decoded_ok and FaunaEcologyScript.count(decoded) == count
		and not _find_animal_in_chunk(decoded, id).is_empty(),
		"decoded=%d expected=%d" % [FaunaEcologyScript.count(decoded), count])

	_controller.call("debug_move_camera", _tile_center(norigin + Vector2i(16, 16)))
	await _wait_frames(2)
	_check("uninit_save_ok", bool(_controller.call("save_slot", SLOT_MAIN)),
		str(_controller.call("last_save_error")))
	# Decoding the JSON write is a read-back through the very decoder WorldSave
	# uses, independent of which chunks happen to be resident after a load.
	var root: Dictionary = _read_slot_root(SLOT_MAIN)
	_check("uninit_slot_has_fauna_marker",
		int(root.get("fauna_version", -1)) == FaunaEcologyScript.SCHEMA_VERSION,
		"fauna_version=%s" % str(root.get("fauna_version", "missing")))
	var saved_block: Dictionary = {}
	for row in (root.get("modified_chunks", []) as Array):
		var entry: Dictionary = row as Dictionary
		var coords: Array = entry.get("coord", []) as Array
		if coords.size() != 2 or int(coords[0]) != neighbour.x or int(coords[1]) != neighbour.y:
			continue
		var eco_v: Variant = entry.get("ecology", null)
		if eco_v is Dictionary and (eco_v as Dictionary).get("fauna") is Dictionary:
			saved_block = (eco_v as Dictionary)["fauna"] as Dictionary
		break
	var restored: Variant = FaunaEcologyScript.decode(saved_block, neighbour)
	_check("uninit_saved_block_decodes",
		restored != null and int((restored as Dictionary).get("animals", []).size()) == count
		and absf(float((restored as Dictionary).get("next_update", -1.0))
			- float(after.get("fauna_next_update"))) < 0.001,
		"block=%d decoded=%s saved_cursor=%s saved_animals=%s live_cursor=%s live_count=%d" % [
			saved_block.size(), str(restored != null), str(saved_block.get("next_update", "missing")),
			str((saved_block.get("animals", []) as Array).size()),
			str(after.get("fauna_next_update")), count])

	# A real load as well: put an observer in the destination so it is resident
	# immediately after the slot switch, then compare the whole population.
	# Compare the loaded snapshot before the world is allowed to advance. A
	# normal slot adoption resets player pause; immediately pause again so chunk
	# streaming can finish without advancing the saved ecology cursor.
	var expected_saved_cursor: float = float(after.get("fauna_next_update"))
	var loaded: Dictionary = _controller.call("load_slot", SLOT_MAIN)
	_controller.call("set_simulation_paused", true)
	await _wait_frames(3)
	_controller.call("teleport_colonist", 0, _tile_center(norigin + Vector2i(16, 16)))
	await _wait_frames(4)
	await _wait_active(neighbour)
	var reloaded: Object = _controller.call("debug_ecology_chunk", across_tile)
	var restored_migrant: Dictionary = _controller.call("fauna_lookup", id)
	_check("uninit_save_load_keeps_population",
		bool(loaded.get("ok", false)) and reloaded != null
		and _population_ids(neighbour).size() == count
		and not restored_migrant.is_empty()
		and absf(float(reloaded.get("fauna_next_update")) - expected_saved_cursor) < 0.001,
		"ids=%d/%d migrant_found=%s cursor=%s expected=%s" % [_population_ids(neighbour).size(), count,
			str(not restored_migrant.is_empty()),
			str(reloaded.get("fauna_next_update")) if reloaded != null else "null",
			str(expected_saved_cursor)])
	_controller.call("set_simulation_paused", false)
	# Leave the session on the slot the rest of the suite expects.
	_controller.call("load_slot", SLOT_MAIN)
	await _wait_frames(3)
	# Do not let the temporary t=0 fixture override escape this test.
	target_baseline.corruption = original_baseline_corruption


# --------------------------------------------------------------------------
# Migrants must not be replayed through destination history before arrival.
func _test_migrant_history_replay() -> void:
	var seed: int = CoordsScript.SEED
	var target: Object = GeneratorScript.generate(_fixture_chunk, seed)
	var continuous: Object = GeneratorScript.generate(_fixture_chunk, seed)
	# Keep this fixture below the per-chunk cap so there is room for a migrant.
	# Both worlds receive the exact same habitable area.
	for idx in PlantEcologyScript.CELL_COUNT:
		var local := Vector2i(idx % CoordsScript.CHUNK_SIZE, idx / CoordsScript.CHUNK_SIZE)
		if local.y >= 16:
			target.corruption[idx] = 1
			continuous.corruption[idx] = 1
	var baseline_count: int = FaunaEcologyScript.ensure_initialized(target, 600.0, seed)
	FaunaEcologyScript.ensure_initialized(continuous, 0.0, seed)
	var initial_target_signature: String = FaunaEcologyScript.signature(target)
	var initial_continuous_signature: String = FaunaEcologyScript.signature(continuous)
	_check("migrant_native_baselines_start_equal",
		initial_target_signature == initial_continuous_signature,
		"target=%s continuous=%s" % [initial_target_signature.substr(0, 12),
			initial_continuous_signature.substr(0, 12)])
	_check("migrant_fixture_has_native_baseline",
		baseline_count > 0 and baseline_count < FaunaTypesScript.MAX_ANIMALS_PER_CHUNK,
		"baseline=%d" % baseline_count)
	if baseline_count <= 0 or baseline_count >= FaunaTypesScript.MAX_ANIMALS_PER_CHUNK:
		return

	var origin: Vector2i = CoordsScript.chunk_to_world_origin(_fixture_chunk)
	var arrival: float = 600.0
	var migrant_id: String = FaunaEcologyScript.animal_id(
		FaunaTypesScript.HERBIVORE, origin.x + 31, origin.y + 31, 600000, 991)
	var migrant: Dictionary = {
		"id": migrant_id,
		"species": FaunaTypesScript.HERBIVORE,
		"sex": FaunaTypesScript.SEX_MALE,
		"age": 1000.0,
		"pos": [origin.x + 31, origin.y + 31],
		"hunger": 35.0,
		"condition": 0.8,
		"phase": FaunaTypesScript.PHASE_IDLE,
		"breed_started": 0.0,
		"partner": "",
		"cooldown_until": 0.0,
		# A real transfer marks the individual just after its departure slice.
		"updated": arrival + 0.001,
	}
	target.call("fauna_append", migrant)
	target.set("ecology_dirty", true)

	var ctx: Dictionary = {"seed": seed, "terrain_at": Callable(self, "_ctx_terrain")}
	for _i in 30:
		FaunaEcologyScript.advance(target, arrival, seed, ctx)
		FaunaEcologyScript.advance(continuous, arrival, seed, ctx)

	var landed: Dictionary = _find_animal_in_chunk(target, migrant_id)
	_check("migrant_historical_slices_do_not_advance_state",
		not landed.is_empty()
		and absf(float(landed.get("age", -1.0)) - 1000.0) < 0.001
		and absf(float(landed.get("hunger", -1.0)) - 35.0) < 0.001
		and absf(float(landed.get("condition", -1.0)) - 0.8) < 0.001
		and absf(float(landed.get("updated", -1.0)) - arrival) < 0.001,
		"age=%s hunger=%s condition=%s updated=%s" % [
			str(landed.get("age", -1.0)), str(landed.get("hunger", -1.0)),
			str(landed.get("condition", -1.0)), str(landed.get("updated", -1.0))])

	var all_animals: Array = target.get("fauna_animals")
	var native_animals: Array = []
	for animal_v in all_animals:
		if str((animal_v as Dictionary).get("id", "")) != migrant_id:
			native_animals.append(animal_v)
	# Build a separate record for the native-only comparison. Do not mutate
	# and restore the target record while retaining aliases to its typed arrays.
	var native_probe: Object = ChunkDataScript.new(_fixture_chunk)
	native_probe.set("fauna_animals", native_animals.duplicate())
	var native_signature: String = FaunaEcologyScript.signature(native_probe)
	var continuous_signature: String = FaunaEcologyScript.signature(continuous)
	var native_rows: Array = _fauna_signature_rows(native_animals)
	var continuous_rows: Array = _fauna_signature_rows(continuous.get("fauna_animals") as Array)
	var first_difference: String = ""
	for row_index in mini(native_rows.size(), continuous_rows.size()):
		if str(native_rows[row_index]) != str(continuous_rows[row_index]):
			first_difference = "row[%d] target=%s continuous=%s" % [
				row_index, str(native_rows[row_index]), str(continuous_rows[row_index])]
			break
	if first_difference == "" and native_rows.size() != continuous_rows.size():
		first_difference = "row_count target=%d continuous=%d" % [
			native_rows.size(), continuous_rows.size()]
	var native_rows_text: String = ""
	for row in native_rows:
		native_rows_text += str(row) + "\n"
	var continuous_rows_text: String = ""
	for row in continuous_rows:
		continuous_rows_text += str(row) + "\n"
	_check("migrant_does_not_change_native_baseline_replay",
		native_rows_text == continuous_rows_text,
		"native_hash=%s continuous_hash=%s counts=%d/%d first=%s rows_equal=%s" % [
			native_signature.substr(0, 12), continuous_signature.substr(0, 12),
			native_animals.size(), (continuous.get("fauna_animals") as Array).size(),
			first_difference, str(native_rows_text == continuous_rows_text)])

	FaunaEcologyScript.advance(target, arrival + FaunaEcologyScript.SLICE_SECONDS, seed, ctx)
	landed = _find_animal_in_chunk(target, migrant_id)
	_check("migrant_resumes_after_arrival",
		not landed.is_empty()
		and absf(float(landed.get("age", -1.0)) - 1010.0) < 0.001
		and absf(float(landed.get("updated", -1.0)) - (arrival + FaunaEcologyScript.SLICE_SECONDS)) < 0.001,
		"age=%s updated=%s" % [str(landed.get("age", -1.0)), str(landed.get("updated", -1.0))])


# PR #83 review: a resident destination may already be ahead of a newly
# observed source. The source must catch up before ownership moves, while the
# destination's native population and cursor remain untouched.
func _test_migrant_ahead_destination() -> void:
	await _prepare_clear_chunk()
	var source_chunk: Vector2i = _fixture_chunk
	var source_key: String = CoordsScript.chunk_key(source_chunk)
	var target_chunk: Vector2i = source_chunk + Vector2i(1, 0)
	if CoordsScript.chunk_key(target_chunk) < source_key:
		target_chunk = source_chunk + Vector2i(-1, 0)
	var target_active: bool = await _wait_active(target_chunk)
	_check("migrant_ahead_target_active_and_sorted",
		target_active and CoordsScript.chunk_key(target_chunk) > source_key,
		"source=%s target=%s active=%s" % [
			source_key, CoordsScript.chunk_key(target_chunk), str(target_active)])
	if not target_active:
		return

	# Run a small synthetic time window directly through the real streamer's
	# chunk-tick path. This avoids fast-forwarding every unrelated active chunk
	# and leaving their fauna cursors behind their plant channels.
	const TEST_NOW: float = 120.0
	const SOURCE_CURSOR: float = 0.0
	const TARGET_CURSOR: float = 100.0
	var source_origin: Vector2i = CoordsScript.chunk_to_world_origin(source_chunk)
	var target_origin: Vector2i = CoordsScript.chunk_to_world_origin(target_chunk)
	var direction: int = 1 if target_chunk.x > source_chunk.x else -1
	var source_edge_x: int = 31 if direction > 0 else 0
	var target_edge_x: int = 0 if direction > 0 else 31
	var source_probe_tile: Vector2i = source_origin + Vector2i(source_edge_x, 16)
	var target_probe_tile: Vector2i = target_origin + Vector2i(target_edge_x, 16)
	var native_tile: Vector2i = target_origin + Vector2i(20, 20)

	var source: Object = _controller.call("debug_ecology_chunk", source_probe_tile)
	var target: Object = _controller.call("debug_ecology_chunk", target_probe_tile)
	if source == null or target == null:
		_check("migrant_ahead_chunks_resolved", false)
		return
	var streamer: Object = _controller.get("_streamer") as Object
	var pair: Array = _find_migrant_ahead_food_pair(target, direction, 16)
	_check("migrant_ahead_fixture_has_two_historical_food_cells",
		pair.size() == 2, str(pair))
	if pair.size() != 2:
		return
	var across_tile: Vector2i = pair[0] as Vector2i
	var food_tile: Vector2i = pair[1] as Vector2i
	var border_tile: Vector2i = across_tile - Vector2i(direction, 0)
	# Snapshot both live chunk records: this is a focused regression fixture and
	# must not alter the running world after the assertion.
	var saved_source_fauna: Array = (source.get("fauna_animals") as Array).duplicate(true)
	var saved_target_fauna: Array = (target.get("fauna_animals") as Array).duplicate(true)
	var saved_source_cursor: float = float(source.get("fauna_next_update"))
	var saved_target_cursor: float = float(target.get("fauna_next_update"))
	var saved_source_plant_cursor: float = float(source.plant_next_slice)
	var saved_source_tiles: PackedByteArray = (source.tiles as PackedByteArray).duplicate()
	var saved_target_tiles: PackedByteArray = (target.tiles as PackedByteArray).duplicate()
	var saved_target_plant_type: PackedByteArray = (target.plant_type as PackedByteArray).duplicate()
	var saved_target_plant_biomass: PackedFloat32Array = (target.plant_biomass as PackedFloat32Array).duplicate()
	var saved_target_plant_flags: PackedByteArray = (target.plant_flags as PackedByteArray).duplicate()
	var saved_target_plant_updated: PackedFloat32Array = (target.plant_updated as PackedFloat32Array).duplicate()
	var saved_target_corruption: PackedByteArray = (target.corruption as PackedByteArray).duplicate()
	var saved_target_plant_cursor: float = float(target.plant_next_slice)
	var saved_source_modified: bool = bool(source.get("modified"))
	var saved_target_modified: bool = bool(target.get("modified"))
	var saved_source_dirty: bool = bool(source.get("ecology_dirty"))
	var saved_target_dirty: bool = bool(target.get("ecology_dirty"))
	var saved_source_events: Array = (source.get("plant_history_events") as Array).duplicate(true)
	var saved_target_events: Array = (target.get("plant_history_events") as Array).duplicate(true)
	var saved_source_sequence: int = int(source.get("plant_history_next_sequence"))
	var saved_target_sequence: int = int(target.get("plant_history_next_sequence"))
	var saved_source_history_checkpoint: float = float(source.get("plant_history_checkpoint_time"))
	var saved_target_history_checkpoint: float = float(target.get("plant_history_checkpoint_time"))
	# The test temporarily replaces both journals. Preserve the slot-level page
	# manifests too: pending arrays may begin after archived sequence ranges.
	var source_archive: Object = source.get("_plant_history_archive_source") as Object
	var target_archive: Object = target.get("_plant_history_archive_source") as Object
	var saved_source_manifest: Dictionary = {}
	var saved_target_manifest: Dictionary = {}
	if source_archive != null:
		saved_source_manifest = source_archive.call("manifest_snapshot") as Dictionary
	if target_archive != null and target_archive != source_archive:
		saved_target_manifest = target_archive.call("manifest_snapshot") as Dictionary
	_set_terrain(border_tile, PlantTypesScript.TERRAIN_GRASS)
	_set_terrain(across_tile, PlantTypesScript.TERRAIN_GRASS)
	_set_terrain(food_tile, PlantTypesScript.TERRAIN_GRASS)
	for tile in [across_tile, food_tile]:
		var local: Vector2i = CoordsScript.world_to_local_tile(tile)
		target.corruption[local.y * CoordsScript.CHUNK_SIZE + local.x] = 0
	var source_history_seeded: bool = _seed_history_fixture_plants(source, [])
	var target_history_seeded: bool = _seed_history_fixture_plants(
		target, [across_tile, food_tile])
	_check("migrant_ahead_fixture_history_seeded",
		source_history_seeded and target_history_seeded,
		"source=%s target=%s across=%s food=%s" % [
			str(source_history_seeded), str(target_history_seeded),
			str(across_tile), str(food_tile)])
	var across_local: Vector2i = CoordsScript.world_to_local_tile(across_tile)
	var across_idx: int = across_local.y * CoordsScript.CHUNK_SIZE + across_local.x
	# Let the migrant eat from the adjacent baseline cell at t=10, then remove
	# it at t=15 so its t=20 decision targets the deeper patch and tests the
	# destination cursor wait rather than grazing the same edge indefinitely.
	var edge_clear: Dictionary = target.call("record_plant_history_event", 15.0,
		across_idx, PlantEcologyScript.HISTORY_CLEAR, 0.0, false)
	_check("migrant_ahead_fixture_edge_clear_journaled",
		bool(edge_clear.get("ok", false)), str(edge_clear))
	source.call("fauna_clear")
	target.call("fauna_clear")
	source.set("fauna_next_update", SOURCE_CURSOR)
	target.set("fauna_next_update", TARGET_CURSOR)

	var native_id: String = _id_for(native_tile, 94)
	var migrant_id: String = _id_for(border_tile, 95)
	var native_placed: bool = bool(_controller.call("debug_set_animal", native_tile, native_id,
		FaunaTypesScript.HERBIVORE, FaunaTypesScript.SEX_FEMALE, 2000.0, 0.0, 1.0))
	# The migrant must actually seek the food patch across the border. A
	# hunger value of zero is fully fed, so its deterministic idle roaming did
	# not exercise the arrival-time gate in the previous fixture.
	var migrant_placed: bool = bool(_controller.call("debug_set_animal", border_tile, migrant_id,
		FaunaTypesScript.HERBIVORE, FaunaTypesScript.SEX_MALE, 1000.0, 95.0, 1.0))
	var native: Dictionary = _find_animal_in_chunk(target, native_id)
	var migrant: Dictionary = _find_animal_in_chunk(source, migrant_id)
	if not native.is_empty():
		native["updated"] = TARGET_CURSOR
	if not migrant.is_empty():
		migrant["updated"] = SOURCE_CURSOR
	_check("migrant_ahead_fixture_clocks_and_animals",
		native_placed and migrant_placed
		and absf(float(source.get("fauna_next_update")) - SOURCE_CURSOR) < 0.001
		and absf(float(target.get("fauna_next_update")) - TARGET_CURSOR) < 0.001
		and absf(float(migrant.get("updated", -1.0)) - SOURCE_CURSOR) < 0.001
		and absf(float(native.get("updated", -1.0)) - TARGET_CURSOR) < 0.001
		and _plant_biomass(food_tile) >= FaunaTypesScript.bite_biomass(FaunaTypesScript.HERBIVORE),
		"source=%.1f target=%.1f now=%.1f food=%.1f" % [
			float(source.get("fauna_next_update")), float(target.get("fauna_next_update")),
			TEST_NOW, _plant_biomass(food_tile)])

	var terrain_cache: Dictionary = streamer.get("_fauna_terrain_cache") as Dictionary
	var target_key: String = CoordsScript.chunk_key(target_chunk)
	var first_stats: Dictionary = streamer.call("_empty_fauna_stats", 2)
	terrain_cache.clear()
	streamer.call("_tick_fauna_chunk", source, TEST_NOW, first_stats)
	streamer.call("_tick_fauna_chunk", target, TEST_NOW, first_stats)
	var source_after_first: Dictionary = _find_animal_in_chunk(source, migrant_id)
	var source_pos_after_first: Array = source_after_first.get("pos", [])
	var waiters_after_first: Dictionary = streamer.get("_fauna_inbound_waiters") as Dictionary
	var target_waiters: Dictionary = waiters_after_first.get(target_key, {}) as Dictionary
	_check("migrant_ahead_destination_cursor_is_held",
		absf(float(target.get("fauna_next_update")) - TARGET_CURSOR) < 0.001
		and absf(float(source.get("fauna_next_update")) - 20.0) < 0.001
		and not source_after_first.is_empty()
		and target_waiters.has(source_key),
		"source_cursor=%.1f target_cursor=%.1f wait_registered=%s migrant_pos=%s hunger=%.1f moved=%s transfers=%s food=%s" % [
			float(source.get("fauna_next_update")), float(target.get("fauna_next_update")),
			str(target_waiters.has(source_key)), str(source_pos_after_first),
			float(source_after_first.get("hunger", -1.0)),
			str(first_stats.get("moved", -1)), str(first_stats.get("transfers", -1)),
			str(_controller.call("plant_info", food_tile))])

	var landed: Dictionary = {}
	# The source and destination each keep a two-slice budget. The source must
	# replay ten slices to reach the resident destination's t=100 cursor before
	# its next movement may land there; the target must never roll back.
	for pass_index in 16:
		var pass_stats: Dictionary = streamer.call("_empty_fauna_stats", 2)
		terrain_cache.clear()
		streamer.call("_tick_fauna_chunk", source, TEST_NOW, pass_stats)
		streamer.call("_tick_fauna_chunk", target, TEST_NOW, pass_stats)
		landed = _find_animal_in_chunk(target, migrant_id)
		# Landing alone is not the end of the scenario: the destination must also
		# receive its own remaining slices once the inbound wait edge clears.
		if not landed.is_empty() \
				and absf(float(target.get("fauna_next_update")) - TEST_NOW) < 0.001:
			break
	var final_cursor: float = float(target.get("fauna_next_update"))
	var expected_age: float = 1000.0 + TEST_NOW
	_check("migrant_ahead_transfer_eventually_lands",
		not landed.is_empty() and _find_animal_in_chunk(source, migrant_id).is_empty(),
		"source_cursor=%.1f target_cursor=%.1f" % [
			float(source.get("fauna_next_update")), final_cursor])
	var landed_updated: float = float(landed.get("updated", -1.0))
	_check("migrant_ahead_keeps_every_elapsed_age_slice",
		not landed.is_empty()
		and absf(float(landed.get("age", -1.0)) - expected_age) < 0.001
		and absf(float(landed.get("hunger", -1.0)) - 70.0) < 0.001
		and absf(float(landed.get("condition", -1.0)) - 0.52) < 0.001
		and landed_updated >= TEST_NOW - 0.001
		and landed_updated <= TEST_NOW + 0.0015,
		"age=%.1f/%.1f hunger=%.1f/70.0 condition=%.2f/0.52 updated=%.3f now=%.1f" % [
			float(landed.get("age", -1.0)), expected_age,
			float(landed.get("hunger", -1.0)), float(landed.get("condition", -1.0)),
			landed_updated, TEST_NOW])
	var native_after: Dictionary = _find_animal_in_chunk(target, native_id)
	_check("migrant_ahead_preserves_native_destination_history",
		absf(final_cursor - TEST_NOW) < 0.001
		and not native_after.is_empty()
		and absf(float(native_after.get("age", -1.0))
			- (2000.0 + TEST_NOW - TARGET_CURSOR)) < 0.001
		and absf(float(native_after.get("updated", -1.0)) - TEST_NOW) < 0.001,
		"cursor=%.1f native_age=%.1f native_updated=%.1f" % [
			final_cursor, float(native_after.get("age", -1.0)),
			float(native_after.get("updated", -1.0))])

	# Restore the records exactly; only the assertions above observe the fixture.
	source.set("fauna_animals", saved_source_fauna)
	target.set("fauna_animals", saved_target_fauna)
	source.set("fauna_next_update", saved_source_cursor)
	target.set("fauna_next_update", saved_target_cursor)
	source.plant_next_slice = saved_source_plant_cursor
	source.tiles = saved_source_tiles
	target.tiles = saved_target_tiles
	target.plant_type = saved_target_plant_type
	target.plant_biomass = saved_target_plant_biomass
	target.plant_flags = saved_target_plant_flags
	target.plant_updated = saved_target_plant_updated
	target.corruption = saved_target_corruption
	target.plant_next_slice = saved_target_plant_cursor
	source.set("modified", saved_source_modified)
	target.set("modified", saved_target_modified)
	source.set("ecology_dirty", saved_source_dirty)
	target.set("ecology_dirty", saved_target_dirty)
	source.set("plant_history_next_sequence", saved_source_sequence)
	target.set("plant_history_next_sequence", saved_target_sequence)
	source.set("plant_history_checkpoint_time", saved_source_history_checkpoint)
	target.set("plant_history_checkpoint_time", saved_target_history_checkpoint)
	var source_events: Array = source.get("plant_history_events") as Array
	source_events.clear()
	for event_v in saved_source_events:
		source_events.append((event_v as Dictionary).duplicate(true))
	var target_events: Array = target.get("plant_history_events") as Array
	target_events.clear()
	for event_v in saved_target_events:
		target_events.append((event_v as Dictionary).duplicate(true))
	var archive_restore_ok: bool = true
	if source_archive != null:
		archive_restore_ok = bool(source_archive.call("replace_manifest", saved_source_manifest))
	if target_archive != null and target_archive != source_archive:
		archive_restore_ok = bool(target_archive.call("replace_manifest", saved_target_manifest)) and archive_restore_ok
	_check("migrant_ahead_history_archive_state_restored", archive_restore_ok,
		"source=%s target=%s" % [str(source_archive != null), str(target_archive != null)])
	(streamer.get("_fauna_history_by_chunk") as Dictionary).clear()
	(streamer.get("_ecology_history_by_chunk") as Dictionary).clear()
	var plant_view: Object = streamer.get("_plant_view") as Object
	if plant_view != null and plant_view.has_method("apply_chunk"):
		plant_view.call("apply_chunk", target)
	var inbound_waiters: Dictionary = streamer.get("_fauna_inbound_waiters") as Dictionary
	inbound_waiters.erase(target_key)
	terrain_cache.clear()
	streamer.call("refresh_fauna_tile", border_tile)
	streamer.call("refresh_fauna_tile", across_tile)
	streamer.call("refresh_fauna_tile", native_tile)


# 8. unload / reload and cache eviction
# --------------------------------------------------------------------------

func _test_unload_reload() -> void:
	await _prepare_clear_chunk()
	# A real population, advanced on the live path, then unloaded by walking the
	# camera away and loaded again. Identity and body state must be unchanged.
	_controller.call("debug_move_camera", _tile_center(_fixture_center()))
	var loaded: bool = await _wait_active(_fixture_chunk)
	_check("reload_chunk_active_before", loaded, "")
	var center: Vector2i = _fixture_center()
	_seed_food_patch(center, 3, 18.0)
	_controller.call("debug_set_animal", center, _id_for(center, 55), FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_FEMALE, 1000.0, 10.0, 1.0)
	_controller.call("debug_set_animal", center + Vector2i(1, 0), _id_for(center + Vector2i(1, 0), 56),
		FaunaTypesScript.HERBIVORE, FaunaTypesScript.SEX_MALE, 1000.0, 10.0, 1.0)
	_controller.call("debug_advance_fauna", FaunaEcologyScript.SLICE_SECONDS * 2.0, true)
	await _wait_frames(2)
	var chunk: Object = _controller.call("debug_ecology_chunk", _fixture_center())
	var signature_before: String = FaunaEcologyScript.signature(chunk)
	var cursor_before: float = float(chunk.get("fauna_next_update"))
	var count_before: int = FaunaEcologyScript.count(chunk)
	_check("reload_population_present", count_before > 0, "count=%d" % count_before)

	# Unload: move the camera far enough that the fixture leaves the radius.
	_controller.call("debug_move_camera", _tile_center(_fixture_center() + Vector2i(400, 400)))
	var unloaded: bool = await _wait_until(
		func() -> bool: return not bool(_controller.call("chunk_active", _fixture_chunk)), 600)
	_check("unload_chunk_left_active_set", unloaded, "chunk=%s" % str(_fixture_chunk))

	_controller.call("debug_move_camera", _tile_center(_fixture_center()))
	var reloaded: bool = await _wait_active(_fixture_chunk)
	_check("reload_chunk_active_again", reloaded, "")
	await _wait_frames(3)
	var again: Object = _controller.call("debug_ecology_chunk", _fixture_center())
	_check("reload_keeps_population_identity",
		again != null and FaunaEcologyScript.signature(again) == signature_before,
		"before=%s" % signature_before.substr(0, 8))
	_check("reload_keeps_cursor",
		again != null and absf(float(again.get("fauna_next_update")) - cursor_before) < 0.001,
		"before=%.1f after=%.1f" % [cursor_before,
			0.0 if again == null else float(again.get("fauna_next_update"))])
	_check("reload_does_not_refill",
		again != null and FaunaEcologyScript.count(again) == count_before,
		"count=%d before=%d" % [0 if again == null else FaunaEcologyScript.count(again), count_before])


# --------------------------------------------------------------------------
# 9. "simulated, zero animals" is a persisted fact
# --------------------------------------------------------------------------

func _test_zero_population_persistence() -> void:
	await _prepare_clear_chunk()
	var tile: Vector2i = _fixture_center()
	# Empty the chunk, but keep the "already simulated" cursor: a chunk that died
	# out must never grow a fresh baseline on the next load.
	_controller.call("debug_clear_fauna", tile)
	_controller.call("debug_advance_fauna", FaunaEcologyScript.SLICE_SECONDS, true)
	await _wait_frames(2)
	var chunk: Object = _controller.call("debug_ecology_chunk", tile)
	_check("zero_population_is_simulated", FaunaEcologyScript.count(chunk) == 0
		and bool(chunk.call("fauna_simulated")), "cursor=%.1f" % float(chunk.get("fauna_next_update")))
	var record: Dictionary = chunk.call("serialize_ecology")
	_check("zero_population_payload_carries_cursor",
		(record.get("fauna", {}) as Dictionary).has("next_update")
		and float((record.get("fauna", {}) as Dictionary).get("next_update", -1.0)) >= 0.0,
		str((record.get("fauna", {}) as Dictionary).get("next_update")))
	var probe: Object = ChunkDataScript.new(_fixture_chunk)
	_check("zero_population_roundtrip",
		bool(probe.call("deserialize_ecology", record, false, -1.0, 0, false, _fixture_chunk))
		and FaunaEcologyScript.count(probe) == 0
		and bool(probe.call("fauna_simulated")), "count=0 simulated")
	# Serving the same chunk again must not resurrect a herd.
	FaunaEcologyScript.advance(probe, float(probe.get("fauna_next_update")) + 60.0,
		CoordsScript.SEED, {"seed": CoordsScript.SEED})
	_check("zero_population_does_not_respawn",
		FaunaEcologyScript.count(probe) == 0, "count=%d" % FaunaEcologyScript.count(probe))
	# A "never simulated" record must still grow its baseline (sanity: the rule is
	# about the cursor, not about "empty means never simulated").
	var never: Object = GeneratorScript.generate(_fixture_chunk)
	never.fauna_next_update = -1.0
	FaunaEcologyScript.advance(never, 100.0, CoordsScript.SEED, {"seed": CoordsScript.SEED})
	_check("never_simulated_still_gets_baseline",
		FaunaEcologyScript.count(never) > 0 and bool(never.call("fauna_simulated")),
		"count=%d" % FaunaEcologyScript.count(never))
	# The payload refuses a record that carries animals but no cursor: "never
	# simulated" may not coexist with a herd, or a reload would re-derive it.
	var populated: Object = GeneratorScript.generate(_fixture_chunk)
	FaunaEcologyScript.baseline_animals(populated, CoordsScript.SEED)
	populated.set("fauna_next_update", 40.0)
	var broken: Dictionary = populated.call("serialize_ecology")
	(broken["fauna"] as Dictionary)["next_update"] = -1.0
	var animals: Array = ((broken.get("fauna", {}) as Dictionary).get("animals", []) as Array)
	_check("payload_rejects_animals_without_cursor",
		not animals.is_empty() and not bool(ChunkDataScript.new(_fixture_chunk).call(
			"deserialize_ecology", broken, false, -1.0, 0, false, _fixture_chunk)),
		"animals=%d" % animals.size())
	# A fauna cursor later than the save's world clock is corrupt: accepting it
	# would suppress catch-up until the clock eventually reached that future.
	var future_cursor: Dictionary = populated.call("serialize_ecology")
	(future_cursor["fauna"] as Dictionary)["next_update"] = 40.0
	_check("payload_rejects_fauna_cursor_after_saved_world_time",
		not bool(ChunkDataScript.new(_fixture_chunk).call(
			"deserialize_ecology", future_cursor, false, 30.0, 0, false, _fixture_chunk)),
		"fauna cursor=40 saved world time=30")
	# A half record (fauna block in a pre-fauna root) is refused too.
	var half: Dictionary = populated.call("serialize_ecology")
	_check("payload_rejects_fauna_under_legacy_root",
		not bool(ChunkDataScript.new(_fixture_chunk).call(
			"deserialize_ecology", half, false, -1.0, 0, true, _fixture_chunk)),
		"legacy root + fauna block")
	# And a current root without the block is a broken save, not an empty herd.
	var missing: Dictionary = populated.call("serialize_ecology")
	missing.erase("fauna")
	_check("payload_rejects_missing_fauna_under_current_root",
		not bool(ChunkDataScript.new(_fixture_chunk).call(
			"deserialize_ecology", missing, false, -1.0, 0, false, _fixture_chunk)),
		"current root, no block")


# --------------------------------------------------------------------------
# 10. save / load and slot isolation
# --------------------------------------------------------------------------

func _test_save_load_and_slot_isolation() -> void:
	await _prepare_clear_chunk()
	_controller.call("debug_move_camera", _tile_center(_fixture_center()))
	await _wait_active(_fixture_chunk)
	var tile: Vector2i = _fixture_center()
	_seed_food_patch(tile, 2, 12.0)
	_controller.call("debug_set_animal", tile, _id_for(tile, 61), FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_FEMALE, 1000.0, 10.0, 1.0)
	_controller.call("debug_advance_fauna", FaunaEcologyScript.SLICE_SECONDS, true)
	await _wait_frames(2)
	var chunk: Object = _controller.call("debug_ecology_chunk", tile)
	var saved_ids: Array = _population_ids(_fixture_chunk)
	var saved_signature: String = FaunaEcologyScript.signature(chunk)
	var saved_biomass: float = _plant_biomass(tile)

	# Pause the clock around the round trip: plant growth is a live process, and
	# an exact biomass comparison would otherwise measure elapsed frames rather
	# than the saved ecology state.
	_controller.call("set_simulation_paused", true)
	_check("slot_save_ok", bool(_controller.call("save_slot", SLOT_MAIN)),
		str(_controller.call("last_save_error")))
	var root: Dictionary = _read_slot_root(SLOT_MAIN)
	_check("save_root_has_fauna_marker",
		int(root.get("fauna_version", -1)) == FaunaEcologyScript.SCHEMA_VERSION,
		"fauna_version=%s" % str(root.get("fauna_version", "missing")))
	_check("save_chunk_has_fauna_block",
		_chunk_has_fauna_block(root, _fixture_chunk), "chunk=%s" % str(_fixture_chunk))

	# Load the very same slot in this process: the population must be identical,
	# not merely non-empty.
	_diagnose_saved_ecology(root)
	var loaded: Dictionary = _controller.call("load_slot", SLOT_MAIN)
	_check("slot_load_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	# Slot adoption resets the player pause state. Freeze the newly loaded world
	# again before waiting for its chunk to stream in, so this check compares the
	# saved snapshot rather than three frames of legitimate post-load growth.
	_controller.call("set_simulation_paused", true)
	await _wait_frames(3)
	await _wait_active(_fixture_chunk)
	var after: Object = _controller.call("debug_ecology_chunk", tile)
	_check("save_load_keeps_signature",
		after != null and FaunaEcologyScript.signature(after) == saved_signature,
		"before=%s" % saved_signature.substr(0, 8))
	_check("save_load_keeps_ids", _population_ids(_fixture_chunk) == saved_ids,
		"ids=%d" % _population_ids(_fixture_chunk).size())
	_check("save_load_keeps_plant_biomass",
		absf(_plant_biomass(tile) - saved_biomass) < 0.001,
		"%.2f vs %.2f" % [_plant_biomass(tile), saved_biomass])
	_check("save_load_reports_current_fauna_marker",
		int(loaded.get("fauna_version", -1)) == FaunaEcologyScript.SCHEMA_VERSION
		and not bool(loaded.get("legacy_fauna", true)),
		"legacy_fauna=%s" % str(loaded.get("legacy_fauna")))
	_controller.call("set_simulation_paused", false)
	await _wait_frames(2)

	# Slot isolation: a different slot has its own population, and switching must
	# not borrow the first one's animals.
	_check("isolation_cold_start", bool(_controller.call("start_new_world", SLOT_ISO_B)),
		str(_controller.call("last_save_error")))
	await _wait_frames(2)
	_controller.call("debug_move_camera", _tile_center(_fixture_center()))
	await _wait_active(_fixture_chunk)
	await _prepare_clear_chunk()
	_controller.call("debug_set_animal", tile, _id_for(tile, 62), FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_MALE, 1000.0, 0.0, 1.0)
	await _wait_frames(2)
	_check("isolation_b_save_ok", bool(_controller.call("save_slot", SLOT_ISO_B)),
		str(_controller.call("last_save_error")))
	var b_ids: Array = _population_ids(_fixture_chunk)
	var switched: Dictionary = _controller.call("load_slot", SLOT_MAIN)
	await _wait_frames(3)
	await _wait_active(_fixture_chunk)
	var a_ids_again: Array = _population_ids(_fixture_chunk)
	_check("isolation_switches_world",
		bool(switched.get("ok", false)) and not b_ids.is_empty()
		and a_ids_again != b_ids and a_ids_again == saved_ids,
		"a=%d b=%d" % [a_ids_again.size(), b_ids.size()])


# --------------------------------------------------------------------------
# 11. fog: VISIBLE / EXPLORED / UNEXPLORED
# --------------------------------------------------------------------------

func _test_fog_boundaries() -> void:
	await _prepare_clear_chunk()
	var tile: Vector2i = _fixture_center()
	# Vision is the union of the colonists' positions, not the camera: the
	# observer has to actually stand on the tile, otherwise the whole fog test
	# measures an empty circle and every state stays UNEXPLORED.
	_controller.call("teleport_colonist", 0, _tile_center(tile))
	await _wait_frames(6)
	_controller.call("debug_set_animal", tile, _id_for(tile, 71), FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_MALE, 1000.0, 0.0, 1.0)
	await _wait_frames(6)
	var state: int = int(_controller.call("fog_state_at", tile))
	_check("fog_tile_is_visible", state == ExplorationScript.VISIBLE, "state=%d" % state)
	_check("fog_visible_draws_live_animal",
		str(_controller.call("rendered_fauna_kind", tile)) == "male",
		str(_controller.call("rendered_fauna_kind", tile)))
	var remembered: Dictionary = _controller.call("remembered_fauna", tile)
	_check("fog_visible_records_memory", bool(remembered.get("known", false))
		and int(remembered.get("species", 0)) == FaunaTypesScript.HERBIVORE, str(remembered))

	# Remove the animal while it is visible: the live layer must stop drawing it,
	# and the remembered observation must stay what the player last saw.
	_controller.call("debug_remove_animal", _id_for(tile, 71))
	await _wait_frames(4)
	_check("fog_visible_removal_stops_drawing",
		str(_controller.call("rendered_fauna_kind", tile)) == "none",
		str(_controller.call("rendered_fauna_kind", tile)))

	# Walk away: the tile becomes EXPLORED. It must show the remembered animal,
	# dimmed, and must never be refreshed from the hidden chunk.
	_controller.call("debug_set_animal", tile, _id_for(tile, 72), FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_FEMALE, 1000.0, 0.0, 1.0)
	await _wait_frames(6)
	_check("fog_reinserved_draws_live",
		str(_controller.call("rendered_fauna_kind", tile)) == "female",
		str(_controller.call("rendered_fauna_kind", tile)))
	# Walk away: leave the tile out of sight AND out of residency. Both matter --
	# an explored cell must be painted from memory, and an unloaded chunk is the
	# only way to prove the layer is not reading a hidden live record.
	var far: Vector2i = tile + Vector2i(400, 400)
	_controller.call("teleport_colonist", 0, _tile_center(far))
	_controller.call("debug_move_camera", _tile_center(far))
	var explored: bool = await _wait_until(
		func() -> bool: return int(_controller.call("fog_state_at", tile)) == ExplorationScript.EXPLORED, 600)
	_check("fog_tile_becomes_explored", explored, "state=%d" % int(_controller.call("fog_state_at", tile)))
	var unloaded: bool = await _wait_until(
		func() -> bool: return not bool(_controller.call("chunk_active", _fixture_chunk)), 600)
	_check("fog_explored_chunk_unloaded", unloaded, "chunk=%s" % str(_fixture_chunk))
	await _wait_frames(3)
	_check("fog_explored_draws_memory_dimmed",
		str(_controller.call("rendered_fauna_kind", tile)) == "dim_female",
		str(_controller.call("rendered_fauna_kind", tile)))

	# While the tile is hidden there is NO live read available, yet the dim marker
	# is still drawn: that is exactly the boundary -- the layer draws from memory,
	# never from a hidden chunk.
	var live_read: Dictionary = _controller.call("fauna_info", tile)
	_check("fog_explored_has_no_live_read", not bool(live_read.get("available", true)),
		str(live_read))
	_check("fog_explored_memory_survives_without_live_data",
		bool((_controller.call("remembered_fauna", tile) as Dictionary).get("known", false))
		and str(_controller.call("rendered_fauna_kind", tile)) == "dim_female",
		str(_controller.call("rendered_fauna_kind", tile)))

	# UNEXPLORED: a cell nobody has seen draws nothing at all.
	var unseen: Vector2i = _find_unexplored_tile()
	_check("fog_unexplored_draws_nothing",
		int(_controller.call("fog_state_at", unseen)) == ExplorationScript.UNEXPLORED
		and str(_controller.call("rendered_fauna_kind", unseen)) == "none",
		"tile=%s" % str(unseen))


# --------------------------------------------------------------------------
# 12. pause and no offline simulation
# --------------------------------------------------------------------------

func _test_pause_and_no_offline_simulation() -> void:
	await _prepare_clear_chunk()
	var tile: Vector2i = _fixture_center()
	_controller.call("debug_set_animal", tile, _id_for(tile, 81), FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_FEMALE, 1000.0, 20.0, 1.0)
	await _wait_frames(2)
	_controller.call("debug_advance_fauna", FaunaEcologyScript.SLICE_SECONDS, true)
	var chunk: Object = _controller.call("debug_ecology_chunk", tile)
	var cursor_before: float = float(chunk.get("fauna_next_update"))
	var hunger_before: float = float((_controller.call("fauna_info", tile) as Dictionary).get("hunger", -1.0))
	var time_before: float = float(_controller.call("simulation_time"))

	# Pause and let real frames pass: nothing may advance, not even by one slice.
	_controller.call("set_simulation_paused", true)
	await _wait_frames(30)
	var cursor_paused: float = float((_controller.call("debug_ecology_chunk", tile) as Object).get("fauna_next_update"))
	var hunger_paused: float = float((_controller.call("fauna_info", tile) as Dictionary).get("hunger", -1.0))
	_check("pause_freezes_world_time",
		absf(float(_controller.call("simulation_time")) - time_before) < 0.0001,
		"%.2f" % float(_controller.call("simulation_time")))
	_check("pause_freezes_animal_cursor", absf(cursor_paused - cursor_before) < 0.0001,
		"%.1f vs %.1f" % [cursor_paused, cursor_before])
	_check("pause_freezes_hunger", absf(hunger_paused - hunger_before) < 0.0001,
		"%.2f vs %.2f" % [hunger_paused, hunger_before])
	_controller.call("set_simulation_paused", false)
	await _wait_frames(2)

	# A very long gap (as if the game had been closed) is paid back in bounded
	# slices. It must never jump the cursor to `now`: that used to collapse a long
	# unload into hunger-only aging and skipped every birth and bite. The remaining
	# slices stay as an observable, persisted backlog.
	var far: Object = GeneratorScript.generate(_fixture_chunk)
	far.call("fauna_clear")
	far.set("fauna_next_update", 100.0)
	var far_start: float = 100.0 + FaunaEcologyScript.MAX_FINE_WINDOW + 400.0
	var far_bytes: String = FaunaEcologyScript.signature(far)
	var far_result: Dictionary = FaunaEcologyScript.advance(far, far_start,
		CoordsScript.SEED, {"seed": CoordsScript.SEED})
	_check("offline_gap_uses_bounded_catch_up",
		int(far_result.get("slices", 0)) == FaunaEcologyScript.MAX_SLICES_PER_TICK
		and int(far_result.get("coarse_slices", 0)) == 0
		and int(far_result.get("backlog", 0)) > 0,
		"slices=%d backlog=%d coarse=%d" % [int(far_result.get("slices", 0)),
			int(far_result.get("backlog", 0)), int(far_result.get("coarse_slices", 0))])
	_check("offline_gap_does_not_refill_population",
		FaunaEcologyScript.count(far) == 0
		and absf(float(far.get("fauna_next_update")) - 120.0) < 0.001,
		"count=%d cursor=%.1f" % [FaunaEcologyScript.count(far),
			float(far.get("fauna_next_update"))])
	_check("offline_gap_changes_state_only_by_time",
		FaunaEcologyScript.signature(far) == far_bytes
		and float(far.get("fauna_next_update")) < far_start,
		"empty state kept, cursor=%.1f < now=%.1f" % [float(far.get("fauna_next_update")), far_start])


# --------------------------------------------------------------------------
# 12b. long unload: bounded replay keeps grazing, breeding and death
# --------------------------------------------------------------------------

func _add_standalone_animal(data: Object, tile: Vector2i, ordinal: int, sex: int,
		age: float, hunger: float) -> void:
	data.call("fauna_append", {
		"id": FaunaEcologyScript.animal_id(FaunaTypesScript.HERBIVORE,
			tile.x, tile.y, 0, ordinal),
		"species": FaunaTypesScript.HERBIVORE,
		"sex": sex,
		"age": age,
		"pos": [tile.x, tile.y],
		"hunger": hunger,
		"condition": FaunaTypesScript.CONDITION_LIMIT,
		"phase": FaunaTypesScript.PHASE_IDLE,
		"breed_started": 0.0,
		"partner": "",
		"cooldown_until": 0.0,
		"updated": 0.0,
	})


func _feed_standalone(data: Object, center: Vector2i, radius: int, biomass: float) -> void:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(data.coord)
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var local: Vector2i = CoordsScript.world_to_local_tile(center + Vector2i(dx, dy))
			if local.x < 0 or local.y < 0 or local.x >= CoordsScript.CHUNK_SIZE \
					or local.y >= CoordsScript.CHUNK_SIZE:
				continue
			var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
			data.plant_type[idx] = PlantTypesScript.WILD
			data.plant_biomass[idx] = biomass
			data.plant_updated[idx] = 0.0


func _make_unload_chunk(seed: int, center: Vector2i, fed: bool) -> Object:
	var data: Object = GeneratorScript.generate(_fixture_chunk, seed)
	data.call("fauna_clear")
	data.set("fauna_next_update", 100.0)
	if fed:
		_feed_standalone(data, center, 3, 500.0)
	else:
		# A generated chunk already carries plants: a starvation fixture must
		# remove them or it is not a starvation fixture at all.
		for idx in PlantEcologyScript.CELL_COUNT:
			data.plant_type[idx] = PlantTypesScript.NONE
			data.plant_biomass[idx] = 0.0
			data.plant_flags[idx] = 0
			data.plant_updated[idx] = 0.0
	_add_standalone_animal(data, center, 900701, FaunaTypesScript.SEX_FEMALE, 1000.0, 0.0)
	_add_standalone_animal(data, center + Vector2i(1, 0), 900702,
		FaunaTypesScript.SEX_MALE, 1000.0, 0.0)
	return data


func _test_long_unload_ecology() -> void:
	var seed: int = CoordsScript.SEED
	var center: Vector2i = _fixture_center() + Vector2i(-4, -4)
	var ctx: Dictionary = {"seed": seed, "terrain_at": Callable(self, "_ctx_terrain")}
	var now: float = 500.0

	# A chunk unloaded for 400 s must pay back two slices this tick and keep the
	# rest as an explicit backlog. It must not jump its cursor to `now`.
	var fed: Object = _make_unload_chunk(seed, center, true)
	var biomass_before: float = 0.0
	for idx in PlantEcologyScript.CELL_COUNT:
		biomass_before += float(fed.plant_biomass[idx])
	var first: Dictionary = FaunaEcologyScript.advance(fed, now, seed, ctx)
	_check("long_unload_bounded_with_backlog",
		int(first.get("slices", 0)) == FaunaEcologyScript.MAX_SLICES_PER_TICK
		and int(first.get("coarse_slices", 0)) == 0
		and int(first.get("backlog", 0)) > 0
		and absf(float(fed.get("fauna_next_update")) - 120.0) < 0.001,
		"slices=%d backlog=%d cursor=%.1f" % [int(first.get("slices", 0)),
			int(first.get("backlog", 0)), float(fed.get("fauna_next_update"))])

	var born: int = 0
	var eaten: float = 0.0
	var fed_count: int = 0
	for _i in 40:
		var step: Dictionary = FaunaEcologyScript.advance(fed, now, seed, ctx)
		born += int(step.get("born", 0))
		eaten += float(step.get("biomass_eaten", 0.0))
		fed_count += int(step.get("fed", 0))
	var biomass_after: float = 0.0
	for idx in PlantEcologyScript.CELL_COUNT:
		biomass_after += float(fed.plant_biomass[idx])
	_check("long_unload_grazes_real_plants",
		eaten > 0.0 and biomass_after < biomass_before - 0.001
		and biomass_before - biomass_after >= eaten - 0.001,
		"eaten=%.1f biomass=%.1f->%.1f" % [eaten, biomass_before, biomass_after])
	_check("long_unload_breeds_after_gap", born > 0 and fed_count > 0,
		"born=%d fed=%d" % [born, fed_count])
	_check("long_unload_drains_backlog",
		int((FaunaEcologyScript.advance(fed, now, seed, ctx)).get("backlog", 0)) == 0
		and absf(float(fed.get("fauna_next_update")) - now) < 0.001,
		"cursor=%.1f" % float(fed.get("fauna_next_update")))

	# No food at all: the same bounded replay must still starve and reap.
	var hungry: Object = _make_unload_chunk(seed, center, false)
	var hungry_animals: Array = hungry.get("fauna_animals") as Array
	(hungry_animals[0] as Dictionary)["hunger"] = 60.0
	var died: int = 0
	for _i in 40:
		died += int((FaunaEcologyScript.advance(hungry, now, seed, ctx)).get("died", 0))
	_check("long_unload_starves_without_food",
		died > 0 and FaunaEcologyScript.count(hungry) == 0,
		"died=%d count=%d" % [died, FaunaEcologyScript.count(hungry)])

	# Same seed, same slice sequence: continuous observation and a single long
	# unload must converge to byte-identical ecology state.
	var continuous: Object = _make_unload_chunk(seed, center, true)
	var replayed: Object = _make_unload_chunk(seed, center, true)
	for i in 40:
		FaunaEcologyScript.advance(continuous, 100.0 + float(i + 1) * FaunaEcologyScript.SLICE_SECONDS,
			seed, ctx)
	for _i in 40:
		FaunaEcologyScript.advance(replayed, now, seed, ctx)
	_check("long_unload_matches_continuous",
		FaunaEcologyScript.signature(continuous) == FaunaEcologyScript.signature(replayed)
		and absf(float(continuous.get("fauna_next_update"))
			- float(replayed.get("fauna_next_update"))) < 0.001,
		"counts=%d/%d cursor=%.1f/%.1f" % [FaunaEcologyScript.count(continuous),
			FaunaEcologyScript.count(replayed), float(continuous.get("fauna_next_update")),
			float(replayed.get("fauna_next_update"))])


# --------------------------------------------------------------------------
# 13. existing ecology regressions still hold
# --------------------------------------------------------------------------

func _test_existing_regressions() -> void:
	await _prepare_clear_chunk()
	_controller.call("debug_move_camera", _tile_center(_fixture_center()))
	await _wait_active(_fixture_chunk)
	var tile: Vector2i = _fixture_center()
	# Plants: growth still follows the real clock, a harvest still cuts biomass
	# and keeps roots, corruption still removes plants.
	_controller.call("debug_set_plant", tile, PlantTypesScript.WILD, 6.0, true)
	await _wait_frames(2)
	var before: float = _plant_biomass(tile)
	_controller.call("debug_advance_ecology", 60.0, true)
	var grown: float = _plant_biomass(tile)
	_check("regression_plant_grows", grown >= before, "%.2f -> %.2f" % [before, grown])
	var harvest: Dictionary = _controller.call("harvest_plant", tile, 2.0)
	_check("regression_harvest_ok", bool(harvest.get("ok", false)), str(harvest.get("reason", "")))
	_check("regression_harvest_keeps_roots",
		int(_plant_species(tile)) == PlantTypesScript.WILD, "species=%d" % _plant_species(tile))
	# Trees: a chop still removes the tree and yields real wood, not plant matter.
	var tree_tile: Vector2i = tile + Vector2i(3, 0)
	var planted_tree: bool = bool(_controller.call("debug_set_tree", tree_tile, 987654, 100))
	var chop: Dictionary = _controller.call("chop_tree", tree_tile)
	_check("regression_chop_tree_ok", planted_tree and bool(chop.get("ok", false)),
		str(chop.get("reason", "")))
	_check("regression_chop_yields_wood", int(chop.get("wood", 0)) > 0,
		"wood=%d" % int(chop.get("wood", 0)))
	# Chunks: the active set still streams and the request queue drains.
	var active: bool = await _wait_active(_fixture_chunk)
	_check("regression_chunk_streaming", active, "chunk=%s" % str(_fixture_chunk))
	# Clock: the shared clock still pauses and resumes without banking time.
	var t0: float = float(_controller.call("simulation_time"))
	_controller.call("set_simulation_paused", true)
	await _wait_frames(6)
	var t1: float = float(_controller.call("simulation_time"))
	_controller.call("set_simulation_paused", false)
	await _wait_frames(2)
	var t2: float = float(_controller.call("simulation_time"))
	_check("regression_clock_pause", absf(t1 - t0) < 0.0001 and t2 >= t1,
		"%.2f %.2f %.2f" % [t0, t1, t2])
	# Save: the world still saves and loads with the current root version.
	_check("regression_save_roundtrip", bool(_controller.call("save_slot", SLOT_MAIN)),
		str(_controller.call("last_save_error")))
	var reloaded: Dictionary = _controller.call("load_slot", SLOT_MAIN)
	_check("regression_load_roundtrip", bool(reloaded.get("ok", false)), str(reloaded.get("error", "")))


# --------------------------------------------------------------------------
# persistence fixture for the second process
# --------------------------------------------------------------------------

func _write_persist_fixture() -> void:
	# Its own world in its own slot: save_slot() to a *different* slot adopts that
	# slot's world first, which would replace exactly what this fixture is for.
	_controller.call("start_new_world", SLOT_PERSIST)
	await _wait_frames(2)
	_controller.call("debug_move_camera", _tile_center(_fixture_center()))
	await _wait_active(_fixture_chunk)
	await _prepare_clear_chunk()
	var tile: Vector2i = _fixture_center()
	# A small, exactly known population, fed and advanced so it is not a baseline.
	_seed_food_patch(tile, 3, 18.0)
	_controller.call("debug_set_animal", tile + Vector2i(-1, 0), _id_for(tile + Vector2i(-1, 0), 91),
		FaunaTypesScript.HERBIVORE, FaunaTypesScript.SEX_MALE, 1000.0, 10.0, 1.0)
	_controller.call("debug_set_animal", tile, _id_for(tile, 92), FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_FEMALE, 1000.0, 20.0, 0.9)
	_controller.call("debug_advance_fauna", FaunaEcologyScript.SLICE_SECONDS * 2.0, true)
	await _wait_frames(2)
	var chunk: Object = _controller.call("debug_ecology_chunk", tile)
	var expected: Dictionary = {
		"chunk": [_fixture_chunk.x, _fixture_chunk.y],
		"tile": [tile.x, tile.y],
		"world_time": float(_controller.call("simulation_time")),
		"cursor": float(chunk.get("fauna_next_update")),
		"signature": FaunaEcologyScript.signature(chunk),
		"count": FaunaEcologyScript.count(chunk),
		"ids": _population_ids(_fixture_chunk),
		"biomass": _chunk_biomass(_fixture_chunk),
	}
	var saved: bool = bool(_controller.call("save_slot", SLOT_PERSIST))
	_check("persist_fixture_saved", saved, str(_controller.call("last_save_error")))
	var f: FileAccess = FileAccess.open(EXPECTED_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(expected, "  "))
		f.close()
	_check("persist_expected_written", FileAccess.file_exists(EXPECTED_PATH), EXPECTED_PATH)


# --------------------------------------------------------------------------
# second process: read the fixture back
# --------------------------------------------------------------------------

func _run_persist_read() -> void:
	var f: FileAccess = FileAccess.open(EXPECTED_PATH, FileAccess.READ)
	if f == null:
		_check("persist_fixture_present", false, EXPECTED_PATH)
		_finish(PERSIST_REPORT_PATH, "FAUNA_PERSIST")
		return
	var expected: Dictionary = JSON.parse_string(f.get_as_text()) as Dictionary
	f.close()
	if not _autoload_ran(SLOT_PERSIST, "fauna_persist", PERSIST_REPORT_PATH):
		return
	await _wait_frames(3)
	var chunk_coord := Vector2i(int((expected.get("chunk", [0, 0]) as Array)[0]),
		int((expected.get("chunk", [0, 0]) as Array)[1]))
	var tile := Vector2i(int((expected.get("tile", [0, 0]) as Array)[0]),
		int((expected.get("tile", [0, 0]) as Array)[1]))
	_controller.call("debug_move_camera", _tile_center(tile))
	var resident: bool = await _wait_active(chunk_coord)
	_check("persist_chunk_resident", resident, "chunk=%s" % str(chunk_coord))
	if not resident:
		_finish(PERSIST_REPORT_PATH, "FAUNA_PERSIST")
		return
	await _wait_frames(2)
	var chunk: Object = _controller.call("debug_ecology_chunk", tile)
	_check("persist_population_survived",
		chunk != null and FaunaEcologyScript.count(chunk) == int(expected.get("count", -1)),
		"count=%d expected=%d" % [0 if chunk == null else FaunaEcologyScript.count(chunk),
			int(expected.get("count", -1))])
	_check("persist_ids_survived",
		_population_ids(chunk_coord) == (expected.get("ids", []) as Array),
		"ids=%d" % _population_ids(chunk_coord).size())
	_check("persist_signature_survived",
		chunk != null and FaunaEcologyScript.signature(chunk) == str(expected.get("signature", "")),
		"%s vs %s" % ["" if chunk == null else FaunaEcologyScript.signature(chunk).substr(0, 8),
			str(expected.get("signature", "")).substr(0, 8)])
	_check("persist_cursor_survived",
		chunk != null and absf(float(chunk.get("fauna_next_update")) - float(expected.get("cursor", -2.0))) < 0.001,
		"%.1f vs %.1f" % [0.0 if chunk == null else float(chunk.get("fauna_next_update")),
			float(expected.get("cursor", -2.0))])
	_check("persist_plant_biomass_survived",
		absf(_chunk_biomass(chunk_coord) - float(expected.get("biomass", -1.0))) < 0.01,
		"%.2f vs %.2f" % [_chunk_biomass(chunk_coord), float(expected.get("biomass", -1.0))])
	_check("persist_slot_was_not_migrated",
		not bool((_controller.get("session_autoload_result") as Dictionary).get("legacy_fauna", true)),
		"legacy_fauna=false")
	_finish(PERSIST_REPORT_PATH, "FAUNA_PERSIST")


# --------------------------------------------------------------------------
# legacy migration: a real save with the fauna channel removed
# --------------------------------------------------------------------------

func _run_migration() -> void:
	await _wait_frames(3)
	_controller.call("start_new_world", SLOT_MIGRATION)
	await _wait_frames(3)
	_choose_fixture()
	var active: bool = await _wait_active(_fixture_chunk)
	_check("migration_chunk_active", active, "chunk=%s" % str(_fixture_chunk))
	if not active:
		_finish(MIGRATION_REPORT_PATH, "FAUNA_MIGRATION")
		return
	var tile: Vector2i = _fixture_center()
	_controller.call("debug_set_animal", tile, _id_for(tile, 101), FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_FEMALE, 1000.0, 0.0, 1.0)
	_controller.call("debug_advance_fauna", FaunaEcologyScript.SLICE_SECONDS * 3.0, true)
	_controller.call("set_simulation_paused", true)
	await _wait_frames(2)
	var plants_before: float = _chunk_biomass(_fixture_chunk)
	_check("migration_base_saved", bool(_controller.call("save_slot", SLOT_MIGRATION)),
		str(_controller.call("last_save_error")))
	var root: Dictionary = _read_slot_root(SLOT_MIGRATION)
	if root.is_empty():
		_check("migration_base_readable", false, SLOT_MIGRATION)
		_finish(MIGRATION_REPORT_PATH, "FAUNA_MIGRATION")
		return
	# Build a genuine pre-fauna file: no fauna root marker and no fauna block in
	# any chunk record. That is exactly what the pre-#82 build wrote.
	root.erase("fauna_version")
	root["world_time"] = LEGACY_WORLD_TIME
	var stripped: int = 0
	for row in (root.get("modified_chunks", []) as Array):
		var eco_v: Variant = (row as Dictionary).get("ecology", null)
		if not (eco_v is Dictionary):
			continue
		if (eco_v as Dictionary).has("fauna"):
			(eco_v as Dictionary).erase("fauna")
			stripped += 1
	_check("migration_fixture_stripped", stripped > 0, "chunks=%d" % stripped)
	_check("migration_fixture_written", _write_slot_json(SLOT_PRE_FAUNA, root), SLOT_PRE_FAUNA)
	# A pre-fauna save still carries the current lossless plant-history archive.
	# The JSON root alone is not a complete slot: its manifest references
	# physical page files that must travel with the hand-written legacy fixture.
	_check("migration_fixture_pages_copied",
		_copy_plant_history_pages(SLOT_MIGRATION, SLOT_PRE_FAUNA),
		"%s -> %s" % [SLOT_MIGRATION, SLOT_PRE_FAUNA])

	var loaded: Dictionary = _controller.call("load_slot", SLOT_PRE_FAUNA)
	_check("migration_load_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	if not bool(loaded.get("ok", false)):
		_finish(MIGRATION_REPORT_PATH, "FAUNA_MIGRATION")
		return
	_check("migration_reported_legacy_fauna", bool(loaded.get("legacy_fauna", false)),
		str(loaded.get("legacy_fauna")))
	await _wait_frames(2)
	_controller.call("debug_move_camera", _tile_center(tile))
	await _wait_active(_fixture_chunk)
	await _wait_frames(2)
	var chunk: Object = _controller.call("debug_ecology_chunk", tile)
	_check("migration_builds_deterministic_baseline",
		chunk != null and FaunaEcologyScript.count(chunk) > 0, "count=%d" % (0 if chunk == null else FaunaEcologyScript.count(chunk)))
	var migrated_mature: int = 0
	if chunk != null:
		for animal_v in (chunk.get("fauna_animals") as Array):
			if FaunaEcologyScript.is_mature(animal_v as Dictionary):
				migrated_mature += 1
	_check("migration_baseline_stays_adult",
		chunk != null and migrated_mature == FaunaEcologyScript.count(chunk),
		"mature=%d count=%d" % [migrated_mature, 0 if chunk == null else FaunaEcologyScript.count(chunk)])
	_check("migration_clock_starts_at_save_time",
		chunk != null and absf(float(chunk.get("fauna_next_update")) - LEGACY_WORLD_TIME) < 0.001,
		"cursor=%.1f expected=%.1f" % [0.0 if chunk == null else float(chunk.get("fauna_next_update")),
			LEGACY_WORLD_TIME])
	# The migrated world keeps its plants: the fauna channel is additive. Compare
	# the real channel (biomass the animals did not eat), not a cursor that was
	# never set for a chunk the plant ecology never simulated.
	_check("migration_keeps_plant_channel",
		chunk != null and absf(_chunk_biomass(_fixture_chunk) - plants_before) < 0.01
		and float(chunk.get("plant_next_slice")) >= -1.0,
		"biomass=%.2f vs %.2f cursor=%.1f" % [
			0.0 if chunk == null else _chunk_biomass(_fixture_chunk), plants_before,
			0.0 if chunk == null else float(chunk.get("plant_next_slice"))])
	# And the next save writes the current format back.
	_check("migration_resave_ok", bool(_controller.call("save_slot", SLOT_PRE_FAUNA)),
		str(_controller.call("last_save_error")))
	var rewritten: Dictionary = _read_slot_root(SLOT_PRE_FAUNA)
	_check("migration_resave_has_marker",
		int(rewritten.get("fauna_version", -1)) == FaunaEcologyScript.SCHEMA_VERSION,
		"fauna_version=%s" % str(rewritten.get("fauna_version", "missing")))
	_check("migration_resave_has_fauna_block",
		_chunk_has_fauna_block(rewritten, _fixture_chunk), "chunk=%s" % str(_fixture_chunk))
	_finish(MIGRATION_REPORT_PATH, "FAUNA_MIGRATION")


# --------------------------------------------------------------------------
# screenshots of the real window
# --------------------------------------------------------------------------

func _run_shot() -> void:
	await _wait_frames(3)
	_controller.call("start_new_world", SLOT_MAIN)
	await _wait_frames(3)
	_choose_fixture()
	await _wait_active(_fixture_chunk)
	var tile: Vector2i = _fixture_center()
	_controller.call("debug_move_camera", _tile_center(tile))
	_seed_food_patch(tile, 5, 22.0)
	_controller.call("debug_set_animal", tile, _id_for(tile, 201), FaunaTypesScript.HERBIVORE,
		FaunaTypesScript.SEX_FEMALE, 1000.0, 10.0, 1.0)
	_controller.call("debug_set_animal", tile + Vector2i(-1, 0), _id_for(tile + Vector2i(-1, 0), 202),
		FaunaTypesScript.HERBIVORE, FaunaTypesScript.SEX_MALE, 1000.0, 10.0, 1.0)
	await _wait_frames(20)
	await _shot("fauna_world")
	_controller.call("debug_advance_fauna", FaunaEcologyScript.SLICE_SECONDS * 2.0, true)
	await _wait_frames(10)
	await _shot("fauna_world_after_tick")
	_check("shot_population_present", (_controller.call("fauna_population") as Array).size() >= 2,
		"population=%d" % (_controller.call("fauna_population") as Array).size())
	_check("shot_overlay_attached", not (_controller.call("fauna_view_stats") as Dictionary).is_empty(),
		str(_controller.call("fauna_view_stats")))
	_finish(SHOT_REPORT_PATH, "FAUNA_SHOT")


# --------------------------------------------------------------------------
# fixtures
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
				if FaunaTypesScript.terrain_habitable(FaunaTypesScript.HERBIVORE, int(data.tiles[idx])):
					count += 1
			if count > best_count:
				best_count = count
				best_chunk = coord
	_fixture_chunk = best_chunk
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(_fixture_chunk)
	_fixture_min = origin + Vector2i(3, 3)
	_fixture_max = origin + Vector2i(28, 28)


func _fixture_center() -> Vector2i:
	var origin: Vector2i = CoordsScript.chunk_to_world_origin(_fixture_chunk)
	return origin + Vector2i(16, 16)


## Every rule test starts from an empty record with no plants and no corruption in
## the fixture chunk, so no baseline individual or leftover food can influence it.
func _prepare_clear_chunk() -> void:
	_controller.call("debug_move_camera", _tile_center(_fixture_center()))
	await _wait_active(_fixture_chunk)
	await _wait_frames(2)
	# Fixture chunks start on a plant spread boundary. This keeps the first
	# ten-second fauna slice aligned with the plant cursor, so the ordinary test
	# path reads the live fixture projection rather than inventing a future-plant
	# backlog from a non-aligned starting clock.
	var clock: Object = _controller.call("simulation_clock_service")
	var now: float = float(_controller.call("simulation_time"))
	var interval: float = PlantEcologyScript.SPREAD_INTERVAL
	var aligned_time: float = ceil(now / interval) * interval
	if clock != null and aligned_time > now + PlantEcologyScript.TIME_EPSILON:
		clock.call("advance", aligned_time - now)
	var fixture_time: float = float(_controller.call("simulation_time"))
	var data: Object = _controller.call("debug_ecology_chunk", _fixture_center())
	if data == null:
		return
	_reset_fixture_history_archive(data)
	data.call("fauna_clear")
	data.set("fauna_next_update", fixture_time)
	# These are isolated rule fixtures. Remove prior event journals and every
	# cached historical view so one test cannot inherit another test's timeline.
	(data.get("plant_history_events") as Array).clear()
	data.set("plant_history_next_sequence", 0)
	var streamer: Object = _controller.get("_streamer") as Object
	(streamer.get("_ecology_history_by_chunk") as Dictionary).clear()
	(streamer.get("_fauna_history_by_chunk") as Dictionary).clear()
	# The live world can create a deferred transfer while these tests yield to
	# the frame loop. This test now replaces the fixture chunk's population and
	# clock, so any inbound/outbound wait edge touching that chunk belongs to the
	# discarded fixture state and must not hold the next synthetic fauna pass.
	var inbound_waiters: Dictionary = streamer.get("_fauna_inbound_waiters") as Dictionary
	var fixture_key: String = CoordsScript.chunk_key(_fixture_chunk)
	var cleared_waiter_links: int = 0
	if inbound_waiters.has(fixture_key):
		var incoming_waiters: Dictionary = inbound_waiters[fixture_key] as Dictionary
		cleared_waiter_links += incoming_waiters.size()
		inbound_waiters.erase(fixture_key)
	for destination_key_v in inbound_waiters.keys().duplicate():
		var destination_key: String = str(destination_key_v)
		var source_waiters: Dictionary = inbound_waiters.get(destination_key, {}) as Dictionary
		if source_waiters.has(fixture_key):
			source_waiters.erase(fixture_key)
			cleared_waiter_links += 1
		if source_waiters.is_empty():
			inbound_waiters.erase(destination_key)
	if cleared_waiter_links > 0:
		print("[FAUNA_FIXTURE] cleared %d stale transfer wait link(s) for %s" % [
			cleared_waiter_links, fixture_key])
	for idx in PlantEcologyScript.CELL_COUNT:
		data.plant_type[idx] = PlantTypesScript.NONE
		data.plant_biomass[idx] = 0.0
		data.plant_flags[idx] = 0
		data.plant_updated[idx] = 0.0
		data.corruption[idx] = 0
	data.plant_next_slice = fixture_time
	data.set("ecology_dirty", true)
	data.set("modified", true)


## Test fixtures deliberately replace a chunk timeline. Remove only that chunk's
## archived manifest entry before resetting its sequence to zero; otherwise the
## production save validator correctly detects a gap between old pages and the
## new fixture journal. Old page files remain untouched until the next atomic save
## commits a replacement manifest and prunes the unreferenced generation.
func _reset_fixture_history_archive(data: Object) -> void:
	if data == null:
		return
	var source: Object = data.get("_plant_history_archive_source") as Object
	if source == null or not source.has_method("manifest_snapshot") \
			or not source.has_method("replace_manifest"):
		return
	var chunk_key: String = str(data.get("_plant_history_archive_key"))
	if chunk_key == "":
		chunk_key = str(data.get("key"))
	var manifest: Dictionary = source.call("manifest_snapshot") as Dictionary
	var chunks: Dictionary = manifest.get("chunks", {}) as Dictionary
	if not chunks.has(chunk_key):
		return
	chunks.erase(chunk_key)
	manifest["chunks"] = chunks
	if not bool(source.call("replace_manifest", manifest)):
		push_error("[FAUNA_FIXTURE] cannot reset archived plant history for " + chunk_key)


## Record a test fixture's empty food radius in the same chronological journal
## that historical fauna reads. This is intentionally limited to the test area;
## the gameplay plant inventory remains owned by ChunkData.
func _record_historical_clear_area(center: Vector2i, radius: int) -> void:
	var now: float = float(_controller.call("simulation_time"))
	var streamer: Object = _controller.get("_streamer") as Object
	var start_by_chunk: Dictionary = {}
	var data_by_chunk: Dictionary = {}
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var tile: Vector2i = center + Vector2i(dx, dy)
			var data: Object = _controller.call("debug_ecology_chunk", tile)
			if data == null:
				continue
			var key: String = CoordsScript.chunk_key(data.coord)
			if not start_by_chunk.has(key):
				start_by_chunk[key] = (data.get("plant_history_events") as Array).size()
				data_by_chunk[key] = data
			var local: Vector2i = CoordsScript.world_to_local_tile(tile)
			var idx: int = local.y * CoordsScript.CHUNK_SIZE + local.x
			var cleared: Dictionary = PlantEcologyScript.clear_patch(data, local, now)
			if not bool(cleared.get("ok", false)):
				data.call("record_plant_history_event", now, idx, PlantEcologyScript.HISTORY_CLEAR)
	for key_v in start_by_chunk.keys():
		var key: String = str(key_v)
		if streamer != null and streamer.has_method("_notify_new_plant_history_events"):
			streamer.call("_notify_new_plant_history_events", data_by_chunk[key], int(start_by_chunk[key]))


## A block of real plant biomass around a tile: animals need food to pair, and the
## gate reads the plant layer, so the fixture must feed them through it.
func _seed_food_patch(center: Vector2i, radius: int, biomass: float) -> void:
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			_controller.call("debug_set_plant", Vector2i(center.x + dx, center.y + dy),
				PlantTypesScript.WILD, biomass, true)


func _set_terrain(tile: Vector2i, terrain: int) -> void:
	var data: Object = _controller.call("debug_ecology_chunk", tile)
	if data == null:
		return
	var local: Vector2i = CoordsScript.world_to_local_tile(tile)
	data.tiles[local.y * CoordsScript.CHUNK_SIZE + local.x] = terrain
	data.set("modified", true)


## A test identity that cannot collide with a baseline animal: baseline ids use
## ordinal 1 on their birth cell, so fixtures live in the 900000+ range (still
## inside the schema's ordinal bound).
func _id_for(tile: Vector2i, ordinal: int) -> String:
	return FaunaEcologyScript.animal_id(FaunaTypesScript.HERBIVORE, tile.x, tile.y, 0, 900000 + ordinal)


# --------------------------------------------------------------------------
# observation helpers
# --------------------------------------------------------------------------

func _plant_species(tile: Vector2i) -> int:
	var info: Dictionary = _controller.call("plant_info", tile)
	return int(info.get("species", 0))


func _plant_biomass(tile: Vector2i) -> float:
	var info: Dictionary = _controller.call("plant_info", tile)
	return float(info.get("biomass", 0.0))


func _chunk_biomass(coord: Vector2i) -> float:
	var data: Object = _controller.call("debug_ecology_chunk",
		CoordsScript.chunk_to_world_origin(coord) + Vector2i(16, 16))
	if data == null:
		return -1.0
	var total: float = 0.0
	for idx in PlantEcologyScript.CELL_COUNT:
		if int(data.plant_type[idx]) != PlantTypesScript.NONE:
			total += float(data.plant_biomass[idx])
	return total


## Every animal id in a chunk, sorted. Population identity is a set, not an order.
func _population_ids(coord: Vector2i) -> Array:
	var data: Object = _controller.call("debug_ecology_chunk",
		CoordsScript.chunk_to_world_origin(coord) + Vector2i(16, 16))
	if data == null:
		return []
	var ids: Array = []
	for animal_v in (data.get("fauna_animals") as Array):
		ids.append(str((animal_v as Dictionary).get("id", "")))
	ids.sort()
	return ids


## How many individuals THIS chunk holds. Global counters are useless for a
## per-rule check: every active chunk runs its own herd.
func _local_count(world_tile: Vector2i) -> int:
	var data: Object = _controller.call("debug_ecology_chunk", world_tile)
	return 0 if data == null else FaunaEcologyScript.count(data)


func _local_ids(world_tile: Vector2i) -> Array:
	var data: Object = _controller.call("debug_ecology_chunk", world_tile)
	if data == null:
		return []
	var ids: Array = []
	for animal_v in (data.get("fauna_animals") as Array):
		ids.append(str((animal_v as Dictionary).get("id", "")))
	ids.sort()
	return ids


func _find_animal_in_chunk(data: Object, id: String) -> Dictionary:
	if data == null:
		return {}
	for animal_v in (data.get("fauna_animals") as Array):
		var animal: Dictionary = animal_v as Dictionary
		if str(animal.get("id", "")) == id:
			return animal
	return {}


func _newborn_id(before: Array, after: Array) -> String:
	for id in after:
		if not _contains(before, str(id)):
			return str(id)
	return ""


func _has_duplicate_ids(ids: Array) -> bool:
	var seen: Dictionary = {}
	for id in ids:
		var key_s: String = str(id)
		if seen.has(key_s):
			return true
		seen[key_s] = true
	return false


func _contains(haystack: Array, needle: String) -> bool:
	for item in haystack:
		if str(item) == needle:
			return true
	return false


## The live tile of an individual, or NO_TILE when it is not in a resident chunk.
func _animal_tile(id: String) -> Vector2i:
	for animal_v in (_controller.call("fauna_population") as Array):
		var animal: Dictionary = animal_v as Dictionary
		if str(animal.get("id", "")) != id:
			continue
		var pos: Array = animal.get("pos", [])
		if pos.size() != 2:
			return NO_TILE
		return Vector2i(int(pos[0]), int(pos[1]))
	return NO_TILE


func _find_unexplored_tile() -> Vector2i:
	var center: Vector2i = _fixture_center()
	for radius in range(40, 200, 4):
		for dx in [radius, -radius]:
			var tile := Vector2i(center.x + dx, center.y)
			if int(_controller.call("fog_state_at", tile)) == ExplorationScript.UNEXPLORED:
				return tile
	for dy in range(-200, 200, 4):
		var candidate := Vector2i(center.x, center.y + dy)
		if int(_controller.call("fog_state_at", candidate)) == ExplorationScript.UNEXPLORED:
			return candidate
	return center


func _chunk_has_fauna_block(root: Dictionary, coord: Vector2i) -> bool:
	for row in (root.get("modified_chunks", []) as Array):
		var entry: Dictionary = row as Dictionary
		var coords: Array = entry.get("coord", []) as Array
		if coords.size() != 2 or int(coords[0]) != coord.x or int(coords[1]) != coord.y:
			continue
		var eco_v: Variant = entry.get("ecology", null)
		if eco_v is Dictionary and (eco_v as Dictionary).has("fauna"):
			return true
	return false


func _diagnose_saved_ecology(root: Dictionary) -> void:
	var saved_time: float = float(root.get("world_time", -1.0))
	var tree_version: int = int(root.get("tree_version", 0))
	var legacy_fauna: bool = not root.has("fauna_version")
	# Current plant history is in a compressed sidecar. Reuse the real WorldSave
	# reader so diagnostics inspect the same rehydrated ecology payload as load_slot.
	var session: Object = WorldSaveScript.new(SLOT_MAIN)
	var loaded: Dictionary = session.call("load_world")
	if not bool(loaded.get("ok", false)):
		print("[SAVE_DIAG] WorldSave load failed: %s" % str(loaded.get("error", "")))
		return
	var keys: Array = session.call("modified_keys")
	for index in keys.size():
		var chunk: Object = session.call("load_modified_chunk", str(keys[index]))
		if chunk == null:
			continue
		var coord: Vector2i = chunk.coord
		var payload: Dictionary = chunk.call("serialize_ecology")
		var fauna_ok: bool = FaunaEcologyScript.decode(payload.get("fauna"), coord) is Dictionary
		var no_fauna: Dictionary = payload.duplicate(true)
		no_fauna.erase("fauna")
		var no_fauna_probe: Object = ChunkDataScript.new(coord)
		var no_fauna_ok: bool = bool(no_fauna_probe.call("deserialize_ecology",
			no_fauna, false, saved_time, tree_version, true, coord))
		var no_trees: Dictionary = payload.duplicate(true)
		no_trees.erase("tree_version")
		no_trees.erase("tree_cursor")
		no_trees.erase("trees")
		var no_trees_probe: Object = ChunkDataScript.new(coord)
		var no_trees_ok: bool = bool(no_trees_probe.call("deserialize_ecology",
			no_trees, true, saved_time, 0, legacy_fauna, coord))
		var ecology_probe: Object = ChunkDataScript.new(coord)
		var ecology_ok: bool = bool(ecology_probe.call("deserialize_ecology",
			payload, false, saved_time, tree_version, legacy_fauna, coord))
		if not ecology_ok:
			print("[SAVE_DIAG] index=%d coord=%s time=%.4f fauna_ok=%s no_fauna_ok=%s no_trees_ok=%s tree_cursor=%s plant_cursor=%s fauna_cursor=%s animals=%d plants=%d trees=%d history_events=%d" % [
				index, str(coord), saved_time, str(fauna_ok), str(no_fauna_ok),
				str(no_trees_ok), str(payload.get("tree_cursor", "missing")),
				str(payload.get("next_slice", "missing")),
				str((payload.get("fauna", {}) as Dictionary).get("next_update", "missing")),
				((payload.get("fauna", {}) as Dictionary).get("animals", []) as Array).size(),
				(payload.get("plants", []) as Array).size(),
				(payload.get("trees", []) as Array).size(),
				(payload.get("plant_history_events", []) as Array).size()])


func _fauna_signature_rows(animals: Array) -> Array:
	var rows: Array = []
	for animal_v in animals:
		var animal: Dictionary = animal_v as Dictionary
		var pos: Array = animal.get("pos", [0, 0])
		rows.append("%s|%d|%d|%.4f|%.4f|%d|%.4f|%d|%.4f" % [
			str(animal.get("id", "")), int(animal.get("sex", 0)),
			int(pos[0]), float(animal.get("condition", 0.0)),
			float(animal.get("hunger", 0.0)), int(animal.get("phase", 0)),
			float(animal.get("cooldown_until", 0.0)), int(animal.get("age", 0)),
			float(animal.get("breed_started", 0.0)),
		])
	rows.sort()
	return rows


func _read_slot_root(slot: String) -> Dictionary:
	var path: String = "user://saves/%s/world.json" % slot
	if not FileAccess.file_exists(path):
		return {}
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed if parsed is Dictionary else {}


func _write_slot_json(slot: String, data: Dictionary) -> bool:
	var dir: String = "user://saves/%s" % slot
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return false
	var f: FileAccess = FileAccess.open("%s/world.json" % dir, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return FileAccess.file_exists("%s/world.json" % dir)


func _copy_plant_history_pages(from_slot: String, to_slot: String) -> bool:
	var source_dir: String = "user://saves/%s" % from_slot
	var target_dir: String = "user://saves/%s" % to_slot
	if DirAccess.make_dir_recursive_absolute(target_dir) != OK:
		return false
	var dir: DirAccess = DirAccess.open(source_dir)
	if dir == null:
		return false
	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while entry != "":
		if entry.begins_with("plant_history_") and entry.ends_with(".bin"):
			var source_file: FileAccess = FileAccess.open(
				"%s/%s" % [source_dir, entry], FileAccess.READ)
			if source_file == null:
				dir.list_dir_end()
				return false
			var bytes: PackedByteArray = source_file.get_buffer(source_file.get_length())
			source_file.close()
			var target_file: FileAccess = FileAccess.open(
				"%s/%s" % [target_dir, entry], FileAccess.WRITE)
			if target_file == null:
				dir.list_dir_end()
				return false
			target_file.store_buffer(bytes)
			target_file.close()
		entry = dir.get_next()
	dir.list_dir_end()
	return true


func _tile_center(tile: Vector2i) -> Vector2:
	var s: float = float(CoordsScript.TILE_SIZE)
	return Vector2(float(tile.x) * s + s * 0.5, float(tile.y) * s + s * 0.5)


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 400) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return bool(predicate.call())


func _wait_active(chunk: Vector2i, max_frames: int = 240) -> bool:
	return await _wait_until(func() -> bool:
		return bool(_controller.call("chunk_active", chunk)) \
			and bool(_controller.call("fauna_view_has_chunk", chunk)), max_frames)


func _shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	var err: int = img.save_png(path)
	_check("shot_" + tag, err == OK and FileAccess.file_exists(path), path)


func _autoload_ran(slot: String, tag: String, report_path: String) -> bool:
	var result: Variant = _controller.get("session_autoload_result")
	if result is Dictionary and not (result as Dictionary).is_empty():
		return true
	_check("%s_autoload_missing" % tag.to_lower(), false,
		"run with --uf-save-slot=%s --uf-autoload-save" % slot)
	_finish(report_path, tag.to_upper())
	return false


func _check(name: String, ok: bool, detail: String = "") -> void:
	_checks[name] = {"ok": ok, "detail": detail}
	_order.append(name)
	_write_report_snapshot(_active_report_path)
	print("[%s] %s%s" % ["PASS" if ok else "FAIL", name, "" if detail == "" else "  (" + detail + ")"])


func _write_report_snapshot(path: String) -> void:
	var failed: int = 0
	for name in _order:
		if not bool((_checks[name] as Dictionary).get("ok", false)):
			failed += 1
	_report["checks"] = _checks
	_report["total"] = _order.size()
	_report["failed"] = failed
	_report["ok"] = failed == 0 and _order.size() > 0
	if _controller != null and _controller.has_method("simulation_time"):
		_report["world_time"] = float(_controller.call("simulation_time"))
	if _controller != null and _controller.has_method("fauna_stats"):
		_report["fauna"] = _controller.call("fauna_stats")
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()


func _finish(path: String, tag: String) -> void:
	_active_report_path = path
	_write_report_snapshot(path)
	var failed: int = int(_report.get("failed", 0))
	print("[%s] total=%d failed=%d ok=%s head=%s" % [tag, _order.size(), failed,
		str(_report["ok"]), _head])
	var exit_code: int = RegressionResultScript.finish(
		_order.size(), _order.size() - failed, failed, bool(_report["ok"]))
	get_tree().quit(exit_code)
