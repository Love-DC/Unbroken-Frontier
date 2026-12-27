extends Node

const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")

## MVP-02B surface ore loop regression driver.
##
## Runs inside the real dev scene (real ChunkStreamer, ChunkView, OreView,
## FogController, colonists and controller) and covers:
##   * deterministic generation and chunk-data invariants (unit level),
##   * exploration state v1 -> v2 migration and strict rejection,
##   * fog rules: visible / explored-memory / unexplored,
##   * right-click mining commands, work cycles, interruption, depletion,
##   * persistence: save, unload/reload, cache hit, LRU eviction, save failure,
##     process restart, version 1 -> 2 migration, corrupted version 2 saves,
##     fail-closed startup.
##
## Modes (--uf-ore-mode=):
##   full      (default) run the in-scene suite
##   prepare   mine once into the restart slot, then quit
##   verify    (with --uf-autoload-save) read the mined state back, then quit
##   broken-start
##             (with --uf-autoload-save --uf-save-slot=mvp02b_broken
##             --uf-broken-kind=ore|exploration|missing-channel) prove a v2 save
##             that fails validation does not start a world or get overwritten
##
## Test-only hooks used here: controller.teleport_colonist() (instant placement,
## used only to set up positions), controller.debug_set_surface_ore() (proves a
## hidden tile's memory is not refreshed from live data) and
## streamer.set_drain_enabled() for the queued-operation check.

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkGeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")

const REPORT_PATH: String = "user://mvp02b_ore_report.json"
const RESTART_REPORT_PATH: String = "user://mvp02b_restart_report.json"
const BROKEN_REPORT_PREFIX: String = "user://mvp02b_broken_report_"

const SLOT: String = "mvp02b_ore"
const MIGRATE_SLOT: String = "mvp02b_migrate"
const RESTART_SLOT: String = "mvp02b_restart"
const BROKEN_SLOT: String = "mvp02b_broken"
const RECOVERED_SLOT: String = "mvp02b_recovered"

## Guaranteed starter anchors (see SurfaceOre / ChunkGenerator).
const IRON_TILE := Vector2i(2, 3)
const COPPER_TILE := Vector2i(-3, 2)

const WORK_PERIOD: float = 0.35
const LONG_PERIOD: float = 6.0

var _report: Dictionary = {"checks": {}, "ok": false, "engine": "", "os": "", "mode": "", "notes": []}
var _controller: Object = null
var _mode: String = "full"
var _broken_kind: String = "ore"
var _broken_hash: String = ""
var _broken_size: int = -1
var _restart_expected: Dictionary = {}
var _shot_prefix: String = ""
var _interrupt_tile := Vector2i(-9999, -9999)
var _hidden_tile := Vector2i(-9999, -9999)


func _ready() -> void:
	_controller = get_parent()
	_report["engine"] = Engine.get_version_info().get("string", "unknown")
	_report["os"] = OS.get_name()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-ore-mode="):
			_mode = str(arg.trim_prefix("--uf-ore-mode="))
		elif arg.begins_with("--uf-broken-kind="):
			_broken_kind = str(arg.trim_prefix("--uf-broken-kind="))
		elif arg.begins_with("--uf-ore-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-ore-shot-prefix="))
	_report["mode"] = _mode
	_report["broken_kind"] = _broken_kind
	if _shot_prefix != "":
		# Evidence screenshots only (graphical run): zoom the camera in so the
		# veins, piles and dim memory markers are legible. Rendering only, it
		# changes no game state.
		var cam: Camera2D = get_parent().get_node_or_null("Camera2D") as Camera2D
		if cam != null:
			cam.zoom = Vector2(2.0, 2.0)
	if _mode == "broken-start":
		# Runs before the parent controller's _ready(), i.e. before autoload.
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
		_:
			await _run_full()


## --- infrastructure --------------------------------------------------------

func _check(name: String, ok: bool, detail: String = "") -> void:
	_report["checks"][name] = {"ok": ok, "detail": detail}


func _note(text: String) -> void:
	(_report["notes"] as Array).append(text)


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 400) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false


func _all_checks_ok() -> bool:
	for k in (_report["checks"] as Dictionary).keys():
		if not bool((_report["checks"] as Dictionary)[k].get("ok", false)):
			return false
	return true


func _print_summary(tag: String) -> void:
	var passed: int = 0
	var total: int = 0
	var lines: String = ""
	for k in (_report["checks"] as Dictionary).keys():
		var c: Dictionary = (_report["checks"] as Dictionary)[k]
		total += 1
		if bool(c.get("ok", false)):
			passed += 1
		lines += ("[PASS] " if bool(c.get("ok", false)) else "[FAIL] ") + str(k) + " " + str(c.get("detail", "")) + "\n"
	print("[%s_CHECKS]\n%s" % [tag, lines])
	print("[%s_RESULT] ok=%s passed=%d/%d mode=%s" % [tag, str(_report["ok"]), passed, total, _mode])
	_report["_runner_exit_code"] = RegressionResultScript.finish(
		total, passed, total - passed, bool(_report["ok"]))


func _write_report(path: String) -> void:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()


## --- slot helpers ----------------------------------------------------------

func _slot_dir(slot: String) -> String:
	return "user://saves/%s" % slot


func _slot_path(slot: String) -> String:
	return "%s/world.json" % _slot_dir(slot)


func _clear_slot(slot: String) -> void:
	var path: String = _slot_dir(slot)
	if DirAccess.dir_exists_absolute(path):
		for name in DirAccess.get_files_at(path):
			DirAccess.remove_absolute("%s/%s" % [path, name])
		DirAccess.remove_absolute(path)
	elif FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


## Simulate a blocked save without losing the disk revision the live
## session loaded. A retry must start from exactly that revision.
func _block_save_path(slot: String) -> bool:
	var world_json := _slot_path(slot)
	var backup := world_json + ".ore_test"
	if not FileAccess.file_exists(world_json) or FileAccess.file_exists(backup):
		return false
	if DirAccess.rename_absolute(world_json, backup) != OK:
		return false
	if DirAccess.make_dir_absolute(world_json) == OK:
		return true
	DirAccess.rename_absolute(backup, world_json)
	return false


func _unblock_save_path(slot: String) -> bool:
	var world_json := _slot_path(slot)
	if DirAccess.remove_absolute(world_json) != OK:
		return false
	return DirAccess.rename_absolute(world_json + ".ore_test", world_json) == OK


func _write_raw_slot(slot: String, data: Dictionary) -> bool:
	return _write_raw_text(slot, JSON.stringify(data, "  "))


