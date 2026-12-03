extends Node

## Issue #28 / SDD-02 Phase 1 verification driver.
##
## Modes (--uf-items-mode=):
##   unit            pure data checks + old-save migration + strict rejection;
##   prepare         real controller -> mine/harvest -> camera unload/reload ->
##                   save to disk, in ONE Godot process;
##   verify          NEW Godot process: read the file prepared above and compare
##                   every stack ID/type/count/cell;
##   migrate_write   write v1 / v2 / v3 fixture files with ground ore;
##   migrate_read    NEW process: migrate those files, compare cell by cell,
##                   rewrite them as v4;
##   migrate_reload  NEW process: read the rewritten v4 files again;
##   shot            graphical screenshot of the real colonist scene.
##
## Exit code is the verdict: 0 all checks passed, 2 at least one failed,
## 3 the fixture/precondition was missing. No log-string parsing is involved.

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkGeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")
const SurfaceOreScript = preload("res://scripts/world/surface_ore.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")
const PlantEcologyScript = preload("res://scripts/world/plant_ecology.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")

const REPORT_PATH: String = "user://issue28_report.json"
const EXPECTED_PATH: String = "user://issue28_expected.json"
const MIGRATE_PATH: String = "user://issue28_migrate_expected.json"
const SLOT: String = "issue28_gui"
const IRON_TILE := Vector2i(2, 3)
const COPPER_TILE := Vector2i(-3, 2)

var _report: Dictionary = {"checks": [], "ok": false, "mode": "", "head": "", "godot": "", "os": ""}
var _checks: Array = []
var _failed: int = 0
var _mode: String = "unit"
var _head: String = ""
var _shot_path: String = ""
var _controller: Object = null

func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-items-mode="):
			_mode = str(arg.trim_prefix("--uf-items-mode="))
		elif arg.begins_with("--uf-head="):
			_head = str(arg.trim_prefix("--uf-head="))
		elif arg.begins_with("--uf-shot-path="):
			_shot_path = str(arg.trim_prefix("--uf-shot-path="))
	_report["mode"] = _mode
	_report["head"] = _head
	_report["godot"] = Engine.get_version_info().get("string", "unknown")
	_report["os"] = OS.get_name()
	_controller = get_parent()
	call_deferred("_dispatch")


func _dispatch() -> void:
	match _mode:
		"unit":
			await _unit_checks()
		"prepare":
			await _prepare_checks()
		"verify":
			_verify_checks()
		"migrate_write":
			_migrate_write()
		"migrate_read":
			_migrate_read()
		"migrate_reload":
			_migrate_reload()
		"shot":
			await _shot_checks()
		_:
			_check("known_mode", false, _mode)
	await _finish()

func _check(name: String, ok: bool, detail: String = "") -> void:
	_checks.append({"name": name, "ok": bool(ok), "detail": detail})
	if not ok:
		_failed += 1
	print("[ISSUE28_CHECK] %s=%s %s" % [name, str(ok), detail])

func _finish() -> void:
	# Let any queued WorkerThreadPool chunk generation finish before quitting:
	# quitting from the first child _ready can otherwise hang engine shutdown.
	await _wait_frames(60)
	var passed: int = _checks.size() - _failed
	_report["checks"] = _checks
	_report["passed"] = passed
	_report["failed"] = _failed
	_report["ok"] = _failed == 0 and _checks.size() > 0
	var f: FileAccess = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()
	var code: int = 0 if _report["ok"] else 2
	print("[ISSUE28_RESULT] mode=%s ok=%s passed=%d failed=%d exit=%d head=%s" % [
		_mode, str(_report["ok"]), passed, _failed, code, _head,
	])
	get_tree().quit(code)


## --- small helpers ---------------------------------------------------------

func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed if parsed is Dictionary else {}


func _write_json(path: String, data: Dictionary) -> bool:
	var dir: String = path.substr(0, path.rfind("/"))
	if dir != "" and DirAccess.make_dir_recursive_absolute(dir) != OK:
		return false
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return true


func _stack_rows(data: Object) -> Array:
	var out: Array = []
	for stack in (data.item_stacks as Array):
		var s: Dictionary = stack as Dictionary
		out.append({
			"stack_id": str(s.get("stack_id", "")),
			"item_type_id": str(s.get("item_type_id", "")),
			"count": int(s.get("count", 0)),
			"cell_index": int(s.get("cell_index", -1)),
		})
	out.sort_custom(func(a, b): return str(a["stack_id"]) < str(b["stack_id"]))
	return out


func _rows_equal(a: Variant, b: Variant) -> bool:
	if not (a is Array) or not (b is Array):
		return false
	if (a as Array).size() != (b as Array).size():
		return false
	for i in (a as Array).size():
		var x: Dictionary = a[i] as Dictionary
		var y: Dictionary = b[i] as Dictionary
		if str(x.get("stack_id", "")) != str(y.get("stack_id", "")):
			return false
		if str(x.get("item_type_id", "")) != str(y.get("item_type_id", "")):
			return false
		if int(x.get("count", -1)) != int(y.get("count", -1)):
			return false
		if int(x.get("cell_index", -1)) != int(y.get("cell_index", -1)):
			return false
	return true


