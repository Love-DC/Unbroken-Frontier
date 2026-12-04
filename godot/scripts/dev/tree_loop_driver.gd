extends Node

## Issue #34-A verification driver.
##
## Modes (--uf-tree-mode=):
##   unit          pure generation / identity / lifecycle / atomicity / schema;
##   integration   real colonist dispatch (navigation + reservation + work cycle);
##   persist_write chop in a real scene, save to a slot, write expected JSON;
##   persist_read  NEW Godot process: read the slot back and compare every tree
##                 and every wood.log stack;
##   migration     real WorldSave v4 save -> pre-tree shape -> migration at load;
##   schema        negative WorldSave tree-schema cases, no partial replacement;
##   shot          real 1280x720 window screenshots (generated + chopped).
##
## Exit code is the only verdict: 0 all checks pass, 2 at least one failed,
## 3 a fixture/precondition is missing. No log text is parsed by the sweep.

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkGeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const TreeEcologyScript = preload("res://scripts/world/tree_ecology.gd")
const TreeTypesScript = preload("res://scripts/world/tree_types.gd")
const PlantEcologyScript = preload("res://scripts/world/plant_ecology.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")

const EXPECTED_PATH: String = "user://issue34a_expected.json"
const REPORT_PATH: String = "user://issue34a_report.json"
const SLOT: String = "issue34a"
const SLOT_MIGRATION: String = "issue34a_legacy_migration"
const SLOT_SCHEMA: String = "issue34a_schema_base"
const TARGET_TREE := Vector2i(32, 5)

var _report: Dictionary = {"checks": [], "ok": false, "mode": "", "head": "", "godot": ""}
var _checks: Array = []
var _failed: int = 0
var _mode: String = "unit"
var _head: String = ""
var _shot_prefix: String = ""
var _controller: Object = null


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-tree-mode="):
			_mode = str(arg.trim_prefix("--uf-tree-mode="))
		elif arg.begins_with("--uf-head="):
			_head = str(arg.trim_prefix("--uf-head="))
		elif arg.begins_with("--uf-tree-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-tree-shot-prefix="))
	_report["mode"] = _mode
	_report["head"] = _head
	_report["godot"] = Engine.get_version_info().get("string", "unknown")
	_controller = get_parent()
	call_deferred("_dispatch")


func _dispatch() -> void:
	match _mode:
		"unit":
			_unit_checks()
		"integration":
			await _integration_checks()
		"persist_write":
			await _persist_write()
		"persist_read":
			await _persist_read()
		"migration":
			await _migration_checks()
		"schema":
			await _schema_checks()
		"shot":
			await _shot_checks()
		_:
			_check("known_mode", false, _mode)
	await _finish()


func _check(name: String, ok: bool, detail: String = "") -> void:
	_checks.append({"name": name, "ok": bool(ok), "detail": detail})
	if not ok:
		_failed += 1
	print("[ISSUE34A_CHECK] %s=%s %s" % [name, str(ok), detail])


func _finish() -> void:
	await _wait_frames(40)
	var passed: int = _checks.size() - _failed
	_report["checks"] = _checks
	_report["passed"] = passed
	_report["failed"] = _failed
	_report["ok"] = _failed == 0 and _checks.size() > 0
	var f: FileAccess = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()
	var code: int = 0 if bool(_report["ok"]) else 2
	print("[ISSUE34A_RESULT] mode=%s ok=%s passed=%d failed=%d exit=%d head=%s" % [
		_mode, str(_report["ok"]), passed, _failed, code, _head])
	get_tree().quit(code)


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 400) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false


## Named predicates: GDScript lambdas cannot continue a `return` across lines.
func _tile_resident(tile: Vector2i) -> bool:
	var info: Dictionary = _controller.call("tree_info", tile)
	return bool(info.get("available", false)) and int(_controller.call("queue_size")) == 0


func _tree_felled(tile: Vector2i) -> bool:
	var info: Dictionary = _controller.call("tree_info", tile)
	return int(info.get("tree_id", -1)) == TreeTypesScript.TREE_NONE


func _tile_available(tile: Vector2i) -> bool:
	var info: Dictionary = _controller.call("tree_info", tile)
	return bool(info.get("available", false))


func _queue_empty() -> bool:
	return int(_controller.call("queue_size")) == 0


func _cell_index(local: Vector2i) -> int:
	return local.y * ChunkCoordsScript.CHUNK_SIZE + local.x


func _find_tree(data: Object, mature_only: bool = true) -> int:
	for i in TreeEcologyScript.CELL_COUNT:
		if int(data.tree_id[i]) == TreeTypesScript.TREE_NONE:
			continue
		if mature_only and int(data.tree_growth[i]) < TreeTypesScript.GROWTH_MATURE:
			continue
		return i
	return -1


func _find_tree_with_id(data: Object, wanted: int) -> int:
	for i in TreeEcologyScript.CELL_COUNT:
		if int(data.tree_id[i]) == wanted:
			return i
	return -1


func _find_empty_forest(data: Object) -> int:
	for i in TreeEcologyScript.CELL_COUNT:
		if int(data.tiles[i]) != TreeTypesScript.TERRAIN_FOREST:
			continue
		if int(data.corruption[i]) != 0 or int(data.tree_id[i]) != TreeTypesScript.TREE_NONE:
			continue
		return i
	return -1


func _clear_neighborhood(data: Object, center: Vector2i, radius: int,
		keep_center: bool = false) -> void:
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			if keep_center and dx == 0 and dy == 0:
				continue
			var local := Vector2i(center.x + dx, center.y + dy)
			var idx: int = TreeEcologyScript.cell_index(local)
			if idx >= 0:
				TreeEcologyScript.clear_tree(data, idx)


func _local_of(idx: int) -> Vector2i:
	return Vector2i(idx % ChunkCoordsScript.CHUNK_SIZE,
		int(idx / ChunkCoordsScript.CHUNK_SIZE))