func _write_raw_text(slot: String, text: String) -> bool:
	_clear_slot(slot)
	if DirAccess.make_dir_recursive_absolute(_slot_dir(slot)) != OK:
		return false
	var f: FileAccess = FileAccess.open(_slot_path(slot), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	return true


func _read_raw_slot(slot: String) -> Dictionary:
	if not FileAccess.file_exists(_slot_path(slot)):
		return {}
	var f: FileAccess = FileAccess.open(_slot_path(slot), FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		return parsed as Dictionary
	return {}


func _slot_hash(slot: String) -> String:
	var path: String = _slot_path(slot)
	if not FileAccess.file_exists(path):
		return "MISSING"
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(FileAccess.get_file_as_bytes(path))
	return ctx.finish().hex_encode()


## --- coordinate helpers ----------------------------------------------------

func _move_camera(tile: Vector2i) -> void:
	var cam: Camera2D = get_parent().get_node_or_null("Camera2D") as Camera2D
	if cam != null:
		cam.global_position = Vector2(float(tile.x) * 16.0 + 8.0, float(tile.y) * 16.0 + 8.0)


func _center(tile: Vector2i) -> Vector2:
	return ExplorationScript.tile_center_world(tile)


## Stable far-away land tile used to prove that autoload restores persisted fog
## memory, rather than merely creating the initial vision around the spawn.
func _find_far_memory_tile() -> Vector2i:
	for y in range(128, 160):
		for x in range(128, 160):
			if ChunkGeneratorScript.tile_id_at_world(x, y, ChunkCoordsScript.SEED) != 0:
				return Vector2i(x, y)
	return Vector2i(-9999, -9999)


## The raw on-disk exploration record for one tile, straight from the saved JSON.
## Returns [] when the tile is not in the file. Coordinates are compared as
## numbers because JSON has no integer type.
func _exploration_cell_in_file(slot: String, tile: Vector2i) -> Array:
	for cell in (_read_raw_slot(slot).get("exploration", {}) as Dictionary).get("cells", []):
		if cell is Array and (cell as Array).size() >= 2 and int(cell[0]) == tile.x and int(cell[1]) == tile.y:
			return cell as Array
	return []


## Live resource values straight from the active chunk (test read, no UI gate).
func _live_ore(tile: Vector2i) -> Dictionary:
	var data: Object = _controller.call("chunk_data", ChunkCoordsScript.world_to_chunk(tile))
	if data == null:
		return {}
	var local: Vector2i = ChunkCoordsScript.world_to_local_tile(tile)
	return {
		"ore_id": int(data.call("get_surface_ore_id", local)),
		"remaining": int(data.call("get_surface_ore_remaining", local)),
		"ground_id": int(data.call("get_ground_ore_id", local)),
		"ground_count": int(data.call("get_ground_ore_count", local)),
	}


func _ore_in_file(slot: String, tile: Vector2i) -> Dictionary:
	var ws: Object = WorldSaveScript.new(slot)
	var loaded: Dictionary = ws.call("load_world")
	if not bool(loaded.get("ok", false)):
		return {}
	var chunk_coord: Vector2i = ChunkCoordsScript.world_to_chunk(tile)
	var data: Object = ws.call("load_modified_chunk", ChunkCoordsScript.chunk_key(chunk_coord))
	if data == null:
		return {}
	var local: Vector2i = ChunkCoordsScript.world_to_local_tile(tile)
	return {
		"ore_id": int(data.call("get_surface_ore_id", local)),
		"remaining": int(data.call("get_surface_ore_remaining", local)),
		"ground_id": int(data.call("get_ground_ore_id", local)),
		"ground_count": int(data.call("get_ground_ore_count", local)),
	}


## First ore cell inside the current vision that still has `remaining` units and
## no pile yet. Returns (-9999,-9999) when there is none.
func _find_visible_ore(exclude: Array, remaining: int = 3) -> Vector2i:
	var start: Vector2i = ExplorationScript.world_pos_to_tile(_controller.call("colonist_positions")[0])
	for dy in range(-8, 9):
		for dx in range(-8, 9):
			var tile := Vector2i(start.x + dx, start.y + dy)
			if exclude.has(tile):
				continue
			if int(_controller.call("tile_state", tile)) != ExplorationScript.VISIBLE:
				continue
			var ore: Dictionary = _live_ore(tile)
			if ore.is_empty() or int(ore.get("ore_id", 0)) == 0:
				continue
			if int(ore.get("remaining", -1)) != remaining or int(ore.get("ground_count", 0)) != 0:
				continue
			return tile
	return Vector2i(-9999, -9999)


## --- builders --------------------------------------------------------------

func _valid_v2_world(chunks: Array, exploration: Dictionary) -> Dictionary:
	return {
		"format": "uf_world",
		"version": 2,
		"generator_version": 1,
		"surface_resource_generator_version": 1,
		"seed": ChunkCoordsScript.SEED,
		"chunk_size": ChunkCoordsScript.CHUNK_SIZE,
		"tile_size": ChunkCoordsScript.TILE_SIZE,
		"ecs_backend": "native",
		"camera_chunk": [0, 0],
		"world_time": 0.0,
		"ecs_snapshot": {},
		"modified_chunks": chunks,
		"exploration": exploration,
	}


func _channel_b64(index: int, value: int) -> String:
	var bytes := PackedByteArray()
	bytes.resize(ChunkDataScript.CELL_COUNT)
	bytes[index] = value
	return Marshalls.raw_to_base64(bytes)


func _exploration_v2(cells: Array) -> Dictionary:
	return {"version": ExplorationScript.STATE_VERSION, "cells": cells}


## --- generation ------------------------------------------------------------

func _run_generation_checks() -> void:
	var guarantees: Dictionary = ChunkGeneratorScript.guarantee_cells(ChunkCoordsScript.SEED)
	_check("gen_guarantees_present", guarantees.size() == 2
		and int(guarantees.get(IRON_TILE, 0)) == SurfaceOreScript.ORE_IRON
		and int(guarantees.get(COPPER_TILE, 0)) == SurfaceOreScript.ORE_COPPER, str(guarantees))
	var iron_terrain: int = ChunkGeneratorScript.tile_id_at_world(IRON_TILE.x, IRON_TILE.y, ChunkCoordsScript.SEED)
	var copper_terrain: int = ChunkGeneratorScript.tile_id_at_world(COPPER_TILE.x, COPPER_TILE.y, ChunkCoordsScript.SEED)
	_check("gen_anchor_iron_on_land", iron_terrain != 0, "terrain=%d" % iron_terrain)
	_check("gen_anchor_copper_on_land", copper_terrain != 0, "terrain=%d" % copper_terrain)

	var c1: Object = ChunkGeneratorScript.generate(Vector2i.ZERO)
	var c2: Object = ChunkGeneratorScript.generate(Vector2i.ZERO)
	var identical: bool = true
	for i in ChunkDataScript.CELL_COUNT:
		if int(c1.surface_ore_ids[i]) != int(c2.surface_ore_ids[i]) or int(c1.surface_ore_remaining[i]) != int(c2.surface_ore_remaining[i]):
			identical = false
			break
	_check("gen_repeat_identical", identical and c1.hash_tiles() == c2.hash_tiles(), "hash=%s" % c1.hash_tiles().substr(0, 16))

	# Terrain output must equal the pre-02B pure function, cell by cell.
	var pure: Object = ChunkDataScript.new(Vector2i.ZERO)
	var terrain_mismatch: int = 0
	for ly in 32:
		for lx in 32:
			var expected_terrain: int = ChunkGeneratorScript.tile_id_at_world(lx, ly, ChunkCoordsScript.SEED)
			pure.tiles[ly * 32 + lx] = expected_terrain
			if int(c1.tiles[ly * 32 + lx]) != expected_terrain:
				terrain_mismatch += 1
	_check("gen_terrain_unchanged", terrain_mismatch == 0 and pure.hash_tiles() == c1.hash_tiles(), "mismatch=%d" % terrain_mismatch)

	# Same coordinates after generating a different chunk first.
	var neg: Object = ChunkGeneratorScript.generate(Vector2i(-1, 0))
	var c3: Object = ChunkGeneratorScript.generate(Vector2i.ZERO)
	_check("gen_load_order_identical", c3.hash_tiles() == c1.hash_tiles() and c3.surface_ore_ids == c1.surface_ore_ids, "hash=%s" % c3.hash_tiles().substr(0, 16))

	# Reference lookup vs chunk data, including both sides of the x=0 boundary.
	var boundary_ok: bool = true
	var boundary_detail: String = ""
	for tile in [Vector2i(0, 3), Vector2i(31, 3), Vector2i(32, 3), Vector2i(0, 31), Vector2i(0, 32)]:
		var chunk_coord: Vector2i = ChunkCoordsScript.world_to_chunk(tile)
		var chunk: Object = ChunkGeneratorScript.generate(chunk_coord)
		var local: Vector2i = ChunkCoordsScript.world_to_local_tile(tile)
		var reference: Dictionary = ChunkGeneratorScript.surface_ore_at_world(tile.x, tile.y)
		var in_chunk: int = int(chunk.call("get_surface_ore_id", local))
		if in_chunk != int(reference.get("id", -1)):
			boundary_ok = false
			boundary_detail += "%s chunk=%d ref=%d; " % [str(tile), in_chunk, int(reference.get("id", -1))]
	_check("gen_boundary_matches_reference", boundary_ok, boundary_detail)
	_check("gen_copper_across_negative_chunk", int(neg.call("get_surface_ore_id", Vector2i(29, 2))) == SurfaceOreScript.ORE_COPPER, "local=(29,2)")

	# Ocean never holds ore, across four chunks.
	var ocean_with_ore: int = 0
	var ore_cells: int = 0
	for cy in range(-1, 1):
		for cx in range(-1, 1):
			var chunk: Object = ChunkGeneratorScript.generate(Vector2i(cx, cy))
			for i in ChunkDataScript.CELL_COUNT:
				if int(chunk.tiles[i]) == 0 and int(chunk.surface_ore_ids[i]) != 0:
					ocean_with_ore += 1
				if int(chunk.surface_ore_ids[i]) != 0:
					ore_cells += 1
	_check("gen_no_ore_in_ocean", ocean_with_ore == 0, "ocean_with_ore=%d ore_cells=%d" % [ocean_with_ore, ore_cells])
	_check("gen_ore_is_sparse", ore_cells > 0 and ore_cells < 410, "ore_cells=%d of 4096" % ore_cells)

	# Initial region guarantee inside radius 16.
	var region_iron: int = 0
	var region_copper: int = 0
	for cy in range(-1, 1):
		for cx in range(-1, 1):
			var chunk: Object = ChunkGeneratorScript.generate(Vector2i(cx, cy))
			var origin: Vector2i = ChunkCoordsScript.chunk_to_world_origin(Vector2i(cx, cy))
			for ly in 32:
				for lx in 32:
					var wt := Vector2i(origin.x + lx, origin.y + ly)
					if absi(wt.x) > SurfaceOreScript.INITIAL_RADIUS or absi(wt.y) > SurfaceOreScript.INITIAL_RADIUS:
						continue
					if int(chunk.tiles[ly * 32 + lx]) == 0:
						continue
					match int(chunk.surface_ore_ids[ly * 32 + lx]):
						SurfaceOreScript.ORE_IRON:
							region_iron += 1
						SurfaceOreScript.ORE_COPPER:
							region_copper += 1
	_check("gen_initial_region_iron", region_iron >= 1, "iron=%d" % region_iron)
	_check("gen_initial_region_copper", region_copper >= 1, "copper=%d" % region_copper)

	# Mining resources must not change the terrain hash.
	var before_hash: String = c1.hash_tiles()
	var local_iron: Vector2i = ChunkCoordsScript.world_to_local_tile(IRON_TILE)
	c1.call("mine_one_unit", local_iron)
	_check("gen_ore_does_not_change_terrain_hash", c1.hash_tiles() == before_hash, "hash=%s" % c1.hash_tiles().substr(0, 16))


## --- chunk data ------------------------------------------------------------

func _run_chunk_data_checks() -> void:
	var chunk: Object = ChunkGeneratorScript.generate(Vector2i.ZERO)
	var invalid_cells: int = 0
	var sample_bad: String = ""
	for i in ChunkDataScript.CELL_COUNT:
		var err: String = SurfaceOreScript.validate_cell(
			int(chunk.surface_ore_ids[i]), int(chunk.surface_ore_remaining[i]),
			int(chunk.ground_ore_ids[i]), int(chunk.ground_ore_counts[i])
		)
		if err != "":
			invalid_cells += 1
			sample_bad = err
	_check("data_generated_channels_valid", invalid_cells == 0, "invalid=%d %s" % [invalid_cells, sample_bad])
	_check("data_channel_lengths", (chunk.surface_ore_ids as PackedByteArray).size() == 1024
		and (chunk.surface_ore_remaining as PackedByteArray).size() == 1024
		and (chunk.ground_ore_ids as PackedByteArray).size() == 1024
		and (chunk.ground_ore_counts as PackedByteArray).size() == 1024, "1024 each")

	var local_iron: Vector2i = ChunkCoordsScript.world_to_local_tile(IRON_TILE)
	var initial: Dictionary = chunk.call("mine_one_unit", local_iron)
	_check("data_mine_one_unit", bool(initial.get("ok", false)) and int(initial.get("remaining", -1)) == 2 and int(initial.get("ground_count", -1)) == 1, str(initial))
	_check("data_mine_marks_modified", bool(chunk.modified), "modified")
	_check("data_mine_keeps_vein", int(chunk.call("get_surface_ore_id", local_iron)) == SurfaceOreScript.ORE_IRON and int(chunk.call("get_surface_ore_remaining", local_iron)) == 2, "ore=iron remaining=2")

	var second: Dictionary = chunk.call("mine_one_unit", local_iron)
	var third: Dictionary = chunk.call("mine_one_unit", local_iron)
	_check("data_mine_depletes", bool(third.get("depleted", false)) and int(third.get("remaining", -1)) == 0 and int(third.get("ground_count", -1)) == 3, str(third))
	_check("data_depleted_vein_cleared", int(chunk.call("get_surface_ore_id", local_iron)) == 0 and int(chunk.call("get_surface_ore_remaining", local_iron)) == 0, "ore=0")
	_check("data_depleted_keeps_pile_identity", int(chunk.call("get_ground_ore_id", local_iron)) == SurfaceOreScript.ORE_IRON and int(chunk.call("get_ground_ore_count", local_iron)) == 3, "pile=iron x3")
	var fourth: Dictionary = chunk.call("mine_one_unit", local_iron)
	_check("data_mine_after_depletion_fails", not bool(fourth.get("ok", true)), str(fourth))
	_check("data_second_cycle_count", bool(second.get("ok", false)) and int(second.get("remaining", -1)) == 1, str(second))

	var probe: Object = ChunkGeneratorScript.generate(Vector2i.ZERO)
	var probe_local: Vector2i = local_iron
	_check("data_set_rejects_bad_id", not bool(probe.call("set_surface_ore", probe_local, 3, 3)), "id=3")
	_check("data_set_rejects_bad_remaining", not bool(probe.call("set_surface_ore", probe_local, 1, 256)), "remaining=256")
	_check("data_set_rejects_orphan_remaining", not bool(probe.call("set_surface_ore", probe_local, 0, 5)), "id=0 remaining=5")
	probe.call("mine_one_unit", probe_local)
	# SDD-02: the vein no longer binds to the ground item species. A copper vein
	# beside an iron pile is legal; both stacks simply coexist in that cell.
	_check("data_allows_mixed_vein_and_pile", bool(probe.call("set_surface_ore", probe_local, SurfaceOreScript.ORE_COPPER, 2))
		and probe.call("get_ground_item_count", probe_local, "ore.iron") == 1, "copper vein + iron pile")

	# serialize / deserialize roundtrip
	var record: Dictionary = chunk.call("serialize")
	var legacy: Dictionary = chunk.call("serialize_v3_compat")
	var restored: Object = ChunkDataScript.new()
	_check("data_deserialize_roundtrip_ok", bool(restored.call("deserialize", record)), "ok")
	_check("data_deserialize_roundtrip_values", int(restored.call("get_ground_ore_count", local_iron)) == 3
		and restored.hash_tiles() == chunk.hash_tiles(), "pile=3 hash equal")

	# Strict channel validation
	var kept_key: String = "0,0"
	var missing: Dictionary = legacy.duplicate(true)
	missing.erase("ground_ore_counts_b64")
	_check("data_v2_missing_channel_rejected", not bool(restored.call("deserialize", missing)), "missing ground counts")
	_check("data_rejected_record_keeps_instance", str(restored.key) == kept_key and int(restored.call("get_ground_ore_count", local_iron)) == 3, "key=%s" % str(restored.key))

	var short_channel: Dictionary = legacy.duplicate(true)
	var short_bytes := PackedByteArray()
	short_bytes.resize(10)
	short_channel["surface_ore_ids_b64"] = Marshalls.raw_to_base64(short_bytes)
	_check("data_v2_short_channel_rejected", not bool(restored.call("deserialize", short_channel)), "10 bytes")

	var bad_id: Dictionary = legacy.duplicate(true)
	bad_id["surface_ore_ids_b64"] = _channel_b64(0, 9)
	_check("data_v2_bad_id_rejected", not bool(restored.call("deserialize", bad_id)), "id=9")

	var bad_pair: Dictionary = legacy.duplicate(true)
	bad_pair["surface_ore_remaining_b64"] = _channel_b64(0, 7)
	_check("data_v2_orphan_remaining_rejected", not bool(restored.call("deserialize", bad_pair)), "remaining without id")

	var mixed: Dictionary = legacy.duplicate(true)
	mixed["surface_ore_ids_b64"] = _channel_b64(0, SurfaceOreScript.ORE_IRON)
	mixed["surface_ore_remaining_b64"] = _channel_b64(0, 3)
	mixed["ground_ore_ids_b64"] = _channel_b64(0, SurfaceOreScript.ORE_COPPER)
	mixed["ground_ore_counts_b64"] = _channel_b64(0, 1)
	_check("data_v2_mixed_species_rejected", not bool(restored.call("deserialize", mixed)), "iron vein + copper pile")

	# Version 1 record shape: channels optional, never partial.
	var v1_record: Dictionary = legacy.duplicate(true)
	for channel_key in ["surface_ore_ids_b64", "surface_ore_remaining_b64", "ground_ore_ids_b64", "ground_ore_counts_b64"]:
		v1_record.erase(channel_key)
	var v1_chunk: Object = ChunkDataScript.new()
	_check("data_v1_record_without_channels_ok", bool(v1_chunk.call("deserialize", v1_record, false)), "migration path")
	_check("data_v1_record_channels_empty", not bool(v1_chunk.call("has_any_resources")), "zeros until rebuilt")
	var partial: Dictionary = v1_record.duplicate(true)
	partial["surface_ore_ids_b64"] = _channel_b64(0, 1)
	_check("data_v1_partial_channels_rejected", not bool(v1_chunk.call("deserialize", partial, false)), "1 of 4 channels")
	_check("data_v2_requires_channels", not bool(v1_chunk.call("deserialize", v1_record, true)), "v2 path needs all four")


## --- exploration state -----------------------------------------------------

func _run_exploration_checks() -> void:
	var state: Object = ExplorationScript.new()
	var v1_ok: bool = bool(state.call("deserialize", {"version": 1, "cells": [[1, 2, 3], [-4, -5, 0]]}))
	_check("explore_v1_migrates", v1_ok and int(state.call("cell_count")) == 2, "cells=%d" % int(state.call("cell_count")))
	var remembered: Dictionary = state.call("get_remembered_ore", Vector2i(1, 2))
	_check("explore_v1_migrates_zero_ore", int(remembered.get("ore_id", -1)) == 0 and int(remembered.get("ore_remaining", -1)) == 0 and int(state.call("get_remembered_terrain", Vector2i(1, 2))) == 3, str(remembered))

	var live := ExplorationScript.new()
	live.call("mark_visible", Vector2i(3, 4), 2, {"ore_id": 1, "remaining": 2, "ground_id": 1, "ground_count": 1})
	var payload: Dictionary = live.call("serialize")
	# Ordinary cells stay at v4. Only extended plant codes require v5.
	_check("explore_current_serialize_version",
		int(payload.get("version", -1)) == ExplorationScript.V4_STATE_VERSION
		and (payload.get("cells", []) as Array).size() == 1,
		"version=%d expected=%d" % [int(payload.get("version", -1)), ExplorationScript.V4_STATE_VERSION])
	var extended := ExplorationScript.new()
	var code := ExplorationScript.encode_plant(ExplorationScript.PLANT_SPECIES_MASK + 1, true, false)
	extended.mark_visible(Vector2i.ZERO, 2, null, code)
	var extended_data := extended.serialize()
	_check("explore_extended_plant_version", extended_data.version == ExplorationScript.STATE_VERSION
		and extended_data.cells[0][7] == code, "version=%d" % extended_data.version)
	_check("explore_current_record_shape",
		((payload.get("cells", []) as Array)[0] as Array).size() == 9, "9 fields")
	var roundtrip: Object = ExplorationScript.new()
	_check("explore_v3_roundtrip_ok", bool(roundtrip.call("deserialize", payload)), "ok")
	var rt: Dictionary = roundtrip.call("get_remembered_ore", Vector2i(3, 4))
	_check("explore_v3_roundtrip_values", int(rt.get("ore_id", -1)) == 1 and int(rt.get("ore_remaining", -1)) == 2 and int(rt.get("ground_count", -1)) == 1, str(rt))

	_check("explore_future_version_rejected",
		not bool(ExplorationScript.new().call("deserialize",
			{"version": ExplorationScript.STATE_VERSION + 1, "cells": []})),
		"version=%d" % (ExplorationScript.STATE_VERSION + 1))
	_check("explore_v3_wrong_length_rejected", not bool(ExplorationScript.new().call("deserialize", {"version": 3, "cells": [[1, 2, 3, 0, 0, 0, 0]]})), "7 fields as v3")
	# A real v3 row (8 fields: terrain/ore/ground/plant, no fauna memory) must
	# still migrate: the v4 field is additive, never a redefinition.
	var v3_state: Object = ExplorationScript.new()
	var v3_ok: bool = bool(v3_state.call("deserialize", {"version": 3, "cells": [[1, 2, 3, 0, 0, 0, 0, 0]]}))
	_check("explore_v3_still_migrates",
		v3_ok and int(v3_state.call("remembered_fauna_cells")) == 0
		and int(v3_state.call("remembered_plant_cells")) == 0 and int(v3_state.call("cell_count")) == 1,
		"8-field v3 row loads with no fauna memory")
	var v2_state: Object = ExplorationScript.new()
	var v2_accepted: bool = bool(v2_state.call("deserialize", {"version": 2, "cells": [[1, 2, 3, 0, 0, 0, 0]]}))
	_check("explore_v2_still_migrates", v2_accepted and int(v2_state.call("remembered_plant_cells")) == 0, "v2 rows load with no plant memory")
	_check("explore_missing_version_rejected", not bool(ExplorationScript.new().call("deserialize", {"cells": []})), "no version")
	_check("explore_v1_wrong_length_rejected", not bool(ExplorationScript.new().call("deserialize", {"version": 1, "cells": [[1, 2, 3, 0]]})), "4 fields as v1")
	_check("explore_v2_wrong_length_rejected", not bool(ExplorationScript.new().call("deserialize", {"version": 2, "cells": [[1, 2, 3, 1, 2, 1]]})), "6 fields as v2")
	_check("explore_duplicate_coords_rejected", not bool(ExplorationScript.new().call("deserialize", {"version": 2, "cells": [[1, 2, 3, 0, 0, 0, 0], [1, 2, 3, 0, 0, 0, 0]]})), "duplicate")
	_check("explore_bad_terrain_rejected", not bool(ExplorationScript.new().call("deserialize", {"version": 2, "cells": [[1, 2, 99, 0, 0, 0, 0]]})), "terrain=99")
	_check("explore_byte_terrain_rejected", not bool(ExplorationScript.new().call("deserialize", {"version": 2, "cells": [[1, 2, 0, 101, 0, 0, 0]]})), "as v2")
	_check("explore_bad_vein_pair_rejected", not bool(ExplorationScript.new().call("deserialize", {"version": 2, "cells": [[1, 2, 0, 1, 0, 0, 0]]})), "id=1 remaining=0")
	_check("explore_bad_ground_pair_rejected", not bool(ExplorationScript.new().call("deserialize", {"version": 2, "cells": [[1, 2, 0, 0, 0, 2, 0]]})), "pile id=2 count=0")
	_check("explore_mixed_species_rejected", not bool(ExplorationScript.new().call("deserialize", {"version": 2, "cells": [[1, 2, 0, 1, 2, 2, 1]]})), "iron vein copper pile")
	# JSON has a single number type, so the on-disk form of an integer is a
	# float. An integral float must be accepted (and normalised to int); a
	# fractional one must never be truncated into a legal value.
	var float_ok: Object = ExplorationScript.new()
	var float_accepted: bool = bool(float_ok.call("deserialize", {"version": 2.0, "cells": [[1, 2, 0, 1.0, 2.0, 1, 1]]}))
	var float_ore: Dictionary = float_ok.call("get_remembered_ore", Vector2i(1, 2))
	_check("explore_integral_float_accepted", float_accepted and int(float_ore.get("ore_id", -1)) == 1, "json numbers arrive as floats")
	_check("explore_fractional_field_rejected", not bool(ExplorationScript.new().call("deserialize", {"version": 2, "cells": [[1, 2, 0, 1.5, 2, 1, 1]]})), "1.5 ore id")
	_check("explore_string_field_rejected", not bool(ExplorationScript.new().call("deserialize", {"version": 2, "cells": [[1, 2, 0, "1", 2, 1, 1]]})), "string ore id")

	# A rejected payload must not clear or partially replace existing memory.
	var keep: Object = ExplorationScript.new()
	keep.call("mark_visible", Vector2i(9, 9), 2, {"ore_id": 2, "remaining": 3, "ground_id": 0, "ground_count": 0})
	var before_count: int = int(keep.call("cell_count"))
	var before_ore: Dictionary = keep.call("get_remembered_ore", Vector2i(9, 9))
	var rejected: bool = bool(keep.call("deserialize", {"version": 2, "cells": [[9, 9, 2, 0, 0, 0, 0], [1, 1, 0, 1, 0, 0, 0]]}))
	var after_ore: Dictionary = keep.call("get_remembered_ore", Vector2i(9, 9))
	_check("explore_rejected_payload_keeps_state", (not rejected) and int(keep.call("cell_count")) == before_count and after_ore == before_ore, "count=%d" % int(keep.call("cell_count")))

	var empty: Object = ExplorationScript.new()
	empty.call("mark_visible", Vector2i(1, 1), 2)
	_check("explore_empty_payload_clears", bool(empty.call("deserialize", {})) and int(empty.call("cell_count")) == 0, "cells=0")


## --- fog states and commands ----------------------------------------------

func _run_fog_checks() -> void:
	_controller.call("select_colonist", 0)
	await _wait_frames(4)
	var state_iron: int = int(_controller.call("tile_state", IRON_TILE))
	_check("fog_anchor_visible", state_iron == ExplorationScript.VISIBLE, "state=%d" % state_iron)
	var info: Dictionary = _controller.call("surface_ore_info", IRON_TILE)
	_check("fog_visible_reports_real_ore", int(info.get("ore_id", -1)) == SurfaceOreScript.ORE_IRON and int(info.get("remaining", -1)) == 3, str(info))
	_check("fog_visible_rendered_vein", str(_controller.call("rendered_ore_kind", IRON_TILE)) == "iron_vein", str(_controller.call("rendered_ore_kind", IRON_TILE)))

	# Find an ore cell outside the current vision.
	var start: Vector2i = ExplorationScript.world_pos_to_tile(_controller.call("colonist_positions")[0])
	var far_ore := Vector2i(-9999, -9999)
	for dy in range(-60, 61):
		for dx in range(-60, 61):
			var tile := Vector2i(start.x + dx, start.y + dy)
			if absi(dx) <= 10 and absi(dy) <= 10:
				continue
			if int(_controller.call("tile_state", tile)) != ExplorationScript.UNEXPLORED:
				continue
			var ref: Dictionary = ChunkGeneratorScript.surface_ore_at_world(tile.x, tile.y)
			if int(ref.get("id", 0)) != 0:
				far_ore = tile
				break
		if far_ore.x != -9999:
			break
	_check("fog_unexplored_ore_exists", far_ore.x != -9999, str(far_ore))
	_check("fog_unexplored_state", int(_controller.call("tile_state", far_ore)) == ExplorationScript.UNEXPLORED, "tile=%s" % str(far_ore))
	_check("fog_unexplored_hides_info", (_controller.call("surface_ore_info", far_ore) as Dictionary).is_empty(), "no data")
	_check("fog_unexplored_not_rendered", str(_controller.call("rendered_ore_kind", far_ore)) == "none", str(_controller.call("rendered_ore_kind", far_ore)))
	_check("fog_hidden_not_mineable", not bool(_controller.call("is_mineable_ore", far_ore)), "not mineable")

	# Plain ground keeps the MVP-01 move behaviour.
	var plain := Vector2i(-9999, -9999)
	for dy in range(-6, 7):
		for dx in range(-6, 7):
			var tile := Vector2i(start.x + dx, start.y + dy)
			if tile == start or int(_controller.call("tile_state", tile)) != ExplorationScript.VISIBLE:
				continue
			var ore: Dictionary = _live_ore(tile)
			if not ore.is_empty() and int(ore.get("ore_id", 0)) == 0:
				plain = tile
				break
		if plain.x != -9999:
			break
	_check("cmd_plain_ground_is_move", str(_controller.call("command_selected_at", _center(plain))) == "move", "tile=%s" % str(plain))


func _run_mining_checks() -> void:
	_controller.call("set_colonist_speed", 0, 2400.0)
	_controller.call("set_colonist_work_period", 0, 1.0)
	_controller.call("select_colonist", 0)
	var command: String = str(_controller.call("command_selected_at", _center(IRON_TILE)))
	_check("cmd_visible_ore_is_mine", command == "mine", command)
	var work: Dictionary = _controller.call("colonist_work_state", 0)
	_check("cmd_work_target_recorded", bool(work.get("has_target", false)) and work.get("tile") == IRON_TILE, str(work))
	var colonist: Node2D = get_parent().get_node("Colonists/Colonist0") as Node2D
	var approach_tile: Vector2i = ExplorationScript.world_pos_to_tile(colonist.get("move_target"))
	var chebyshev: int = maxi(absi(approach_tile.x - IRON_TILE.x), absi(approach_tile.y - IRON_TILE.y))
	_check("cmd_approach_adjacent", chebyshev == 1 and approach_tile != IRON_TILE, "approach=%s" % str(approach_tile))

	var started: bool = await _wait_until(func(): return bool((_controller.call("colonist_work_state", 0) as Dictionary).get("working", false)), 500)
	_check("mine_work_started", started, str(_controller.call("colonist_work_state", 0)))
	_check("mine_not_standing_on_ore", ExplorationScript.world_pos_to_tile(colonist.global_position) != IRON_TILE, "colonist=%s" % str(ExplorationScript.world_pos_to_tile(colonist.global_position)))

	var first: bool = await _wait_until(func(): return int(_live_ore(IRON_TILE).get("remaining", -1)) == 2, 500)
	var ore_after_first: Dictionary = _live_ore(IRON_TILE)
	_check("mine_first_cycle", first and int(ore_after_first.get("ore_id", -1)) == SurfaceOreScript.ORE_IRON and int(ore_after_first.get("ground_count", -1)) == 1, str(ore_after_first))
	var fog_obj: Object = _controller.get("fog")
	var remembered_iron: Dictionary = (fog_obj.get("state") as Object).call("get_remembered_ore", IRON_TILE)
	_check("mine_fog_memory_updated", int(remembered_iron.get("ore_remaining", -1)) == 2, str(remembered_iron))
	_check("mine_rendered_vein_and_pile", str(_controller.call("rendered_ore_kind", IRON_TILE)) == "iron_both", str(_controller.call("rendered_ore_kind", IRON_TILE)))

	_controller.call("set_colonist_work_period", 0, WORK_PERIOD)
	var second: bool = await _wait_until(func(): return int(_live_ore(IRON_TILE).get("remaining", -1)) == 1, 500)
	_check("mine_second_cycle", second and int(_live_ore(IRON_TILE).get("ground_count", -1)) == 2, str(_live_ore(IRON_TILE)))

	var third: bool = await _wait_until(func(): return int(_live_ore(IRON_TILE).get("ore_id", -1)) == 0, 500)
	var depleted: Dictionary = _live_ore(IRON_TILE)
	_check("mine_depletes_vein", third and int(depleted.get("remaining", -1)) == 0 and int(depleted.get("ground_count", -1)) == 3, str(depleted))
	_check("mine_depleted_rendered_as_pile", str(_controller.call("rendered_ore_kind", IRON_TILE)) == "iron_pile", str(_controller.call("rendered_ore_kind", IRON_TILE)))
	var cleared: bool = await _wait_until(func(): return not bool((_controller.call("colonist_work_state", 0) as Dictionary).get("has_target", true)), 200)
	_check("mine_command_cleared_on_depletion", cleared, str(_controller.call("colonist_work_state", 0)))
	_check("mine_depleted_not_mineable", not bool(_controller.call("is_mineable_ore", IRON_TILE)), "depleted")



## --- persistence in-process ------------------------------------------------

func _find_chunk_record(raw: Dictionary, chunk_coord: Vector2i) -> Dictionary:
	var key: String = ChunkCoordsScript.chunk_key(chunk_coord)
	for item in (raw.get("modified_chunks", []) as Array):
		if item is Dictionary and str((item as Dictionary).get("key", "")) == key:
			return item as Dictionary
	return {}


func _shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	var err: int = img.save_png(path)
	_check("shot_%s" % tag, err == OK, path)


func _run_persistence_checks() -> void:
	var slot: String = str(_controller.call("session_slot"))
	_check("save_session_slot", slot == SLOT, "slot=%s" % slot)
	_check("save_ok", bool(_controller.call("save_slot", slot)), str(_controller.call("last_save_error")))
	var raw: Dictionary = _read_raw_slot(slot)
	# The root format moved to v3 in MVP-02C-A; the assertion tracks the current
	# constant instead of hardcoding a number that this suite does not own.
	_check("save_root_version_current", int(raw.get("version", -1)) == WorldSaveScript.VERSION, "version=%s expected=%d" % [str(raw.get("version")), WorldSaveScript.VERSION])
	_check("save_surface_version", int(raw.get("surface_resource_generator_version", -1)) == 1, "surface_version=1")
	var chunk_coord: Vector2i = ChunkCoordsScript.world_to_chunk(IRON_TILE)
	var record: Dictionary = _find_chunk_record(raw, chunk_coord)
	_check("save_chunk_written", not record.is_empty(), "key=%s" % ChunkCoordsScript.chunk_key(chunk_coord))
	_check("save_chunk_has_item_stacks", record.has("item_stacks") and not record.has("ground_ore_ids_b64")
		and not record.has("ground_ore_counts_b64"), "v4 stacks only")
	var file_ore: Dictionary = _ore_in_file(slot, IRON_TILE)
	_check("save_depleted_vein_in_file", int(file_ore.get("ore_id", -1)) == 0 and int(file_ore.get("remaining", -1)) == 0, str(file_ore))
	_check("save_pile_in_file", int(file_ore.get("ground_id", -1)) == SurfaceOreScript.ORE_IRON and int(file_ore.get("ground_count", -1)) == 3, str(file_ore))
	_check("save_terrain_hash_preserved", _record_terrain_hash(record) == _terrain_hash_of(ChunkGeneratorScript.generate(chunk_coord)), "terrain unchanged by mining")

	# Move residents outside the origin chunk as well as moving the camera.
	# Otherwise simulation pins keep it active throughout the cache and LRU checks.
	var positions: Array = _controller.call("colonist_positions")
	for index in positions.size():
		_controller.call("teleport_colonist", index, _center(Vector2i(-1 - index, 1)))
	var stats_before: Dictionary = _controller.call("get_streamer_stats")
	_move_camera(Vector2i(220, 220))
	var left_active: bool = await _wait_until(func(): return not bool(_controller.call("chunk_active", chunk_coord)), 700)
	_move_camera(Vector2i(0, 0))
	await _wait_frames(4)
	_check("unload_chunk_left_active", left_active, "chunk=%s" % str(chunk_coord))
	_check("unload_counter_increased", int((_controller.call("get_streamer_stats") as Dictionary).get("unloaded", 0)) > int(stats_before.get("unloaded", 0)), "unloaded")
	var reloaded: bool = await _wait_until(func(): return bool(_controller.call("chunk_active", chunk_coord)), 700)
	var after_cache: Dictionary = _live_ore(IRON_TILE)
	_check("cache_reload_depleted", reloaded and int(after_cache.get("ore_id", -1)) == 0 and int(after_cache.get("remaining", -1)) == 0, str(after_cache))
	_check("cache_reload_pile", int(after_cache.get("ground_count", -1)) == 3, str(after_cache))
	_check("cache_used_on_reload", int((_controller.call("get_streamer_stats") as Dictionary).get("cache_hits", 0)) > 0, "cache_hits>0")

	# LRU eviction: walk far enough to fill and evict the cache, then come back.
	for step in range(1, 18):
		_move_camera(Vector2i(step * 4 * 32, 0))
		await _wait_frames(45)
	_check("lru_cache_reached_limit", int(_controller.call("cache_size")) >= 256, "cache=%d" % int(_controller.call("cache_size")))
	_check("lru_chunk_evicted_from_cache", not bool(_controller.call("chunk_cached", chunk_coord)), "evicted")
	_move_camera(Vector2i(0, 0))
	var back_active: bool = await _wait_until(func(): return bool(_controller.call("chunk_active", chunk_coord)), 700)
	for index in positions.size():
		_controller.call("teleport_colonist", index, positions[index])
	await _wait_frames(4)
	var after_lru: Dictionary = _live_ore(IRON_TILE)
	_check("lru_reload_depleted", back_active and int(after_lru.get("ore_id", -1)) == 0 and int(after_lru.get("ground_count", -1)) == 3, str(after_lru))
	_check("lru_reload_rendered_as_pile", str(_controller.call("rendered_ore_kind", IRON_TILE)) == "iron_pile", str(_controller.call("rendered_ore_kind", IRON_TILE)))
	# Let the neighbourhood stream back in before the evidence screenshot.
	await _wait_until(func(): return int((_controller.call("get_streamer_stats") as Dictionary).get("active_chunks", 0)) >= 9, 600)
	await _shot("01_depleted_pile_after_reload")

	# Prove the controller's public load_slot() path itself restores fog memory.
	# Clear the live state first so this cannot pass by retaining the old in-memory
	# cells from before the load.
	var saved_exploration: Dictionary = raw.get("exploration", {})
	var saved_cell_count: int = (saved_exploration.get("cells", []) as Array).size()
	var cleared: bool = bool(_controller.call("apply_exploration", {"version": ExplorationScript.STATE_VERSION, "cells": []}))
	var loaded_result: Dictionary = _controller.call("load_slot", slot)
	var restored_cell_count: int = int((_controller.call("get_fog_stats") as Dictionary).get("explored_tiles", 0))
	# Loading restores saved positions after their chunks stream in. Wait for
	# that handoff before teleporting the miners to the next fixture.
	var ready := await _wait_until(func(): return not _controller.call("actor_location_restore_pending"), 700)
	_check("load_slot_residents_restored", ready and not _controller.call("save_blocked")
		and _controller.call("colonist_positions") == positions, "saved residents restored")
	_check("load_slot_clear_precondition", cleared and restored_cell_count >= 0, "cleared")
	_check("load_slot_restores_exploration", bool(loaded_result.get("ok", false)) and saved_cell_count > 0 and restored_cell_count >= saved_cell_count, "saved=%d restored=%d" % [saved_cell_count, restored_cell_count])



func _record_terrain_hash(record: Dictionary) -> String:
	var bytes: PackedByteArray = Marshalls.base64_to_raw(str(record.get("tiles_b64", "")))
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish().hex_encode()


func _terrain_hash_of(chunk: Object) -> String:
	return chunk.hash_tiles()


## --- version 1 -> 2 migration ---------------------------------------------

func _run_migration_checks() -> void:
	_clear_slot(MIGRATE_SLOT)
	var generated: Object = ChunkGeneratorScript.generate(Vector2i.ZERO)
	var coord: Vector2i = Vector2i(0, 0)
	var edited_before_hash: String = generated.hash_tiles()
	generated.call("set_tile", Vector2i(5, 5), 4)
	var edited_hash: String = generated.hash_tiles()
	var record: Dictionary = generated.call("serialize_v3_compat")
	for channel_key in ["surface_ore_ids_b64", "surface_ore_remaining_b64", "ground_ore_ids_b64", "ground_ore_counts_b64"]:
		record.erase(channel_key)
	var v1: Dictionary = {
		"format": "uf_world", "version": 1, "generator_version": 1,
		"seed": ChunkCoordsScript.SEED, "chunk_size": ChunkCoordsScript.CHUNK_SIZE,
		"tile_size": ChunkCoordsScript.TILE_SIZE, "ecs_backend": "native",
		"camera_chunk": [0, 0], "world_time": 0.0, "ecs_snapshot": {},
		"modified_chunks": [record],
		"exploration": {"version": 1, "cells": [[1, 2, 3], [-4, -5, 0]]},
	}
	_check("migrate_fixture_written", _write_raw_slot(MIGRATE_SLOT, v1), "version 1 file")
	var ws: Object = WorldSaveScript.new(MIGRATE_SLOT)
	var loaded: Dictionary = ws.call("load_world")
	_check("migrate_load_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	_check("migrate_flag_set", int(loaded.get("migrated_from_version", -1)) == 1, "migrated_from_version=1")
	var migrated: Object = ws.call("load_modified_chunk", ChunkCoordsScript.chunk_key(coord))
	_check("migrate_keeps_terrain", migrated != null and migrated.call("hash_tiles") == edited_hash and int(migrated.call("get_tile", Vector2i(5, 5))) == 4, "terrain edit kept")
	var expected: Object = ChunkGeneratorScript.generate(coord)
	_check("migrate_rebuilds_resources", migrated != null
		and (migrated.get("surface_ore_ids") as PackedByteArray) == (expected.get("surface_ore_ids") as PackedByteArray)
		and (migrated.get("surface_ore_remaining") as PackedByteArray) == (expected.get("surface_ore_remaining") as PackedByteArray)
		and (migrated.get("ground_ore_ids") as PackedByteArray) == (expected.get("ground_ore_ids") as PackedByteArray), "deterministic rebuild")
	var migrated_exploration: Dictionary = loaded.get("exploration", {})
	_check("migrate_keeps_v1_exploration", int(migrated_exploration.get("version", -1)) == 1 and (migrated_exploration.get("cells", []) as Array).size() == 2, "v1 triples returned")

	# The original terrain-only cells migrate to nine-field compact rows.
	var saved: bool = bool(ws.call("save_world", coord, 0.0, {}, [], migrated_exploration))
	_check("migrate_save_ok", saved, str(ws.call("last_save_error")))
	var raw: Dictionary = _read_raw_slot(MIGRATE_SLOT)
	_check("migrate_save_is_current", int(raw.get("version", -1)) == WorldSaveScript.VERSION and int(raw.get("surface_resource_generator_version", -1)) == 1, "version=%d surface=1" % int(raw.get("version", -1)))
	var written: Dictionary = raw.get("exploration", {})
	_check("migrate_save_exploration_v2",
		int(written.get("version", -1)) == ExplorationScript.V4_STATE_VERSION
		and written.cells.size() == 2 and written.cells[0].size() == 9 and written.cells[1].size() == 9,
		"migrated exploration version=%d" % int(written.get("version", -1)))
	var saved_record: Dictionary = _find_chunk_record(raw, coord)
	_check("migrate_save_has_item_stacks", saved_record.has("item_stacks") and not saved_record.has("ground_ore_counts_b64"), "v4 stacks only")
	var reloaded: Object = WorldSaveScript.new(MIGRATE_SLOT)
	var reload_result: Dictionary = reloaded.call("load_world")
	var reloaded_chunk: Object = reloaded.call("load_modified_chunk", ChunkCoordsScript.chunk_key(coord))
	_check("migrate_reload_ok", bool(reload_result.get("ok", false)) and reloaded_chunk != null, str(reload_result.get("error", "")))
	_check("migrate_reload_terrain_kept", reloaded_chunk != null and reloaded_chunk.call("hash_tiles") == edited_hash, "terrain edit survives")
	_check("migrate_reload_resources", reloaded_chunk != null and int(reloaded_chunk.call("get_surface_ore_id", Vector2i(0, 0))) == int(expected.call("get_surface_ore_id", Vector2i(0, 0))), "resources restored")
	_check("migrate_reload_not_migrated", int(reload_result.get("migrated_from_version", -1)) == 0, "v2 load does not migrate again")
	_check("migrate_terrain_edit_differs", edited_hash != edited_before_hash, "fixture really contains an edit")

	# Corrupt version 2 variants must fail whole-load, never migrate.
	var v2_raw: Dictionary = _read_raw_slot(MIGRATE_SLOT)
	_check("v2_missing_channel_rejected", _expect_load_failure(_variant_without_channel(v2_raw), "does not decode"), "missing channel")
	_check("v2_missing_surface_version_rejected", _expect_load_failure(_variant_without_surface_version(v2_raw), "surface_resource_generator_version"), "missing surface version")
	_check("v2_bad_exploration_rejected", _expect_load_failure(_variant_with_future_exploration(v2_raw), "exploration"), "exploration version STATE_VERSION+1")
	_check("v2_bad_ore_id_rejected", _expect_load_failure(_variant_with_bad_ore(v2_raw), "does not decode"), "ore id 9")
	# A failed load must not touch an already staged session (fail-closed). The
	# file on disk is a real corrupt v2 save, so the load fails on validation,
	# not because the file happens to be missing.
	var staged_slot: String = "mvp02b_reject_state"
	var corrupt_raw: Dictionary = _variant_with_bad_ore(_read_raw_slot(MIGRATE_SLOT))
	_check("reject_fixture_written", _write_raw_slot(staged_slot, corrupt_raw), "corrupt v2 save on disk")
	var staged_ws: Object = WorldSaveScript.new(staged_slot)
	var held: Object = ChunkDataScript.new(Vector2i(7, 7))
	held.call("mine_one_unit", Vector2i(1, 1))
	staged_ws.call("save_modified_chunk", held)
	var before_keys: Array = staged_ws.call("modified_keys")
	var reject_result: Dictionary = staged_ws.call("load_world")
	_check("reject_fails_on_validation", (not bool(reject_result.get("ok", true))) and str(reject_result.get("error", "")).contains("does not decode"), str(reject_result.get("error", "")))
	_check("reject_keeps_session_state", JSON.stringify(staged_ws.call("modified_keys")) == JSON.stringify(before_keys), "state kept")


func _write_temp_slot(slot: String, data: Dictionary) -> void:
	_clear_slot(slot)
	_write_raw_slot(slot, data)


func _expect_load_failure(data: Dictionary, error_fragment: String) -> bool:
	_write_temp_slot("mvp02b_corrupt", data)
	var ws: Object = WorldSaveScript.new("mvp02b_corrupt")
	var result: Dictionary = ws.call("load_world")
	if bool(result.get("ok", true)):
		return false
	return str(result.get("error", "")).contains(error_fragment)


func _variant_without_channel(raw: Dictionary) -> Dictionary:
	var copy: Dictionary = raw.duplicate(true)
	for item in (copy.get("modified_chunks", []) as Array):
		var record: Dictionary = item as Dictionary
		if not record.has("tiles_b64"):
			continue
		var stacks: Array = record.get("item_stacks", [])
		if stacks.is_empty():
			stacks.append({"stack_id": "bad:0", "item_type_id": "ore.iron", "count": 0, "cell_index": 0})
			record["item_stacks"] = stacks
		else:
			(stacks[0] as Dictionary)["count"] = 0
		break
	return copy


func _variant_without_surface_version(raw: Dictionary) -> Dictionary:
	var copy: Dictionary = raw.duplicate(true)
	copy.erase("surface_resource_generator_version")
	return copy


func _variant_with_future_exploration(raw: Dictionary) -> Dictionary:
	var copy: Dictionary = raw.duplicate(true)
	# One past the version this build writes (3 since Issue #21), so the loader
	# has to reject it instead of silently decoding a row it does not know.
	copy["exploration"] = {"version": ExplorationScript.STATE_VERSION + 1, "cells": []}
	return copy


func _variant_with_bad_ore(raw: Dictionary) -> Dictionary:
	var copy: Dictionary = raw.duplicate(true)
	for item in (copy.get("modified_chunks", []) as Array):
		var record: Dictionary = item as Dictionary
		if record.has("tiles_b64"):
			record["surface_ore_ids_b64"] = _channel_b64(0, 9)
			break
	return copy


## --- dense ore cluster: interruption, save failure, memory isolation --------

## Deterministic search for a cell with at least three ore neighbours, using
## generated chunk data (no per-tile noise construction).
func _find_ore_cluster() -> Vector2i:
	var offsets: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	for cy in range(-3, 0):
		for cx in range(-3, 0):
			var chunk: Object = ChunkGeneratorScript.generate(Vector2i(cx, cy))
			var origin: Vector2i = ChunkCoordsScript.chunk_to_world_origin(Vector2i(cx, cy))
			for ly in range(1, 31):
				for lx in range(1, 31):
					if int(chunk.call("get_surface_ore_id", Vector2i(lx, ly))) == 0:
						continue
					var neighbours: int = 0
					for off in offsets:
						if int(chunk.call("get_surface_ore_id", Vector2i(lx, ly) + off)) != 0:
							neighbours += 1
					if neighbours >= 3:
						return origin + Vector2i(lx, ly)
	return Vector2i(-9999, -9999)


func _setup_ore_area(tile: Vector2i) -> void:
	_move_camera(tile)
	_controller.call("teleport_colonist", 0, _center(tile + Vector2i(1, 1)))
	_controller.call("teleport_colonist", 1, _center(tile + Vector2i(-2, -2)))
	await _wait_until(func(): return bool(_controller.call("chunk_active", ChunkCoordsScript.world_to_chunk(tile))), 500)
	await _wait_frames(20)
	# Evidence screenshots look at the whole neighbourhood, not one chunk.
	await _wait_until(func(): return int((_controller.call("get_streamer_stats") as Dictionary).get("active_chunks", 0)) >= 9, 600)


func _run_cluster_checks() -> void:
	var cluster: Vector2i = _find_ore_cluster()
	_check("cluster_found", cluster.x != -9999, str(cluster))
	if cluster.x == -9999:
		return
	await _setup_ore_area(cluster)
	_controller.call("select_colonist", 0)
	await _shot("02_ore_cluster_visible")

	# 1) Interruption: an unfinished cycle takes nothing.
	_interrupt_tile = _find_visible_ore([])
	_check("mine_interrupt_target_found", _interrupt_tile.x != -9999, str(_interrupt_tile))
	_controller.call("set_colonist_work_period", 0, LONG_PERIOD)
	_controller.call("teleport_colonist", 0, _center(_interrupt_tile + Vector2i(0, 1)))
	_controller.call("command_selected_mine", _interrupt_tile)
	var started: bool = await _wait_until(func(): return bool((_controller.call("colonist_work_state", 0) as Dictionary).get("working", false)), 200)
	await _wait_frames(12)
	_controller.call("command_selected_move", _center(_interrupt_tile + Vector2i(3, 3)))
	var interrupted: Dictionary = _live_ore(_interrupt_tile)
	_check("mine_interrupted_no_deduction", started and int(interrupted.get("remaining", -1)) == 3 and int(interrupted.get("ground_count", -1)) == 0, str(interrupted))
	_check("mine_interrupted_clears_command", not bool((_controller.call("colonist_work_state", 0) as Dictionary).get("has_target", true)), str(_controller.call("colonist_work_state", 0)))

	# 2) A completed cycle that fails to save must not lose its ore.
	_controller.call("set_colonist_work_period", 0, WORK_PERIOD)
	var fail_tile: Vector2i = _find_visible_ore([_interrupt_tile])
	_check("save_failure_target_found", fail_tile.x != -9999, str(fail_tile))
	if fail_tile.x != -9999:
		_controller.call("teleport_colonist", 0, _center(fail_tile + Vector2i(0, 1)))
		_controller.call("select_colonist", 0)
		_controller.call("command_selected_mine", fail_tile)
		var mined: bool = await _wait_until(func(): return int(_live_ore(fail_tile).get("remaining", -1)) == 2, 500)
		_controller.call("command_selected_move", _center(fail_tile + Vector2i(3, 0)))
		_check("save_failure_precondition", mined and int(_live_ore(fail_tile).get("ground_count", -1)) == 1, str(_live_ore(fail_tile)))
		var slot: String = str(_controller.call("session_slot"))
		var blocked := _block_save_path(slot)
		_check("save_failure_blocked", blocked, "world.json is a directory")
		if not blocked:
			return
		print("[EXPECTED_FAILURE_INJECTION] slot " + slot + " world.json replaced by a directory; the next save error is deliberate")
		var blocked_save: bool = bool(_controller.call("save_slot", slot))
		_check("save_failure_returns_false", not blocked_save, str(_controller.call("last_save_error")))
		_check("save_failure_keeps_memory", int(_live_ore(fail_tile).get("remaining", -1)) == 2 and int(_live_ore(fail_tile).get("ground_count", -1)) == 1, str(_live_ore(fail_tile)))
		_check("save_failure_keeps_dirty", (_controller.call("collect_modified_keys") as Array).has(ChunkCoordsScript.chunk_key(ChunkCoordsScript.world_to_chunk(fail_tile))), str(_controller.call("collect_modified_keys")))
		var restored := _unblock_save_path(slot)
		_check("restore_disk_before_retry", restored, "original world.json restored")
		if not restored:
			return
		await _wait_frames(2)
		_check("save_retry_ok", bool(_controller.call("save_slot", slot)), str(_controller.call("last_save_error")))
		var retried: Dictionary = _ore_in_file(slot, fail_tile)
		_check("save_retry_written", int(retried.get("remaining", -1)) == 2 and int(retried.get("ground_count", -1)) == 1, str(retried))

	# 3) Hidden tile: remembered values must not be refreshed from live data.
	_hidden_tile = _find_visible_ore([_interrupt_tile, fail_tile])
	_check("hidden_target_found", _hidden_tile.x != -9999, str(_hidden_tile))
	if _hidden_tile.x != -9999:
		_controller.call("teleport_colonist", 0, _center(_hidden_tile + Vector2i(0, 1)))
		_controller.call("select_colonist", 0)
		_controller.call("command_selected_mine", _hidden_tile)
		var observed: bool = await _wait_until(func(): return int(_live_ore(_hidden_tile).get("remaining", -1)) == 2, 500)
		_controller.call("command_selected_move", _center(_hidden_tile + Vector2i(3, 3)))
		await _wait_frames(4)
		var fog_obj: Object = _controller.get("fog")
		var memory_before: Dictionary = (fog_obj.get("state") as Object).call("get_remembered_ore", _hidden_tile)
		_check("hidden_memory_observed", observed and int(memory_before.get("ore_remaining", -1)) == 2, str(memory_before))
		# Leave the area but keep the chunk loaded (camera does not follow).
		_controller.call("teleport_colonist", 0, _center(_hidden_tile + Vector2i(40, 40)))
		_controller.call("teleport_colonist", 1, _center(_hidden_tile + Vector2i(44, 40)))
		var explored: bool = await _wait_until(func(): return int(_controller.call("tile_state", _hidden_tile)) == ExplorationScript.EXPLORED, 200)
		_check("hidden_tile_explored", explored, "state=%d" % int(_controller.call("tile_state", _hidden_tile)))
		_check("hidden_tile_chunk_active", bool(_controller.call("chunk_active", ChunkCoordsScript.world_to_chunk(_hidden_tile))), "active")
		var injected: bool = bool(_controller.call("debug_set_surface_ore", _hidden_tile, SurfaceOreScript.ORE_IRON, 9))
		var live_after: Dictionary = _live_ore(_hidden_tile)
		var memory_after: Dictionary = (fog_obj.get("state") as Object).call("get_remembered_ore", _hidden_tile)
		_check("hidden_live_value_changed", injected and int(live_after.get("remaining", -1)) == 9, str(live_after))
		_check("hidden_memory_not_refreshed", int(memory_after.get("ore_remaining", -1)) == 2, str(memory_after))
		_check("hidden_info_hidden", (_controller.call("surface_ore_info", _hidden_tile) as Dictionary).is_empty(), "no data")
		_check("hidden_not_mineable", not bool(_controller.call("is_mineable_ore", _hidden_tile)), "not mineable")
		var kind: String = str(_controller.call("rendered_ore_kind", _hidden_tile))
		_check("hidden_rendered_dim_memory", kind.begins_with("dim_") and kind.contains("iron"), kind)

		# The saved exploration payload must carry the *remembered* 2 units, not
		# the hidden live value of 9 the player never saw.
		var hidden_slot: String = str(_controller.call("session_slot"))
		_check("hidden_memory_save_ok", bool(_controller.call("save_slot", hidden_slot)), str(_controller.call("last_save_error")))
		var saved_cell: Array = _exploration_cell_in_file(hidden_slot, _hidden_tile)
		_check("hidden_save_keeps_memory", saved_cell.size() == 9
			and int(saved_cell[3]) == SurfaceOreScript.ORE_IRON and int(saved_cell[4]) == 2
			and int(saved_cell[7]) == PlantTypesScript.NONE and int(saved_cell[8]) == 0,
			str(saved_cell))
		await _shot("03_dim_surface_ore_memory")


## --- full run --------------------------------------------------------------

func _run_full() -> void:
	_clear_slot(SLOT)
	_clear_slot(MIGRATE_SLOT)
	_clear_slot("mvp02b_reject_state")
	_clear_slot("mvp02b_corrupt")
	await _wait_frames(150)

	_run_generation_checks()
	_run_chunk_data_checks()
	_run_exploration_checks()
	await _run_fog_checks()
	await _run_mining_checks()
	await _run_persistence_checks()
	_run_migration_checks()
	await _run_cluster_checks()
	var ore_ops: Dictionary = _controller.call("get_tile_ops_stats")
	_check("ore_overlay_ops_accounted", int(ore_ops.get("ore_set_total", 0)) > 0 and int(ore_ops.get("ore_erased_total", 0)) > 0, str(ore_ops))

	_report["ok"] = _all_checks_ok()
	_write_report(REPORT_PATH)
	_print_summary("MVP02B_ORE")
	get_tree().quit(int(_report.get("_runner_exit_code", 1)))


## --- restart: prepare / verify --------------------------------------------

func _run_prepare() -> void:
	await _wait_frames(150)
	_controller.call("select_colonist", 0)
	_controller.call("set_colonist_work_period", 0, WORK_PERIOD)
	var before: Dictionary = _live_ore(IRON_TILE)
	_check("prepare_start_has_ore", int(before.get("ore_id", -1)) == SurfaceOreScript.ORE_IRON and int(before.get("remaining", -1)) == 3, str(before))
	_controller.call("teleport_colonist", 0, _center(IRON_TILE + Vector2i(1, 0)))
	_controller.call("command_selected_mine", IRON_TILE)
	var mined: bool = await _wait_until(func(): return int(_live_ore(IRON_TILE).get("remaining", -1)) == 2, 500)
	_controller.call("command_selected_move", _center(IRON_TILE + Vector2i(3, 0)))
	var after: Dictionary = _live_ore(IRON_TILE)
	_check("prepare_one_cycle", mined and int(after.get("remaining", -1)) == 2 and int(after.get("ground_count", -1)) == 1, str(after))

	# Create an explored-but-hidden resource-memory cell far outside the next
	# process's initial spawn vision. This catches startup paths that validate the
	# save but forget to apply its exploration payload to FogController.
	var memory_tile: Vector2i = _find_far_memory_tile()
	_check("prepare_memory_tile_found", memory_tile.x != -9999, str(memory_tile))
	if memory_tile.x != -9999:
		_controller.call("teleport_colonist", 0, _center(memory_tile))
		_move_camera(memory_tile)
		var memory_chunk: Vector2i = ChunkCoordsScript.world_to_chunk(memory_tile)
		var memory_chunk_loaded: bool = await _wait_until(func(): return bool(_controller.call("chunk_active", memory_chunk)), 700)
		var memory_injected: bool = memory_chunk_loaded and bool(_controller.call("debug_set_surface_ore", memory_tile, SurfaceOreScript.ORE_IRON, 2))
		await _wait_frames(3)
		var memory_observed: Dictionary = (_controller.get("fog") as Object).get("state").call("get_remembered_ore", memory_tile)
		_check("prepare_memory_observed_live", memory_injected and int(memory_observed.get("ore_id", -1)) == SurfaceOreScript.ORE_IRON and int(memory_observed.get("ore_remaining", -1)) == 2, str(memory_observed))
		_controller.call("teleport_colonist", 0, _center(memory_tile + Vector2i(40, 40)))
		_controller.call("teleport_colonist", 1, _center(memory_tile + Vector2i(48, 40)))
		var memory_hidden: bool = await _wait_until(func(): return int(_controller.call("tile_state", memory_tile)) == ExplorationScript.EXPLORED, 200)
		_check("prepare_memory_becomes_explored", memory_hidden, "state=%d" % int(_controller.call("tile_state", memory_tile)))
		var hidden_memory: Dictionary = (_controller.get("fog") as Object).get("state").call("get_remembered_ore", memory_tile)
		_check("prepare_memory_snapshot_saved", int(hidden_memory.get("ore_id", -1)) == SurfaceOreScript.ORE_IRON and int(hidden_memory.get("ore_remaining", -1)) == 2, str(hidden_memory))

	var slot: String = str(_controller.call("session_slot"))
	_check("prepare_slot", slot == RESTART_SLOT, slot)
	_check("prepare_save_ok", bool(_controller.call("save_slot", slot)), str(_controller.call("last_save_error")))
	var memory_file_cell: Array = _exploration_cell_in_file(slot, memory_tile)
	_check("prepare_memory_written_to_file", memory_tile.x == -9999 or (memory_file_cell.size() == 9 and int(memory_file_cell[3]) == SurfaceOreScript.ORE_IRON and int(memory_file_cell[4]) == 2), str(memory_file_cell))
	_report["expected"] = {"tile": [IRON_TILE.x, IRON_TILE.y], "remaining": 2, "ground_id": SurfaceOreScript.ORE_IRON, "ground_count": 1, "memory_tile": [memory_tile.x, memory_tile.y]}
	_report["ok"] = _all_checks_ok()
	_write_report(RESTART_REPORT_PATH + ".prepare")
	_print_summary("MVP02B_PREPARE")
	get_tree().quit(int(_report.get("_runner_exit_code", 1)))


func _run_verify() -> void:
	var autoload_result: Dictionary = _controller.get("session_autoload_result")
	_check("verify_autoload_ok", bool(autoload_result.get("ok", false)), str(autoload_result.get("error", "")))
	_check("verify_restored_chunks", int(autoload_result.get("restored_chunks", 0)) >= 1, "restored=%d" % int(autoload_result.get("restored_chunks", 0)))
	var loaded: bool = await _wait_until(func(): return bool(_controller.call("chunk_active", ChunkCoordsScript.world_to_chunk(IRON_TILE))), 500)
	var live: Dictionary = _live_ore(IRON_TILE)
	_check("verify_chunk_active", loaded, "active")
	_check("verify_remaining", int(live.get("remaining", -1)) == 2, str(live))
	_check("verify_pile", int(live.get("ground_id", -1)) == SurfaceOreScript.ORE_IRON and int(live.get("ground_count", -1)) == 1, str(live))
	_check("verify_vein_present", int(live.get("ore_id", -1)) == SurfaceOreScript.ORE_IRON, str(live))
	var work: Dictionary = _controller.call("colonist_work_state", 0)
	_check("verify_no_work_progress", not bool(work.get("has_target", true)), str(work))
	var file_state: Dictionary = _ore_in_file(RESTART_SLOT, IRON_TILE)
	_check("verify_file_state", int(file_state.get("remaining", -1)) == 2 and int(file_state.get("ground_count", -1)) == 1, str(file_state))
	# The saved memory tile is outside the default spawn vision. A successful
	# autoload must restore it as EXPLORED with its last-seen resource snapshot.
	var prep_file: FileAccess = FileAccess.open(RESTART_REPORT_PATH + ".prepare", FileAccess.READ)
	var prep_report: Dictionary = {}
	if prep_file != null:
		var prep_parsed: Variant = JSON.parse_string(prep_file.get_as_text())
		prep_file.close()
		if prep_parsed is Dictionary:
			prep_report = prep_parsed as Dictionary
	var expected: Dictionary = prep_report.get("expected", {})
	var memory_coords: Variant = expected.get("memory_tile", [])
	var memory_tile := Vector2i(-9999, -9999)
	if memory_coords is Array and (memory_coords as Array).size() == 2:
		memory_tile = Vector2i(int(memory_coords[0]), int(memory_coords[1]))
	var fog_obj: Object = _controller.get("fog")
	var fog_state: Object = fog_obj.get("state")
	var restored_memory: Dictionary = fog_state.call("get_remembered_ore", memory_tile)
	_check("verify_exploration_memory_restored", memory_tile.x != -9999 and int(_controller.call("tile_state", memory_tile)) == ExplorationScript.EXPLORED and int(restored_memory.get("ore_id", -1)) == SurfaceOreScript.ORE_IRON and int(restored_memory.get("ore_remaining", -1)) == 2, str({"tile": memory_tile, "state": _controller.call("tile_state", memory_tile), "memory": restored_memory}))
	if memory_tile.x != -9999:
		_move_camera(memory_tile)
		var memory_chunk: Vector2i = ChunkCoordsScript.world_to_chunk(memory_tile)
		var memory_loaded: bool = await _wait_until(func(): return bool(_controller.call("chunk_active", memory_chunk)), 700)
		_check("verify_explored_ore_renders_from_memory", memory_loaded and str(_controller.call("rendered_ore_kind", memory_tile)) == "dim_iron_vein", str(_controller.call("rendered_ore_kind", memory_tile)))
	_report["ok"] = _all_checks_ok()
	_write_report(RESTART_REPORT_PATH + ".verify")
	_print_summary("MVP02B_VERIFY")
	get_tree().quit(int(_report.get("_runner_exit_code", 1)))


## --- startup with an unreadable / unmigratable v2 save ---------------------

func _prepare_broken_slot() -> void:
	_clear_slot(BROKEN_SLOT)
	_clear_slot(RECOVERED_SLOT)
	var chunk: Object = ChunkGeneratorScript.generate(Vector2i.ZERO)
	chunk.call("mine_one_unit", Vector2i(2, 3))
	var record: Dictionary = chunk.call("serialize_v3_compat")
	var exploration: Dictionary = _exploration_v2([])
	match _broken_kind:
		"ore":
			record["surface_ore_ids_b64"] = _channel_b64(0, 9)
		"exploration":
			exploration = {"version": ExplorationScript.STATE_VERSION + 1, "cells": []}
		"missing-channel":
			record.erase("ground_ore_counts_b64")
		_:
			record["surface_ore_ids_b64"] = _channel_b64(0, 9)
	var data: Dictionary = _valid_v2_world([record], exploration)
	_write_raw_slot(BROKEN_SLOT, data)
	_broken_hash = _slot_hash(BROKEN_SLOT)
	_broken_size = -1
	if FileAccess.file_exists(_slot_path(BROKEN_SLOT)):
		_broken_size = FileAccess.get_file_as_bytes(_slot_path(BROKEN_SLOT)).size()
	_report["broken_slot"] = BROKEN_SLOT
	_report["broken_hash"] = _broken_hash
	_report["broken_size"] = _broken_size


func _run_broken_start() -> void:
	var autoload_result: Dictionary = _controller.get("session_autoload_result")
	_check("b_autoload_requested", not autoload_result.is_empty(), "session_autoload_result set")
	_check("b_autoload_failed", not bool(autoload_result.get("ok", true)), str(autoload_result.get("error", "")))
	_check("b_load_failed_flag", bool(_controller.call("load_failed")), str(_controller.call("load_failed_error")))
	_check("b_save_blocked", bool(_controller.call("save_blocked")), "blocked")
	var diagnostic := str(_controller.call("load_failed_error"))
	_check("b_error_is_diagnostic", not diagnostic.is_empty(), diagnostic)
	if _broken_kind == "exploration":
		_check("b_names_exploration", diagnostic.to_lower().contains("exploration"), diagnostic)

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
	_check("b_recovery_session", str(_controller.call("session_slot")) == RECOVERED_SLOT, "slot=%s" % str(_controller.call("session_slot")))
	await _wait_frames(200)
	var after: Dictionary = _controller.call("get_streamer_stats")
	_check("b_world_streams_after_recovery", int(after.get("active_chunks", 0)) > 0, "active=%d" % int(after.get("active_chunks", 0)))
	_check("b_recovered_save", bool(_controller.call("save_slot", RECOVERED_SLOT)), str(_controller.call("last_save_error")))
	_check("b_recovered_file_written", FileAccess.file_exists(_slot_path(RECOVERED_SLOT)), "recovered slot written")
	_check("b_original_still_intact", _slot_hash(BROKEN_SLOT) == _broken_hash, "sha256 unchanged after recovery")

	_report["ok"] = _all_checks_ok()
	_write_report(BROKEN_REPORT_PREFIX + _broken_kind + ".json")
	_print_summary("MVP02B_BROKEN_START")
	get_tree().quit(int(_report.get("_runner_exit_code", 1)))