func _wait_frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _wait_until(condition: Callable, frames: int) -> bool:
	for _i in frames:
		if bool(condition.call()):
			return true
		await get_tree().process_frame
	return bool(condition.call())


## --- mode: unit ------------------------------------------------------------

func _unit_checks() -> void:
	_check("registry_three_ids", ItemTypes.is_valid_id(ItemTypes.ID_IRON_ORE)
		and ItemTypes.is_valid_id(ItemTypes.ID_COPPER_ORE)
		and ItemTypes.is_valid_id(ItemTypes.ID_PLANT_MATERIAL)
		and not ItemTypes.is_valid_id("food.berry"), "stable IDs only")
	_check("registry_count_bounds", ItemTypes.is_valid_count(1) and ItemTypes.is_valid_count(255)
		and not ItemTypes.is_valid_count(0) and not ItemTypes.is_valid_count(256), "1..255")
	_check("plant_output_integer_remainder", ItemTypes.plant_output(0.9) == 0
		and ItemTypes.plant_output(1.0) == 1 and ItemTypes.plant_output(2.7) == 2, "floor, no free unit")

	var c: Object = ChunkDataScript.new(Vector2i(0, 0))
	var a: Dictionary = c.call("add_ground_items", Vector2i(1, 1), ItemTypes.ID_IRON_ORE, 260)
	var rows: Array = _stack_rows(c)
	_check("stack_split_at_cap", bool(a.get("ok", false)) and rows.size() == 2
		and int(rows[0]["count"]) == 255 and int(rows[1]["count"]) == 5, str(rows))
	_check("stack_ids_unique_stable", rows[0]["stack_id"] != rows[1]["stack_id"]
		and str(rows[0]["stack_id"]).begins_with("s:"), str(rows))
	var mixed: Dictionary = c.call("add_ground_items", Vector2i(1, 1), ItemTypes.ID_COPPER_ORE, 7)
	var plants: Dictionary = c.call("add_ground_items", Vector2i(1, 1), ItemTypes.ID_PLANT_MATERIAL, 256)
	_check("multi_type_same_cell", bool(mixed.get("ok", false)) and bool(plants.get("ok", false))
		and c.call("get_ground_item_count", Vector2i(1, 1), ItemTypes.ID_IRON_ORE) == 260
		and c.call("get_ground_item_count", Vector2i(1, 1), ItemTypes.ID_COPPER_ORE) == 7
		and c.call("get_ground_item_count", Vector2i(1, 1), ItemTypes.ID_PLANT_MATERIAL) == 256, "3 types / 4 stacks")
	var before_remove: Array = _stack_rows(c)
	var removed: Dictionary = c.call("remove_ground_items", Vector2i(1, 1), ItemTypes.ID_IRON_ORE, 260)
	var after_remove: Array = _stack_rows(c)
	_check("remove_is_exact", bool(removed.get("ok", false)) and after_remove.size() == 3
		and c.call("get_ground_item_count", Vector2i(1, 1), ItemTypes.ID_IRON_ORE) == 0, str(after_remove))
	var old_ids: Dictionary = {}
	for s in before_remove:
		old_ids[str((s as Dictionary)["stack_id"])] = true
	var ids_kept: bool = true
	for s in after_remove:
		if not old_ids.has(str((s as Dictionary)["stack_id"])):
			ids_kept = false
	_check("remaining_ids_unchanged", ids_kept and after_remove.size() == 3, "ids kept")
	var copy: Array = c.call("get_ground_items", Vector2i(1, 1))
	(copy[0] as Dictionary)["count"] = 999
	_check("query_returns_copy", int((c.item_stacks[0] as Dictionary)["count"]) != 999, "no external write")
	_check("illegal_stack_input_rejected", not bool(c.call("add_ground_items", Vector2i(1, 1), "food.berry", 1).get("ok", true))
		and not bool(c.call("add_ground_items", Vector2i(1, 1), ItemTypes.ID_IRON_ORE, 0).get("ok", true))
		and not bool(c.call("remove_ground_items", Vector2i(1, 1), ItemTypes.ID_IRON_ORE, 999).get("ok", true)), "validation")

	# Round-trip, including load-order independence and strict rejection.
	var record: Dictionary = c.call("serialize")
	var d: Object = ChunkDataScript.new()
	_check("v4_roundtrip", bool(d.call("deserialize", record)) and _rows_equal(_stack_rows(d), after_remove), str(_stack_rows(d)))
	var reversed_record: Dictionary = record.duplicate(true)
	(reversed_record["item_stacks"] as Array).reverse()
	var e: Object = ChunkDataScript.new()
	_check("id_independent_of_order", bool(e.call("deserialize", reversed_record)) and _rows_equal(_stack_rows(e), after_remove), "reversed")
	var bad: Dictionary = record.duplicate(true)
	(bad["item_stacks"] as Array)[0]["stack_id"] = (bad["item_stacks"] as Array)[1]["stack_id"]
	_check("reject_duplicate_id", not bool(ChunkDataScript.new().call("deserialize", bad)), "duplicate id")
	bad = record.duplicate(true)
	(bad["item_stacks"] as Array)[0]["item_type_id"] = "ore.gold"
	_check("reject_unknown_type", not bool(ChunkDataScript.new().call("deserialize", bad)), "unknown type")
	bad = record.duplicate(true)
	(bad["item_stacks"] as Array)[0]["count"] = 0
	_check("reject_illegal_count", not bool(ChunkDataScript.new().call("deserialize", bad)), "count=0")
	bad = record.duplicate(true)
	(bad["item_stacks"] as Array)[0]["cell_index"] = 1024
	_check("reject_illegal_cell", not bool(ChunkDataScript.new().call("deserialize", bad)), "cell=1024")
	var split_src: Object = ChunkDataScript.new(Vector2i.ZERO)
	split_src.call("add_ground_items", Vector2i(1, 1), ItemTypes.ID_IRON_ORE, 260)
	var split_record: Dictionary = split_src.call("serialize")
	(split_record["item_stacks"] as Array)[0]["count"] = 254
	_check("reject_noncanonical_split", not bool(ChunkDataScript.new().call("deserialize", split_record)), "254+5 split")
	bad = record.duplicate(true)
	bad["ground_ore_ids_b64"] = Marshalls.raw_to_base64(c.ground_ore_ids)
	bad["ground_ore_counts_b64"] = Marshalls.raw_to_base64(c.ground_ore_counts)
	_check("reject_two_authorities", not bool(ChunkDataScript.new().call("deserialize", bad)), "old + new channels")
	_check("no_old_channels_written", not record.has("ground_ore_ids_b64") and not record.has("ground_ore_counts_b64"), "v4 record")

	# Negative coordinates + sparse ecology record upgrade.
	var neg: Object = ChunkGeneratorScript.generate(Vector2i(-2, -3))
	neg.call("add_ground_items", Vector2i(31, 0), ItemTypes.ID_IRON_ORE, 4)
	var neg_loaded: Object = ChunkDataScript.new()
	_check("negative_chunk_items", bool(neg_loaded.call("deserialize", neg.call("serialize")))
		and neg_loaded.call("get_ground_item_count", Vector2i(31, 0), ItemTypes.ID_IRON_ORE) == 4
		and str(neg_loaded.key) == "-2,-3", str(neg_loaded.key))

	var sparse: Object = ChunkGeneratorScript.generate(Vector2i(1, 1))
	sparse.call("deserialize_ecology", {"version": PlantEcologyScript.SCHEMA_VERSION,
		"plants": [[5, PlantTypesScript.WILD, 3.0, PlantTypesScript.FLAG_ROOTS, 1.0]],
		"corrupted": [], "next_slice": 0.0})
	sparse.ecology_dirty = true
	_check("sparse_record_shape", (sparse.call("serialize_for_save") as Dictionary).has("ecology_only"), "sparse before items")
	sparse.call("add_ground_items", Vector2i(5, 5), ItemTypes.ID_COPPER_ORE, 2)
	_check("items_force_full_record", not (sparse.call("serialize_for_save") as Dictionary).has("ecology_only")
		and (sparse.call("serialize_for_save") as Dictionary).has("item_stacks"), "full after items")

	# Atomic mining: reject the item write, vein must stay untouched.
	var iron_local: Vector2i = ChunkCoordsScript.world_to_local_tile(IRON_TILE)
	_check("fixture_iron_vein", ChunkGeneratorScript.generate(Vector2i.ZERO).call("get_surface_ore_id", iron_local) == SurfaceOreScript.ORE_IRON, "iron")
	var vein_chunk: Object = ChunkGeneratorScript.generate(Vector2i.ZERO)
	var before_vein: int = int(vein_chunk.call("get_surface_ore_remaining", iron_local))
	var iron_idx: int = iron_local.y * 32 + iron_local.x
	(vein_chunk.item_stacks as Array).append({"stack_id": "s:0:0:%d:ore.iron:99" % iron_idx, "item_type_id": ItemTypes.ID_IRON_ORE, "count": 0, "cell_index": iron_idx})
	var failed_mine: Dictionary = vein_chunk.call("mine_one_unit", iron_local)
	_check("mine_failure_is_atomic", not bool(failed_mine.get("ok", true))
		and int(vein_chunk.call("get_surface_ore_remaining", iron_local)) == before_vein, str(failed_mine))
	(vein_chunk.item_stacks as Array).clear()
	var good_mine: Dictionary = vein_chunk.call("mine_one_unit", iron_local)
	_check("mine_success_atomic", bool(good_mine.get("ok", false))
		and int(vein_chunk.call("get_surface_ore_remaining", iron_local)) == before_vein - 1
		and vein_chunk.call("get_ground_item_count", iron_local, ItemTypes.ID_IRON_ORE) == 1, str(good_mine))
	# The old "vein species must equal pile species" rule is gone: a different
	# vein may now sit beside an iron pile without either being rewritten.
	_check("vein_unbound_from_ground", bool(vein_chunk.call("set_surface_ore", iron_local, SurfaceOreScript.ORE_COPPER, 2))
		and vein_chunk.call("get_ground_item_count", iron_local, ItemTypes.ID_IRON_ORE) == 1, "copper vein + iron pile")

	# Atomic plant harvest: a rejected item write must not cut biomass.
	var eco: Object = ChunkGeneratorScript.generate(Vector2i.ZERO)
	var plant_local := Vector2i(10, 10)
	var plant_idx: int = 10 * 32 + 10
	var types: PackedByteArray = eco.plant_type
	var biomass: PackedFloat32Array = eco.plant_biomass
	var flags: PackedByteArray = eco.plant_flags
	types[plant_idx] = PlantTypesScript.WILD
	biomass[plant_idx] = 5.0
	flags[plant_idx] = PlantTypesScript.FLAG_ROOTS
	eco.plant_type = types
	eco.plant_biomass = biomass
	eco.plant_flags = flags
	var rejected: Dictionary = PlantEcologyScript.harvest(eco, plant_local, 4.0, 10.0,
		func(_l, _n): return {"ok": false, "reason": "injected"})
	_check("harvest_failure_is_atomic", not bool(rejected.get("ok", true))
		and is_equal_approx(float(eco.plant_biomass[10 * 32 + 10]), 5.0)
		and eco.item_stacks.is_empty(), str(rejected))
	var commit: Callable = func(local: Vector2i, count: int) -> Dictionary:
		return eco.call("add_ground_items", local, ItemTypes.ID_PLANT_MATERIAL, count)
	var accepted: Dictionary = PlantEcologyScript.harvest(eco, plant_local, 4.0, 10.0, commit)
	_check("harvest_success_atomic", bool(accepted.get("ok", false))
		and is_equal_approx(float(eco.plant_biomass[10 * 32 + 10]), 1.0)
		and int(accepted.get("item_count", 0)) == 4
		and eco.call("get_ground_item_count", plant_local, ItemTypes.ID_PLANT_MATERIAL) == 4
		and bool(accepted.get("roots", false)), str(accepted))
	var too_small: Dictionary = PlantEcologyScript.harvest(eco, plant_local, 0.5, 11.0, commit)
	_check("sub_unit_yields_no_item", bool(too_small.get("ok", false))
		and int(too_small.get("item_count", 0)) == 0
		and eco.call("get_ground_item_count", plant_local, ItemTypes.ID_PLANT_MATERIAL) == 4, str(too_small))

	_migration_checks()