func _wood_commit(data: Object) -> Callable:
	return func(local: Vector2i, count: int) -> Dictionary:
		return data.call("add_ground_items", local, ItemTypesScript.ID_WOOD_LOG, count)


func _wood_at(data: Object, local: Vector2i) -> int:
	return int(data.call("get_ground_item_count", local, ItemTypesScript.ID_WOOD_LOG))


## --- unit ------------------------------------------------------------------

func _unit_checks() -> void:
	var seed: int = ChunkCoordsScript.SEED
	_check("wood_log_is_distinct_type", ItemTypesScript.is_valid_id(ItemTypesScript.ID_WOOD_LOG)
		and ItemTypesScript.ID_WOOD_LOG != ItemTypesScript.ID_PLANT_MATERIAL
		and ItemTypesScript.is_valid_id(ItemTypesScript.ID_PLANT_MATERIAL), ItemTypesScript.ID_WOOD_LOG)
	_check("wood_output_is_integer", ItemTypesScript.wood_output(100.0) == 5
		and ItemTypesScript.wood_output(0.0) == 0 and ItemTypesScript.wood_output(9.0) == 0,
		"100=%d 9=%d" % [ItemTypesScript.wood_output(100.0), ItemTypesScript.wood_output(9.0)])

	# Generation order must not matter, including for negative chunk coordinates.
	var coords: Array = [Vector2i(-1, -1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(0, 0), Vector2i(1, 0)]
	var forward: Dictionary = {}
	var backward: Dictionary = {}
	for c in coords:
		forward[str(c)] = TreeEcologyScript.signature(ChunkGeneratorScript.generate(c, seed))
	var reversed_coords: Array = coords.duplicate()
	reversed_coords.reverse()
	for c in reversed_coords:
		backward[str(c)] = TreeEcologyScript.signature(ChunkGeneratorScript.generate(c, seed))
	_check("generation_order_independent", forward == backward, "%d chunks" % forward.size())

	var origin_chunk: Object = ChunkGeneratorScript.generate(Vector2i(0, 0), seed)
	var idx: int = _find_tree(origin_chunk)
	_check("forest_has_trees", idx >= 0, "idx=%d" % idx)
	if idx < 0:
		return
	var local: Vector2i = _local_of(idx)
	var only_forest: bool = true
	var only_clean: bool = true
	for i in TreeEcologyScript.CELL_COUNT:
		if int(origin_chunk.tree_id[i]) == TreeTypesScript.TREE_NONE:
			continue
		if int(origin_chunk.tiles[i]) != TreeTypesScript.TERRAIN_FOREST:
			only_forest = false
		if int(origin_chunk.corruption[i]) != 0:
			only_clean = false
	_check("trees_only_on_forest", only_forest, "terrain=3")
	_check("baseline_trees_not_corrupted", only_clean, "corruption=0")

	var tree_id: int = int(origin_chunk.tree_id[idx])
	var again: Object = ChunkGeneratorScript.generate(Vector2i(0, 0), seed)
	_check("stable_identity_across_generation", int(again.tree_id[idx]) == tree_id
		and TreeTypesScript.is_valid_id(tree_id), "id=%d" % tree_id)
	var origin: Vector2i = ChunkCoordsScript.chunk_to_world_origin(Vector2i(0, 0))
	var expected_key: String = TreeTypesScript.stable_key(origin.x + local.x, origin.y + local.y)
	_check("stable_key_from_world_tile", expected_key.begins_with("tree:") and expected_key.ends_with(
		"%d,%d" % [origin.x + local.x, origin.y + local.y]), expected_key)

	var negative: Object = ChunkGeneratorScript.generate(Vector2i(-1, -1), seed)
	var negative_idx: int = _find_tree(negative)
	_check("negative_chunk_trees", negative_idx >= 0, "chunk=-1,-1")
	if negative_idx >= 0:
		var negative_local: Vector2i = _local_of(negative_idx)
		var negative_expected: int = int(ItemTypesScript.wood_output(
			float(int(negative.tree_growth[negative_idx]))))
		var negative_chop: Dictionary = TreeEcologyScript.chop(
			negative, negative_local, 0.0, _wood_commit(negative))
		_check("negative_chunk_chop", bool(negative_chop.get("ok", false))
			and _wood_at(negative, negative_local) == negative_expected,
			"wood=%d" % _wood_at(negative, negative_local))

	# Corruption never leaves a tree or any residual growth state.
	var corrupt_chunk: Object = ChunkGeneratorScript.generate(Vector2i(0, 0), seed)
	var before_trees: int = TreeEcologyScript.count_trees(corrupt_chunk)
	var corrupt_result: Dictionary = PlantEcologyScript.apply_corruption(corrupt_chunk, Vector2i(16, 16), 6)
	var after_clear: int = 0
	for i in TreeEcologyScript.CELL_COUNT:
		if int(corrupt_chunk.corruption[i]) != 0 and int(corrupt_chunk.tree_id[i]) != TreeTypesScript.TREE_NONE:
			after_clear += 1
	_check("corruption_clears_trees", int(corrupt_result.get("trees_cleared", 0)) > 0
		and after_clear == 0, "before=%d cleared=%d" % [before_trees, int(corrupt_result.get("trees_cleared", 0))])
	TreeEcologyScript.catch_up(corrupt_chunk, 500.0)
	var recovered: int = 0
	for i in TreeEcologyScript.CELL_COUNT:
		if int(corrupt_chunk.corruption[i]) != 0 and (int(corrupt_chunk.tree_growth[i]) > 0
				or int(corrupt_chunk.tree_roots[i]) != 0
				or int(corrupt_chunk.tree_updated[i]) != 0.0):
			recovered += 1
	_check("corruption_permanently_blocks_trees", recovered == 0, "residual=%d" % recovered)

	# A chop removes the INDIVIDUAL. There is no stump that can be refreshed.
	var felled: Object = ChunkGeneratorScript.generate(Vector2i(0, 0), seed)
	var ridge: int = _find_tree(felled)
	var ridge_local: Vector2i = _local_of(ridge)
	var ridge_id: int = int(felled.tree_id[ridge])
	_clear_neighborhood(felled, ridge_local, 2, true)
	var fell_result: Dictionary = TreeEcologyScript.chop(felled, ridge_local, 0.0, _wood_commit(felled))
	_check("chop_removes_tree_identity", bool(fell_result.get("ok", false))
		and int(felled.tree_id[ridge]) == TreeTypesScript.TREE_NONE
		and int(felled.tree_growth[ridge]) == 0 and int(felled.tree_roots[ridge]) == 0
		and float(felled.tree_updated[ridge]) == 0.0,
		"old_id=%d after=%d" % [ridge_id, int(felled.tree_id[ridge])])
	_check("felled_id_disappears", _find_tree_with_id(felled, ridge_id) < 0, "id=%d" % ridge_id)
	for t in [1.0, 20.0, 120.0, 100000.0]:
		TreeEcologyScript.catch_up(felled, t)
	_check("no_time_refreshes_felled_tree", _find_tree_with_id(felled, ridge_id) < 0
		and int(felled.tree_id[ridge]) == TreeTypesScript.TREE_NONE,
		"id=%d cell=%d" % [ridge_id, int(felled.tree_id[ridge])])

	# Empty forest with no living seed source must stay empty forever.
	var barren: Object = ChunkGeneratorScript.generate(Vector2i(0, 0), seed)
	var barren_idx: int = _find_empty_forest(barren)
	_check("barren_fixture_found", barren_idx >= 0, "idx=%d" % barren_idx)
	if barren_idx >= 0:
		var barren_local: Vector2i = _local_of(barren_idx)
		_clear_neighborhood(barren, barren_local, 2)
		TreeEcologyScript.catch_up(barren, 20.0)
		TreeEcologyScript.catch_up(barren, 1000.0)
		_check("no_seed_source_no_tree", int(barren.tree_id[barren_idx]) == TreeTypesScript.TREE_NONE,
			"cell=%d" % barren_idx)

	# A living mature neighbour is the ONLY way a new tree is established.
	var seeded: Object = ChunkGeneratorScript.generate(Vector2i(0, 0), seed)
	var cell_idx: int = _find_empty_forest(seeded)
	_check("seed_fixture_found", cell_idx >= 0, "idx=%d" % cell_idx)
	if cell_idx >= 0:
		var cell_local: Vector2i = _local_of(cell_idx)
		_clear_neighborhood(seeded, cell_local, 2)
		var source_local: Vector2i = Vector2i(cell_local.x + 1, cell_local.y)
		if source_local.x >= ChunkCoordsScript.CHUNK_SIZE:
			source_local.x = cell_local.x - 1
		var source_idx: int = TreeEcologyScript.cell_index(source_local)
		seeded.tree_id[source_idx] = 111111
		seeded.tree_growth[source_idx] = TreeTypesScript.GROWTH_MAX
		seeded.tree_roots[source_idx] = TreeTypesScript.FLAG_ROOTS
		seeded.tree_updated[source_idx] = 0.0
		var wx: int = origin.x + cell_local.x
		var wy: int = origin.y + cell_local.y
		var establish_time: float = -1.0
		for step in 40:
			var candidate: float = float(step) * TreeTypesScript.ESTABLISHMENT_INTERVAL
			if TreeTypesScript.roll(seed, wx, wy,
					TreeTypesScript.establishment_salt(candidate)) < TreeTypesScript.ESTABLISHMENT_CHANCE:
				establish_time = candidate
				break
		_check("establishment_slice_found", establish_time >= 0.0, "time=%f" % establish_time)
		if establish_time >= 0.0:
			var step_result: Dictionary = TreeEcologyScript.catch_up(seeded, establish_time)
			var new_id: int = int(seeded.tree_id[cell_idx])
			var expected_id: int = TreeTypesScript.seedling_id(seed, wx, wy, establish_time)
			_check("seed_source_establishes_tree", int(step_result.get("established", 0)) > 0
				and new_id != TreeTypesScript.TREE_NONE,
				"established=%d id=%d" % [int(step_result.get("established", 0)), new_id])
			_check("new_tree_has_stable_identity", new_id == expected_id
				and TreeTypesScript.is_valid_id(new_id), "id=%d expected=%d" % [new_id, expected_id])
			_check("new_tree_differs_from_old_identity", new_id != int(felled.tree_id[ridge])
				and new_id != ridge_id, "new=%d old=%d" % [new_id, ridge_id])

	# Atomicity: a rejected wood write must leave the tree untouched.
	var atomic: Object = ChunkGeneratorScript.generate(Vector2i(0, 0), seed)
	var ai: int = _find_tree(atomic)
	var alocal: Vector2i = _local_of(ai)
	var aid: int = int(atomic.tree_id[ai])
	var agrowth: int = int(atomic.tree_growth[ai])
	atomic.item_stacks.append({"stack_id": "", "item_type_id": ItemTypesScript.ID_WOOD_LOG,
		"count": 1, "cell_index": ai})
	var rejected: Dictionary = TreeEcologyScript.chop(atomic, alocal, 10.0, _wood_commit(atomic))
	_check("atomic_reject_leaves_tree", not bool(rejected.get("ok", false))
		and int(atomic.tree_id[ai]) == aid and int(atomic.tree_growth[ai]) == agrowth
		and int(atomic.tree_updated[ai]) == 0,
		"reason=%s" % str(rejected.get("reason", "")))
	atomic.item_stacks.clear()

	# Successful chop: one tree resource reduction, one ground stack, exact wood.
	var wood: int = int(ItemTypesScript.wood_output(float(agrowth)))
	var chop: Dictionary = TreeEcologyScript.chop(atomic, alocal, 10.0, _wood_commit(atomic))
	_check("chop_produces_real_wood_log", bool(chop.get("ok", false))
		and _wood_at(atomic, alocal) == wood
		and int(atomic.tree_id[ai]) == TreeTypesScript.TREE_NONE,
		"wood=%d ground=%d" % [wood, _wood_at(atomic, alocal)])
	_check("wood_does_not_use_plant_material", int(atomic.call("get_ground_item_count",
		alocal, ItemTypesScript.ID_PLANT_MATERIAL)) == 0, "plant.material=0")
	_check("conservation_exact_output", _wood_at(atomic, alocal) == wood
		and int(chop.get("wood", -1)) == wood, "expected=%d" % wood)
	_check("second_chop_refused", not bool(TreeEcologyScript.chop(
		atomic, alocal, 11.0, _wood_commit(atomic)).get("ok", false)), "no tree remains")

	# Cross-chunk: each chunk owns its own cell even at the border.
	var west: Object = ChunkGeneratorScript.generate(Vector2i(0, 0), seed)
	var east: Object = ChunkGeneratorScript.generate(Vector2i(1, 0), seed)
	west.tree_id[_cell_index(Vector2i(31, 5))] = 424242
	west.tree_growth[_cell_index(Vector2i(31, 5))] = 90
	west.tree_roots[_cell_index(Vector2i(31, 5))] = 1
	var east_attempt: Dictionary = TreeEcologyScript.prepare_chop(east, Vector2i(0, 5))
	_check("cross_chunk_chunk_authority", not bool(east_attempt.get("ok", false))
		and int(west.tree_id[_cell_index(Vector2i(31, 5))]) == 424242,
		str(east_attempt.get("reason", "")))

	# Save channels: sparse ecology + full record + legacy payload.
	var saved_eco: Dictionary = atomic.serialize_ecology()
	var restored: Object = ChunkDataScript.new(Vector2i(0, 0))
	_check("ecology_payload_has_trees", saved_eco.has("trees") and saved_eco.has("tree_version"),
		"version=%s" % str(saved_eco.get("tree_version", -1)))
	_check("sparse_roundtrip", restored.call("deserialize_ecology", saved_eco, false)
		and TreeEcologyScript.signature(restored) == TreeEcologyScript.signature(atomic),
		"signature restored")
	var full: Dictionary = atomic.serialize()
	var full_restored: Object = ChunkDataScript.new()
	_check("full_record_roundtrip", full_restored.call("deserialize", full, true, true, false)
		and TreeEcologyScript.signature(full_restored) == TreeEcologyScript.signature(atomic)
		and _wood_at(full_restored, alocal) == wood, "tree + wood survived")
	var legacy: Dictionary = {"version": 1, "plants": [], "corrupted": [], "next_slice": -1.0}
	var legacy_chunk: Object = ChunkDataScript.new(Vector2i(0, 0))
	_check("legacy_payload_starts_without_trees", legacy_chunk.call("deserialize_ecology", legacy, true)
		and TreeEcologyScript.count_trees(legacy_chunk) == 0, "rebuild by WorldSave")

	# Chunk-level schema strictness, before the full WorldSave negative suite.
	var missing_trees: Dictionary = saved_eco.duplicate()
	missing_trees.erase("trees")
	_check("chunk_current_root_requires_trees", not restored.call(
		"deserialize_ecology", missing_trees, false), "tree_version only")
	var missing_version: Dictionary = saved_eco.duplicate()
	missing_version.erase("tree_version")
	_check("chunk_current_root_requires_tree_version", not restored.call(
		"deserialize_ecology", missing_version, false), "trees only")
	var wrong_version: Dictionary = saved_eco.duplicate()
	wrong_version["tree_version"] = 999
	_check("chunk_tree_version_mismatch_rejected", not restored.call(
		"deserialize_ecology", wrong_version, false), "version=999")
	var legacy_with_tree: Dictionary = legacy.duplicate()
	legacy_with_tree["trees"] = []
	_check("legacy_chunk_with_tree_fields_rejected", not restored.call(
		"deserialize_ecology", legacy_with_tree, true), "pre-tree + trees")


## --- real colonist work cycle ---------------------------------------------

func _integration_checks() -> void:
	var ready: bool = await _wait_until(func() -> bool: return _queue_empty(), 900)
	_check("chunks_loaded", ready, "queue=%d" % int(_controller.call("queue_size")))
	if not ready:
		return
	# Build an exact cross-chunk target at world tile (32,5): chunk (1,0),
	# colonist approaches from the west side of the border. The camera must
	# bring that chunk in before the fixture can be planted into live data.
	_controller.call("debug_move_camera", Vector2(TARGET_TREE.x * 16.0 + 8.0, TARGET_TREE.y * 16.0 + 8.0))
	var resident: bool = await _wait_until(func() -> bool: return _tile_resident(TARGET_TREE), 900)
	_check("cross_chunk_resident", resident, "queue=%d" % int(_controller.call("queue_size")))
	if not resident:
		return
	var planted: bool = bool(_controller.call("debug_set_tree", TARGET_TREE, 987654, 100))
	_check("fixture_tree_planted", planted, str(TARGET_TREE))
	# Make this the only visible mature tree near Colonist0, so the assertion
	# names one exact target instead of whichever natural tree is cheapest.
	_controller.fog.call("set_circle_radius", 3)
	_controller.call("debug_move_colonist_keep_work", 1, Vector2(2000.0, 2000.0))
	for dy in range(-6, 7):
		for dx in range(-6, 7):
			var tile := Vector2i(33 + dx, 5 + dy)
			if tile != TARGET_TREE:
				_controller.call("debug_set_tree", tile, 0, 0)
	_controller.fog.call("refresh_visible")
	await _wait_frames(10)
	var visible: bool = int((_controller.call("tree_info", TARGET_TREE) as Dictionary).get("tree_id", 0)) == 987654
	_check("tree_visible_to_controller", visible, "id=987654")

	var colonist_id: String = str(_controller.call("colonist_id_of", 0))
	_controller.call("set_work_priority", colonist_id, "mining", 0)
	_controller.call("set_work_priority", colonist_id, "research", 0)
	_controller.call("set_work_priority", colonist_id, "chopping", 1)
	var work_rows: Array = _controller.call("work_report")
	var first_row: Dictionary = work_rows[0]
	_check("chopping_priority_persisted", int(first_row.get("chopping", 0)) == 1,
		"Colonist0 chopping=%d" % int(first_row.get("chopping", 0)))
	var dispatched: int = int(_controller.call("debug_dispatch_now"))
	_check("chopping_job_dispatched", dispatched > 0, "claims=%d stats=%s note=%s" % [
		dispatched, str(_controller.call("work_dispatch_stats")),
		str(_controller.call("debug_work_note", colonist_id))])
	var claim: String = str(_controller.call("debug_claim_owner", "chop:32,5"))
	_check("stable_target_reservation", claim == colonist_id, "owner=%s" % claim)

	var chopped: bool = await _wait_until(func() -> bool: return _tree_felled(TARGET_TREE), 700)
	var info: Dictionary = _controller.call("tree_info", TARGET_TREE)
	var items: Dictionary = _controller.call("ground_items_at", TARGET_TREE)
	var wood: int = 0
	for row in (items.get("items", []) as Array):
		if str((row as Dictionary).get("item_type_id", "")) == ItemTypesScript.ID_WOOD_LOG:
			wood += int((row as Dictionary).get("count", 0))
	_check("colonist_removed_tree", chopped and int(info.get("tree_id", 0)) == TreeTypesScript.TREE_NONE,
		"id=%d growth=%d" % [int(info.get("tree_id", 0)), int(info.get("growth", -1))])
	_check("wood_log_on_ground", wood == 5, "wood=%d" % wood)
	_check("reservation_released_after_chop",
		str(_controller.call("debug_claim_owner", "chop:32,5")) == "", "released")
	_check("work_kind_cleared", str(_controller.call("colonist_work_kind", 0)) == "",
		str(_controller.call("colonist_work_kind", 0)))

	# Cross-chunk authority in the live streamer: the wood belongs to chunk (1,0).
	var east_chunk: Object = _controller.call("chunk_data", Vector2i(1, 0))
	var local := Vector2i(0, 5)
	_check("cross_chunk_output_in_owner_chunk", east_chunk != null
		and int(east_chunk.call("get_ground_item_count", local, ItemTypesScript.ID_WOOD_LOG)) == 5,
		"chunk=1,0 local=0,5")
	var west_chunk: Object = _controller.call("chunk_data", Vector2i(0, 0))
	_check("cross_chunk_no_duplicate_output", west_chunk == null
		or int(west_chunk.call("get_ground_item_count", Vector2i(31, 5),
			ItemTypesScript.ID_WOOD_LOG)) == 0, "no west duplicate")

	# Unload / reload must not resurrect the felled tree or drop the wood.
	_controller.call("debug_move_camera", Vector2(2000.0, 2000.0))
	await _wait_frames(90)
	_controller.call("debug_move_camera", Vector2(TARGET_TREE.x * 16.0, TARGET_TREE.y * 16.0))
	var reloaded: bool = await _wait_until(func() -> bool: return _tile_available(TARGET_TREE), 900)
	var after: Dictionary = _controller.call("tree_info", TARGET_TREE)
	var after_items: Dictionary = _controller.call("ground_items_at", TARGET_TREE)
	var after_wood: int = 0
	for row in (after_items.get("items", []) as Array):
		if str((row as Dictionary).get("item_type_id", "")) == ItemTypesScript.ID_WOOD_LOG:
			after_wood += int((row as Dictionary).get("count", 0))
	_check("unload_reload_keeps_cut_clear", reloaded
		and int(after.get("tree_id", 0)) == TreeTypesScript.TREE_NONE,
		"id=%d growth=%d" % [int(after.get("tree_id", 0)), int(after.get("growth", -1))])
	_check("unload_reload_keeps_wood", after_wood == 5, "wood=%d" % after_wood)


func _persist_write() -> void:
	# Own this slot explicitly: save_slot(other) would first commit the default
	# slot and switch worlds, losing the fixture we are about to build.
	_controller.call("start_new_world", SLOT)
	var ready: bool = await _wait_until(func() -> bool: return _queue_empty(), 900)
	_check("write_chunks_loaded", ready, "")
	if not ready:
		return
	_controller.call("debug_move_camera", Vector2(TARGET_TREE.x * 16.0 + 8.0, TARGET_TREE.y * 16.0 + 8.0))
	var resident: bool = await _wait_until(func() -> bool: return _tile_resident(TARGET_TREE), 900)
	_check("write_chunk_resident", resident, "")
	if not resident:
		return
	var planted: bool = bool(_controller.call("debug_set_tree", TARGET_TREE, 987654, 100))
	await _wait_frames(20)
	var result: Dictionary = _controller.call("chop_tree", TARGET_TREE)
	_check("write_chop_ok", planted and bool(result.get("ok", false)), str(result.get("reason", "")))
	var saved: bool = bool(_controller.call("save_slot", SLOT))
	_check("write_save_ok", saved, str(_controller.call("last_save_error")))
	var expected: Dictionary = {
		"slot": SLOT,
		"tile": [TARGET_TREE.x, TARGET_TREE.y],
		"tree_id": TreeTypesScript.TREE_NONE,
		"wood": 5,
		"world_time": _controller.call("simulation_time"),
	}
	var f: FileAccess = FileAccess.open(EXPECTED_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(expected, "  "))
		f.close()
	_check("write_expected_saved", FileAccess.file_exists(EXPECTED_PATH), EXPECTED_PATH)


func _persist_read() -> void:
	var f: FileAccess = FileAccess.open(EXPECTED_PATH, FileAccess.READ)
	if f == null:
		_check("fixture_present", false, EXPECTED_PATH)
		return
	var expected: Dictionary = JSON.parse_string(f.get_as_text())
	f.close()
	var ready: bool = await _wait_until(func() -> bool: return _queue_empty(), 900)
	_check("read_chunks_loaded", ready, "")
	if not ready:
		return
	var tile := Vector2i(int((expected.get("tile", [0, 0]) as Array)[0]),
		int((expected.get("tile", [0, 0]) as Array)[1]))
	_controller.call("debug_move_camera", Vector2(tile.x * 16.0 + 8.0, tile.y * 16.0 + 8.0))
	var resident: bool = await _wait_until(func() -> bool: return _tile_resident(tile), 900)
	_check("read_chunk_resident", resident, "")
	if not resident:
		return
	var info: Dictionary = _controller.call("tree_info", tile)
	_check("restart_keeps_cut_clear", bool(info.get("available", false))
		and int(info.get("tree_id", -1)) == int(expected.get("tree_id", 0)),
		"id=%d growth=%d" % [int(info.get("tree_id", -1)), int(info.get("growth", -1))])
	var items: Dictionary = _controller.call("ground_items_at", tile)
	var wood: int = 0
	var stack_ids: Array = []
	for row in (items.get("items", []) as Array):
		if str((row as Dictionary).get("item_type_id", "")) == ItemTypesScript.ID_WOOD_LOG:
			wood += int((row as Dictionary).get("count", 0))
			stack_ids.append(str((row as Dictionary).get("stack_id", "")))
	_check("restart_keeps_wood_log", wood == int(expected.get("wood", 0)), "wood=%d" % wood)
	# Cell index 160 = local (0,5) in chunk (1,0): the ID must not depend on
	# which side of the border the colonist walked from.
	_check("restart_stack_ids_stable", not stack_ids.is_empty()
		and str(stack_ids[0]).begins_with("s:1:0:160:wood.log:"), str(stack_ids))
	var root: Dictionary = _read_slot_root(str(expected.get("slot", SLOT)))
	_check("root_has_tree_version", int(root.get("tree_version", -1)) == TreeTypesScript.SCHEMA_VERSION,
		"tree_version=%d" % int(root.get("tree_version", -1)))
	_check("root_world_time_preserved", absf(float(root.get("world_time", -1.0))
		- float(expected.get("world_time", 0.0))) < 0.001, "time=%s" % str(root.get("world_time", -1.0)))


## --- real WorldSave v4 legacy tree migration -------------------------------

func _migration_checks() -> void:
	_controller.call("start_new_world", SLOT_MIGRATION)
	var ready: bool = await _wait_until(func() -> bool: return _queue_empty(), 900)
	_check("migration_chunks_loaded", ready, "")
	if not ready:
		return
	_controller.call("debug_move_camera", Vector2(128.0, 128.0))
	var resident: bool = await _wait_until(func() -> bool: return _tile_available(Vector2i(5, 5)), 900)
	_check("migration_chunk_resident", resident, "")
	if not resident:
		return

	var corrupt_tile := Vector2i(5, 5)
	var terrain_tile := Vector2i(8, 8)
	var item_tile := Vector2i(10, 10)
	var plant_tile := Vector2i(12, 12)
	var ore_tile := Vector2i(14, 14)
	var corruption: Dictionary = _controller.call("corrupt_tile", corrupt_tile, 2)
	_check("migration_runtime_corruption", bool(corruption.get("ok", false)), str(corruption))
	# A REAL terrain edit in the same chunk, persisted as a full record.
	var live: Object = _controller.call("chunk_data", Vector2i(0, 0))
	var terrain_ok: bool = live != null and bool(live.call("set_tile", _local_of_tile(terrain_tile), 2))
	_check("migration_terrain_edited", terrain_ok, "tile=%s id=2" % str(terrain_tile))
	var item_ok: bool = live != null and int(live.call("add_ground_items",
		_local_of_tile(item_tile), ItemTypesScript.ID_WOOD_LOG, 3).get("total", 0)) == 3
	_check("migration_ground_item_added", item_ok, "wood.log x3")
	var ore_ok: bool = bool(_controller.call("debug_set_surface_ore", ore_tile, 1, 7))
	_check("migration_ore_added", ore_ok, "ore=1 remaining=7")
	var plant_ok: bool = bool(_controller.call("debug_set_plant", plant_tile,
		PlantTypesScript.WILD, 4.0, true))
	_check("migration_plant_added", plant_ok, "wild biomass=4")

	var saved: bool = bool(_controller.call("save_slot", SLOT_MIGRATION))
	_check("migration_v4_saved", saved, str(_controller.call("last_save_error")))
	if not saved:
		return
	var root: Dictionary = _read_slot_root(SLOT_MIGRATION)
	_check("migration_root_was_current", int(root.get("tree_version", -1)) == TreeTypesScript.SCHEMA_VERSION,
		"tree_version=%d" % int(root.get("tree_version", -1)))
	var chunks_v: Variant = root.get("modified_chunks", [])
	_check("migration_has_full_chunk", chunks_v is Array and not (chunks_v as Array).is_empty(),
		"chunks=%d" % (chunks_v.size() if chunks_v is Array else -1))
	if not (chunks_v is Array) or (chunks_v as Array).is_empty():
		return
	var strippable: bool = false
	for row in (chunks_v as Array):
		var eco: Variant = (row as Dictionary).get("ecology", null)
		if eco is Dictionary and (eco as Dictionary).has("trees"):
			strippable = true
			(eco as Dictionary).erase("trees")
			(eco as Dictionary).erase("tree_version")
	root.erase("tree_version")
	_check("migration_tree_fields_stripped", strippable, "root + every chunk ecology")
	_check("migration_legacy_file_written", _write_slot_json(SLOT_MIGRATION, root), "pre-tree v4 file")

	var ws: Object = WorldSaveScript.new(SLOT_MIGRATION)
	var loaded: Dictionary = ws.call("load_world")
	_check("migration_load_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	if not bool(loaded.get("ok", false)):
		return
	_check("migration_flagged_legacy_trees", bool(loaded.get("legacy_trees", false))
		and int(loaded.get("tree_version", -1)) == TreeTypesScript.SCHEMA_VERSION,
		"legacy_trees=%s" % str(loaded.get("legacy_trees", "?")))
	var migrated: Object = ws.call("load_modified_chunk", "0,0")
	_check("migration_chunk_restored", migrated != null, "key=0,0")
	if migrated == null:
		return

	var corrupt_idx: int = TreeEcologyScript.cell_index(_local_of_tile(corrupt_tile))
	var terrain_idx: int = TreeEcologyScript.cell_index(_local_of_tile(terrain_tile))
	var item_idx: int = TreeEcologyScript.cell_index(_local_of_tile(item_tile))
	var plant_idx: int = TreeEcologyScript.cell_index(_local_of_tile(plant_tile))
	var ore_idx: int = TreeEcologyScript.cell_index(_local_of_tile(ore_tile))
	_check("migration_saved_corruption_intact", int(migrated.corruption[corrupt_idx]) != 0
		and int(migrated.tree_id[corrupt_idx]) == TreeTypesScript.TREE_NONE,
		"corruption=%d tree=%d" % [int(migrated.corruption[corrupt_idx]), int(migrated.tree_id[corrupt_idx])])
	_check("migration_saved_terrain_intact", int(migrated.tiles[terrain_idx]) == 2
		and int(migrated.tree_id[terrain_idx]) == TreeTypesScript.TREE_NONE,
		"terrain=%d tree=%d" % [int(migrated.tiles[terrain_idx]), int(migrated.tree_id[terrain_idx])])
	var clean_tree: int = 0
	var residual_ok: bool = true
	for i in TreeEcologyScript.CELL_COUNT:
		var bad: bool = int(migrated.corruption[i]) != 0 or int(migrated.tiles[i]) != TreeTypesScript.TERRAIN_FOREST
		if bad and (int(migrated.tree_id[i]) != TreeTypesScript.TREE_NONE
				or int(migrated.tree_growth[i]) != 0 or int(migrated.tree_roots[i]) != 0
				or float(migrated.tree_updated[i]) != 0.0):
			residual_ok = false
		if not bad and int(migrated.tree_id[i]) != TreeTypesScript.TREE_NONE:
			clean_tree += 1
	_check("migration_no_residual_on_blocked_cells", residual_ok, "all blocked cells empty")
	_check("migration_clean_forest_has_trees", clean_tree > 0, "trees=%d" % clean_tree)
	TreeEcologyScript.catch_up(migrated, 100000.0)
	var corrupt_after: int = 0
	for i in TreeEcologyScript.CELL_COUNT:
		if int(migrated.corruption[i]) != 0 and int(migrated.tree_id[i]) != TreeTypesScript.TREE_NONE:
			corrupt_after += 1
	_check("migration_corruption_stays_tree_free", corrupt_after == 0, "trees=%d" % corrupt_after)

	_check("migration_ground_items_preserved", _wood_at(migrated, _local_of_tile(item_tile)) == 3,
		"wood=%d" % _wood_at(migrated, _local_of_tile(item_tile)))
	_check("migration_ore_preserved", int(migrated.surface_ore_ids[ore_idx]) == 1
		and int(migrated.surface_ore_remaining[ore_idx]) == 7,
		"id=%d remaining=%d" % [int(migrated.surface_ore_ids[ore_idx]),
			int(migrated.surface_ore_remaining[ore_idx])])
	_check("migration_plant_preserved", int(migrated.plant_type[plant_idx]) == PlantTypesScript.WILD
		and int(migrated.plant_biomass[plant_idx]) > 0,
		"species=%d biomass=%.1f" % [int(migrated.plant_type[plant_idx]),
			float(migrated.plant_biomass[plant_idx])])
	_check("migration_exploration_preserved", int(loaded.get("restored_chunks", 0)) > 0
		and loaded.has("exploration"), "chunks=%d" % int(loaded.get("restored_chunks", 0)))
	_check("migration_world_time_preserved", absf(float(loaded.get("world_time", -1.0))
		- float(root.get("world_time", 0.0))) < 0.001, "time=%s" % str(loaded.get("world_time", -1.0)))


## --- WorldSave tree schema negative suite ----------------------------------

func _schema_checks() -> void:
	_controller.call("start_new_world", SLOT_SCHEMA)
	var ready: bool = await _wait_until(func() -> bool: return _queue_empty(), 900)
	_check("schema_chunks_loaded", ready, "")
	if not ready:
		return
	_controller.call("debug_move_camera", Vector2(128.0, 128.0))
	var resident: bool = await _wait_until(func() -> bool: return _tile_available(Vector2i(5, 5)), 900)
	_check("schema_chunk_resident", resident, "")
	if not resident:
		return
	var saved: bool = bool(_controller.call("save_slot", SLOT_SCHEMA))
	_check("schema_valid_save_written", saved, str(_controller.call("last_save_error")))
	if not saved:
		return
	var base: Dictionary = _read_slot_root(SLOT_SCHEMA)
	_check("schema_root_current", int(base.get("tree_version", -1)) == TreeTypesScript.SCHEMA_VERSION,
		"tree_version=%d" % int(base.get("tree_version", -1)))
	var ws_ok: Object = WorldSaveScript.new(SLOT_SCHEMA)
	var ok_result: Dictionary = ws_ok.call("load_world")
	var ok_keys: Array = ws_ok.call("modified_keys")
	var ok_chunk: Object = null
	var ok_key: String = "-"
	var ok_trees: int = 0
	for key_v in ok_keys:
		var candidate: Object = ws_ok.call("load_modified_chunk", str(key_v))
		if candidate == null:
			continue
		var n: int = TreeEcologyScript.count_trees(candidate)
		if n > ok_trees:
			ok_trees = n
			ok_chunk = candidate
			ok_key = str(key_v)
	_check("schema_valid_save_loads", bool(ok_result.get("ok", false))
		and ok_chunk != null and ok_trees > 0,
		"ok=%s key=%s trees=%d" % [str(ok_result.get("ok", false)), ok_key, ok_trees])

	_negative_schema("missing_trees", base, "missing_trees")
	_negative_schema("only_tree_version", base, "only_tree_version")
	_negative_schema("only_trees", base, "only_trees")
	_negative_schema("chunk_version_mismatch", base, "chunk_version_mismatch")
	_negative_schema("legacy_root_with_trees", base, "legacy_root_with_trees")
	_negative_schema("root_version_mismatch", base, "root_version_mismatch")
	_negative_schema("tree_without_ecology_marker", base, "tree_without_ecology_marker")


func _negative_schema(tag: String, base: Dictionary, kind: String) -> void:
	var payload: Dictionary = base.duplicate(true)
	var chunks: Array = payload.get("modified_chunks", []) as Array
	if chunks.is_empty():
		_check("schema_" + tag, false, "no chunks")
		return
	var eco: Dictionary = (chunks[0] as Dictionary).get("ecology", {}) as Dictionary
	match kind:
		"missing_trees":
			eco.erase("trees")
		"only_tree_version":
			eco.erase("trees")
		"only_trees":
			eco.erase("tree_version")
		"chunk_version_mismatch":
			eco["tree_version"] = 999
		# A root that predates trees must not ship tree bytes: that combination
		# let a file with a stripped root marker silently resurrect a felled
		# forest, so it is refused instead of being rebuilt.
		"legacy_root_with_trees":
			payload.erase("tree_version")
		"root_version_mismatch":
			payload["tree_version"] = 999
		"tree_without_ecology_marker":
			payload.erase("ecology_version")
	var slot: String = "issue34a_bad_" + tag
	_check("schema_bad_written_" + tag, _write_slot_json(slot, payload), slot)
	var ws: Object = WorldSaveScript.new(slot)
	# Stage a sentinel first: a rejected load may not replace live session state.
	ws.call("save_modified_chunk", ChunkDataScript.new(Vector2i(7, 7)))
	var result: Dictionary = ws.call("load_world")
	_check("schema_reject_" + tag, not bool(result.get("ok", false)), str(result.get("error", "")))
	_check("schema_no_partial_" + tag, int(ws.call("modified_chunk_count")) == 1
		and bool(ws.call("has_modified_chunk", "7,7")),
		"chunks=%d" % int(ws.call("modified_chunk_count")))


func _local_of_tile(world_tile: Vector2i) -> Vector2i:
	return ChunkCoordsScript.world_to_local_tile(world_tile)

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


func _shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	var err: int = img.save_png(path)
	_check("shot_" + tag, err == OK, path)


func _shot_checks() -> void:
	var ready: bool = await _wait_until(func() -> bool: return _queue_empty(), 900)
	_check("shot_chunks_loaded", ready, "")
	if not ready:
		return
	# Center on the colonists: fog follows them, not the camera, so a camera
	# parked at the world origin would photograph an almost empty viewport.
	_controller.call("debug_move_camera", Vector2(528.0, 88.0))
	await _wait_frames(30)
	var natural: Dictionary = _controller.call("debug_find_tree", Vector2i(18, 0), Vector2i(50, 26))
	_check("shot_natural_tree_found", bool(natural.get("found", false)), str(natural.get("tile", Vector2i.ZERO)))
	var tree_view: Object = _controller.get("_tree_view")
	if bool(natural.get("found", false)):
		var tile: Vector2i = natural.get("tile", Vector2i.ZERO)
		_check("tree_overlay_rendered", tree_view != null
			and int(tree_view.call("rendered_tree_kind", tile)) == 1,
			"atlas=%d" % (int(tree_view.call("rendered_tree_kind", tile)) if tree_view != null else -1))
		# Close-up on the exact tree that is about to be felled: at 16 px per
		# tile a felled cell is a few pixels, which is not evidence. The zoom is
		# a playback-only camera setting, so the frame still shows the real world.
		_controller.call("debug_move_camera",
			Vector2(float(tile.x) * 16.0 + 8.0, float(tile.y) * 16.0 + 8.0))
		_controller.call("debug_set_camera_zoom", 4.0)
		await _wait_frames(20)
	await _shot("01_forest_generated")
	if bool(natural.get("found", false)):
		var tile: Vector2i = natural.get("tile", Vector2i.ZERO)
		var result: Dictionary = _controller.call("chop_tree", tile)
		_check("shot_chop_ok", bool(result.get("ok", false)), str(result.get("reason", "")))
		await _wait_frames(6)
		await _shot("02_tree_chopped")
		# The visual pair only counts if the sprite really left the layer and the
		# wood really landed on the ground in the same transaction.
		var rendered_after: int = int(tree_view.call("rendered_tree_kind", tile)) if tree_view != null else -2
		_check("shot_tree_overlay_erased", rendered_after == -1, "rendered=%d" % rendered_after)
		var ground: Dictionary = _controller.call("ground_items_at", tile)
		var wood: int = 0
		for stack in (ground.get("items", []) as Array):
			if str((stack as Dictionary).get("item_type_id", "")) == ItemTypesScript.ID_WOOD_LOG:
				wood += int((stack as Dictionary).get("count", 0))
		_check("shot_wood_on_ground", wood > 0, "wood.log=%d" % wood)
	_controller.call("debug_set_camera_zoom", 1.0)
	_controller.call("debug_move_camera", Vector2(528.0, 88.0))
	await _wait_frames(10)
	var planted: bool = bool(_controller.call("debug_set_tree", TARGET_TREE, 987654, 100))
	await _wait_frames(10)
	await _shot("03_cross_chunk_tree")
	_check("shot_cross_chunk_planted", planted, str(TARGET_TREE))