func _migration_checks() -> void:
	var cases: Array = [1, 2, 3]
	for version in cases:
		var slot: String = "issue28_unit_v%d" % int(version)
		var generated: Object = ChunkGeneratorScript.generate(Vector2i(-1, 0))
		var iron_local: Vector2i = ChunkCoordsScript.world_to_local_tile(IRON_TILE + Vector2i(-32, 0))
		var iron_idx: int = iron_local.y * 32 + iron_local.x
		# Packed arrays are copy-on-write: mutate locals, then assign once.
		var pile_ids: PackedByteArray = generated.ground_ore_ids
		var pile_counts: PackedByteArray = generated.ground_ore_counts
		var ore_ids: PackedByteArray = generated.surface_ore_ids
		var ore_remaining: PackedByteArray = generated.surface_ore_remaining
		pile_ids[iron_idx] = SurfaceOreScript.ORE_IRON
		pile_counts[iron_idx] = 5
		# An already-depleted vein must not come back during migration.
		ore_ids[iron_idx] = SurfaceOreScript.ORE_NONE
		ore_remaining[iron_idx] = 0
		generated.ground_ore_ids = pile_ids
		generated.ground_ore_counts = pile_counts
		generated.surface_ore_ids = ore_ids
		generated.surface_ore_remaining = ore_remaining
		var record: Dictionary = generated.call("serialize")
		record.erase("item_stacks")
		record.erase("item_schema_version")
		record.erase("item_next_ordinal")
		# v1 originally had no resource channels; the loader also accepts a v1
		# record carrying all four additive channels. That is the only v1 shape
		# that can hold a ground pile to migrate, so the fixture uses it.
		record["ground_ore_ids_b64"] = Marshalls.raw_to_base64(generated.ground_ore_ids)
		record["ground_ore_counts_b64"] = Marshalls.raw_to_base64(generated.ground_ore_counts)
		var raw: Dictionary = _legacy_root(version, [record])
		_check("fixture_v%d_written" % version, _write_slot(slot, raw), "version=%d" % version)
		var ws: Object = WorldSaveScript.new(slot)
		var loaded: Dictionary = ws.call("load_world")
		if not bool(loaded.get("ok", false)):
			_check("v%d_migrate_load" % version, false, str(loaded.get("error", "")))
			continue
		var chunk: Object = ws.call("load_modified_chunk", "-1,0")
		var rows: Array = _stack_rows(chunk)
		var expected_count: int = 5 if version != 1 else 5
		_check("v%d_migrate_pile_exact" % version, rows.size() == 1
			and int(rows[0]["count"]) == expected_count
			and str(rows[0]["item_type_id"]) == ItemTypes.ID_IRON_ORE
			and int(rows[0]["cell_index"]) == iron_idx
			and str(rows[0]["stack_id"]).begins_with("m:"), str(rows))
		_check("v%d_migrate_vein_stays_depleted" % version,
			int(chunk.call("get_surface_ore_id", iron_local)) == 0
			and int(chunk.call("get_surface_ore_remaining", iron_local)) == 0, "no resurrection")
		_check("v%d_migrate_flag" % version, int(loaded.get("migrated_from_version", -1)) == version, "flag")
		var saved: bool = bool(ws.call("save_world", Vector2i.ZERO, 1.0, {}, []))
		var again: Dictionary = ws.call("load_world")
		var chunk2: Object = ws.call("load_modified_chunk", "-1,0")
		_check("v%d_rewrite_no_duplicate" % version, saved and bool(again.get("ok", false))
			and int(again.get("version", -1)) == 4
			and int(again.get("migrated_from_version", -1)) == 0
			and _rows_equal(_stack_rows(chunk2), rows), "no duplicate migration")


func _legacy_root(version: int, chunks: Array) -> Dictionary:
	var raw: Dictionary = {
		"format": "uf_world", "version": version, "generator_version": 1,
		"seed": ChunkCoordsScript.SEED, "chunk_size": 32, "tile_size": 16,
		"ecs_backend": "native", "camera_chunk": [0, 0], "world_time": 0.0,
		"ecs_snapshot": {}, "modified_chunks": chunks,
		"exploration": {"version": 1 if version == 1 else ExplorationScript.STATE_VERSION, "cells": []},
	}
	if version >= 2:
		raw["surface_resource_generator_version"] = 1
	if version >= 3:
		raw["colony_state"] = ColonyStateScript.new().call("serialize")
		raw["work_settings"] = {}
	return raw


func _write_slot(slot: String, data: Dictionary) -> bool:
	var dir: String = "user://saves/%s" % slot
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return false
	var f: FileAccess = FileAccess.open("%s/world.json" % dir, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return true


func _raw_slot(slot: String) -> Dictionary:
	var path: String = "user://saves/%s/world.json" % slot
	if not FileAccess.file_exists(path):
		return {}
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed if parsed is Dictionary else {}


## --- mode: prepare / verify ------------------------------------------------

var _expected_rows: Array = []

func _find_plant_tile() -> Vector2i:
	var data: Object = _controller.call("chunk_data", Vector2i.ZERO)
	if data == null:
		return Vector2i(-9999, -9999)
	for ly in range(3, 12):
		for lx in range(3, 12):
			var idx: int = ly * 32 + lx
			if int(data.tiles[idx]) != 0 and int(data.plant_type[idx]) == PlantTypesScript.NONE:
				return Vector2i(lx, ly)
	return Vector2i(-9999, -9999)


func _rows_at(tile: Vector2i) -> Array:
	var view: Dictionary = _controller.call("ground_items_at", tile)
	var out: Array = []
	if not bool(view.get("available", false)):
		return out
	for stack in (view.get("items", []) as Array):
		out.append(stack as Dictionary)
	out.sort_custom(func(a, b): return str(a["stack_id"]) < str(b["stack_id"]))
	return out


func _prepare_checks() -> void:
	var ready: bool = await _wait_until(func(): return bool(_controller.call("chunk_active", Vector2i.ZERO)), 600)
	_check("controller_ready", ready, "active chunk 0,0")
	if not ready:
		return
	var iron_before: Dictionary = _controller.call("surface_ore_info", IRON_TILE)
	_check("iron_tile_available", bool(iron_before.get("available", false))
		and int(iron_before.get("remaining", 0)) > 0, str(iron_before))
	var mined: Dictionary = await _streamer_call_and_wait("mine_surface_ore", [IRON_TILE])
	_check("real_mine", bool(mined.get("ok", false))
		and str(mined.get("item_type_id", "")) == ItemTypes.ID_IRON_ORE, str(mined))
	var copper_mined: Dictionary = await _streamer_call_and_wait("mine_surface_ore", [COPPER_TILE])
	_check("real_copper_mine", bool(copper_mined.get("ok", false))
		and str(copper_mined.get("item_type_id", "")) == ItemTypes.ID_COPPER_ORE, str(copper_mined))
	var plant_local: Vector2i = _find_plant_tile()
	var plant_tile: Vector2i = ChunkCoordsScript.chunk_to_world_origin(Vector2i.ZERO) + plant_local
	_check("fixture_plant_tile", plant_local.x > 0, str(plant_tile))
	if plant_local.x > 0:
		_controller.call("debug_set_plant", plant_tile, PlantTypesScript.WILD, 5.0, true)
		await _wait_frames(3)
		var harvested: Dictionary = await _call_and_wait("harvest_plant", [plant_tile, 4.0])
		_check("real_plant_harvest", bool(harvested.get("ok", false))
			and int(harvested.get("item_count", 0)) == 4, str(harvested))

	_expected_rows = []
	for tile in [IRON_TILE, COPPER_TILE, plant_tile]:
		if tile.x == -9999:
			continue
		_expected_rows.append({"world_tile": [tile.x, tile.y], "stacks": _rows_at(tile)})
	_check("expected_rows_nonempty", _expected_rows.size() >= 2, str(_expected_rows))
	var expected: Dictionary = {"head": _head, "rows": _expected_rows}
	_check("expected_file_written", _write_json(EXPECTED_PATH, expected), EXPECTED_PATH)

	# Real unload / reload through the streamer, not just an object copy.
	_controller.call("debug_move_camera", Vector2(220 * 16, 220 * 16))
	var left: bool = await _wait_until(func(): return not bool(_controller.call("chunk_active", Vector2i.ZERO)), 800)
	_controller.call("debug_move_camera", Vector2(0, 0))
	var back: bool = await _wait_until(func(): return bool(_controller.call("chunk_active", Vector2i.ZERO)), 800)
	await _wait_frames(6)
	_check("real_chunk_unload_reload", left and back, "left=%s back=%s" % [str(left), str(back)])
	for row in _expected_rows:
		var tile := Vector2i(int((row as Dictionary)["world_tile"][0]), int((row as Dictionary)["world_tile"][1]))
		_check("reload_keeps_stack_%d_%d" % [tile.x, tile.y],
			_rows_equal(_rows_at(tile), (row as Dictionary)["stacks"]), str(_rows_at(tile)))

	var saved: bool = bool(_controller.call("save_slot", SLOT))
	_check("real_save_written", saved and str(_controller.call("last_save_error")) == "", str(_controller.call("last_save_error")))
	var raw: Dictionary = _raw_slot(SLOT)
	_check("save_is_v4", int(raw.get("version", -1)) == WorldSaveScript.VERSION
		and int(raw.get("item_version", -1)) == WorldSaveScript.ITEM_VERSION, "v%d" % int(raw.get("version", -1)))
	var chunks: Array = raw.get("modified_chunks", [])
	var has_stacks: bool = false
	var has_old_pair: bool = false
	for rec in chunks:
		if (rec as Dictionary).has("item_stacks"):
			has_stacks = true
		if (rec as Dictionary).has("ground_ore_ids_b64") or (rec as Dictionary).has("ground_ore_counts_b64"):
			has_old_pair = true
	_check("disk_has_only_new_authority", has_stacks and not has_old_pair, "chunks=%d" % chunks.size())


func _streamer_call_and_wait(method: String, args: Array) -> Dictionary:
	var streamer: Object = _controller.get("_streamer") as Object
	if streamer == null or not streamer.has_method(method):
		return {"ok": false, "reason": "no streamer method " + method}
	var result: Dictionary = streamer.call(method, args[0])
	await _wait_frames(2)
	return result


func _call_and_wait(method: String, args: Array) -> Dictionary:
	if _controller == null or not _controller.has_method(method):
		return {"ok": false, "reason": "no controller method " + method}
	var result: Dictionary = _controller.call(method, args[0], args[1]) if args.size() > 1 else _controller.call(method, args[0])
	await _wait_frames(2)
	return result


func _verify_checks() -> void:
	var expected: Dictionary = _read_json(EXPECTED_PATH)
	if expected.is_empty():
		_check("expected_file_present", false, EXPECTED_PATH)
		return
	var ws: Object = WorldSaveScript.new(SLOT)
	var loaded: Dictionary = ws.call("load_world")
	_check("restart_load_ok", bool(loaded.get("ok", false))
		and int(loaded.get("version", -1)) == 4, str(loaded.get("error", "")))
	_check("restart_not_remigrated", int(loaded.get("migrated_from_version", -1)) == 0, "flag=0")
	for row in (expected.get("rows", []) as Array):
		var pair: Array = (row as Dictionary)["world_tile"]
		var tile := Vector2i(int(pair[0]), int(pair[1]))
		var chunk: Object = ws.call("load_modified_chunk", ChunkCoordsScript.chunk_key(ChunkCoordsScript.world_to_chunk(tile)))
		if chunk == null:
			_check("restart_stack_%d_%d" % [tile.x, tile.y], false, "chunk missing")
			continue
		var local: Vector2i = ChunkCoordsScript.world_to_local_tile(tile)
		var cell_index: int = local.y * 32 + local.x
		var want: Array = []
		for s in ((row as Dictionary)["stacks"] as Array):
			want.append(s as Dictionary)
		var got: Array = []
		for s in _stack_rows(chunk):
			if int((s as Dictionary)["cell_index"]) == cell_index:
				got.append(s)
		_check("restart_stack_%d_%d" % [tile.x, tile.y], _rows_equal(got, want),
			"want=%s got=%s" % [str(want), str(got)])


## --- mode: migration fixtures ----------------------------------------------

const MIG_SLOTS: Array[String] = ["issue28_v1", "issue28_v2", "issue28_v3"]

func _migration_record(version: int) -> Array:
	var origin := Vector2i(-1, 0)
	var generated: Object = ChunkGeneratorScript.generate(origin)
	var iron_local: Vector2i = ChunkCoordsScript.world_to_local_tile(IRON_TILE + Vector2i(-32, 0))
	var copper_local: Vector2i = ChunkCoordsScript.world_to_local_tile(COPPER_TILE + Vector2i(-32, 0))
	var iron_idx: int = iron_local.y * 32 + iron_local.x
	var copper_idx: int = copper_local.y * 32 + copper_local.x
	var pile_ids: PackedByteArray = generated.ground_ore_ids
	var pile_counts: PackedByteArray = generated.ground_ore_counts
	var ore_ids: PackedByteArray = generated.surface_ore_ids
	var ore_remaining: PackedByteArray = generated.surface_ore_remaining
	pile_ids[iron_idx] = SurfaceOreScript.ORE_IRON
	pile_counts[iron_idx] = 7
	pile_ids[copper_idx] = SurfaceOreScript.ORE_COPPER
	pile_counts[copper_idx] = 3
	ore_ids[iron_idx] = SurfaceOreScript.ORE_NONE
	ore_remaining[iron_idx] = 0
	generated.ground_ore_ids = pile_ids
	generated.ground_ore_counts = pile_counts
	generated.surface_ore_ids = ore_ids
	generated.surface_ore_remaining = ore_remaining
	var record: Dictionary = generated.call("serialize")
	record.erase("item_stacks")
	record.erase("item_schema_version")
	record.erase("item_next_ordinal")
	record["ground_ore_ids_b64"] = Marshalls.raw_to_base64(generated.ground_ore_ids)
	record["ground_ore_counts_b64"] = Marshalls.raw_to_base64(generated.ground_ore_counts)
	return [record]


func _migrate_write() -> void:
	var expected: Dictionary = {"cases": []}
	for i in MIG_SLOTS.size():
		var version: int = i + 1
		var chunks: Array = _migration_record(version)
		var raw: Dictionary = _legacy_root(version, chunks)
		var ok: bool = _write_slot(MIG_SLOTS[i], raw)
		_check("mig_v%d_write" % version, ok, MIG_SLOTS[i])
		var record: Dictionary = chunks[0] as Dictionary
		var ids: PackedByteArray = Marshalls.base64_to_raw(str(record["ground_ore_ids_b64"]))
		var counts: PackedByteArray = Marshalls.base64_to_raw(str(record["ground_ore_counts_b64"]))
		var rows: Array = []
		for idx in ids.size():
			if int(counts[idx]) <= 0:
				continue
			var local := Vector2i(idx % 32, idx / 32)
			var tile: Vector2i = ChunkCoordsScript.chunk_to_world_origin(Vector2i(-1, 0)) + local
			rows.append({
				"world_tile": [tile.x, tile.y],
				"cell_index": idx,
				"item_type_id": ItemTypesScript.ore_item_id(int(ids[idx])),
				"count": int(counts[idx]),
			})
		(expected["cases"] as Array).append({"version": version, "slot": MIG_SLOTS[i], "rows": rows})
	_check("migrate_expected_written", _write_json(MIGRATE_PATH, expected), MIGRATE_PATH)


func _check_migrated(version: int, slot: String, rows: Array, rewrite: bool) -> void:
	var ws: Object = WorldSaveScript.new(slot)
	var loaded: Dictionary = ws.call("load_world")
	if not bool(loaded.get("ok", false)):
		_check("mig_v%d_load" % version, false, str(loaded.get("error", "")))
		return
	_check("mig_v%d_load" % version,
		int(loaded.get("migrated_from_version", -1)) == version if rewrite else int(loaded.get("version", -1)) == 4,
		"flag=%s" % str(loaded.get("migrated_from_version", -1)))
	var mismatches: int = 0
	for row in rows:
		var pair: Array = (row as Dictionary)["world_tile"]
		var tile := Vector2i(int(pair[0]), int(pair[1]))
		var chunk: Object = ws.call("load_modified_chunk", ChunkCoordsScript.chunk_key(ChunkCoordsScript.world_to_chunk(tile)))
		var want_type: String = str((row as Dictionary)["item_type_id"])
		var want_count: int = int((row as Dictionary)["count"])
		var want_cell: int = int((row as Dictionary)["cell_index"])
		var got_count: int = chunk.call("get_ground_item_count", ChunkCoordsScript.world_to_local_tile(tile), want_type) if chunk != null else -1
		var matches_id: bool = false
		if chunk != null:
			for s in (chunk.item_stacks as Array):
				var d: Dictionary = s as Dictionary
				if str(d["item_type_id"]) == want_type and int(d["cell_index"]) == want_cell:
					matches_id = str(d["stack_id"]).begins_with("m:")
		if got_count != want_count or not matches_id:
			mismatches += 1
	_check("mig_v%d_cells_exact" % version, mismatches == 0, "rows=%d mismatches=%d" % [rows.size(), mismatches])
	var iron_local: Vector2i = ChunkCoordsScript.world_to_local_tile(IRON_TILE + Vector2i(-32, 0))
	var chunk0: Object = ws.call("load_modified_chunk", "-1,0")
	_check("mig_v%d_depleted_stays" % version, chunk0 != null
		and int(chunk0.call("get_surface_ore_id", iron_local)) == 0, "no vein resurrection")
	if rewrite:
		var ok: bool = bool(ws.call("save_world", Vector2i.ZERO, 1.0, {}, []))
		var raw: Dictionary = _raw_slot(slot)
		_check("mig_v%d_rewrite_v4" % version, ok and int(raw.get("version", -1)) == 4
			and int(raw.get("item_version", -1)) == 1, "version=%s" % str(raw.get("version", -1)))


func _migrate_read() -> void:
	var expected: Dictionary = _read_json(MIGRATE_PATH)
	if expected.is_empty():
		_check("migrate_expected_present", false, MIGRATE_PATH)
		return
	for case in (expected.get("cases", []) as Array):
		_check_migrated(int((case as Dictionary)["version"]), str((case as Dictionary)["slot"]),
			(case as Dictionary)["rows"], true)


func _migrate_reload() -> void:
	var expected: Dictionary = _read_json(MIGRATE_PATH)
	if expected.is_empty():
		_check("migrate_expected_present", false, MIGRATE_PATH)
		return
	for case in (expected.get("cases", []) as Array):
		_check_migrated(int((case as Dictionary)["version"]), str((case as Dictionary)["slot"]),
			(case as Dictionary)["rows"], false)


## --- mode: shot ------------------------------------------------------------

func _shot_checks() -> void:
	var ready: bool = await _wait_until(func(): return bool(_controller.call("chunk_active", Vector2i.ZERO)), 600)
	_check("shot_scene_ready", ready, "0,0")
	if not ready:
		return
	var streamer: Object = _controller.get("_streamer") as Object
	var mined: Dictionary = streamer.call("mine_surface_ore", IRON_TILE) if streamer != null else {}
	_check("shot_mined", bool(mined.get("ok", false)), str(mined))
	var copper_mined: Dictionary = streamer.call("mine_surface_ore", COPPER_TILE) if streamer != null else {}
	_check("shot_copper_mined", bool(copper_mined.get("ok", false)), str(copper_mined))
	var plant_tile := Vector2i(-9999, -9999)
	var plant_local: Vector2i = _find_plant_tile()
	if plant_local.x > 0:
		plant_tile = ChunkCoordsScript.chunk_to_world_origin(Vector2i.ZERO) + plant_local
		_controller.call("debug_set_plant", plant_tile, PlantTypesScript.WILD, 5.0, true)
		await _wait_frames(3)
		var harvested: Dictionary = _controller.call("harvest_plant", plant_tile, 4.0)
		_check("shot_harvested", bool(harvested.get("ok", false)), str(harvested))
	var cam: Camera2D = get_parent().get_node_or_null("Camera2D") as Camera2D
	if cam != null:
		cam.zoom = Vector2(1.6, 1.6)
		if plant_tile.x > 0:
			cam.global_position = Vector2(float(plant_tile.x) * 16.0 + 8.0, float(plant_tile.y) * 16.0 + 8.0)
	var label := Label.new()
	label.position = Vector2(12, 12)
	var text: String = "Unbroken Frontier - ground stacks (SDD-02 Phase 1)\n"
	for tile in [IRON_TILE, COPPER_TILE, plant_tile]:
		if tile.x == -9999:
			continue
		var parts: Array[String] = []
		for s in _rows_at(tile):
			var row: Dictionary = s as Dictionary
			parts.append("%s x%d" % [str(row.get("item_type_id", "")), int(row.get("count", 0))])
		text += "%s: %s\n" % [str(tile), ", ".join(parts)]
	label.text = text
	label.add_theme_color_override("font_color", Color(1, 1, 1, 1))
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	label.add_theme_constant_override("outline_size", 3)
	var layer := CanvasLayer.new()
	layer.add_child(label)
	get_tree().root.add_child(layer)
	await _wait_frames(4)
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var err: int = img.save_png(_shot_path)
	_check("screenshot_saved", err == OK, "%s err=%d" % [_shot_path, err])
