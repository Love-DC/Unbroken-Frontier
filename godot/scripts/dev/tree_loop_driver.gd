extends Node

## Issue #34-A verification driver.
##
## Modes (--uf-tree-mode=):
##   unit          pure generation / identity / atomicity / save-channel checks;
##   integration   real colonist dispatch (navigation + reservation + work cycle);
##   persist_write chop in a real scene, save to a slot, write expected JSON;
##   persist_read  NEW Godot process: read the slot back and compare every tree
##                 and every wood.log stack;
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

const EXPECTED_PATH: String = "user://issue34a_expected.json"
const REPORT_PATH: String = "user://issue34a_report.json"
const SLOT: String = "issue34a"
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
	return int(info.get("growth", -1)) == 0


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

	# Corruption never leaves a tree or a recoverable root.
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
		if int(corrupt_chunk.corruption[i]) != 0 and int(corrupt_chunk.tree_growth[i]) > 0:
			recovered += 1
	_check("corruption_blocks_regrowth", recovered == 0, "recovered=%d" % recovered)

	# A chopped stump keeps its identity and grows back from its own timestamp.
	var regrow: Object = ChunkGeneratorScript.generate(Vector2i(0, 0), seed)
	var ridge: int = _find_tree(regrow)
	var regrow_local: Vector2i = _local_of(ridge)
	var regrow_id: int = int(regrow.tree_id[ridge])
	var regrow_chop: Dictionary = TreeEcologyScript.chop(regrow, regrow_local, 0.0, _wood_commit(regrow))
	_check("chop_clears_growth_keeps_identity", bool(regrow_chop.get("ok", false))
		and int(regrow.tree_growth[ridge]) == 0 and int(regrow.tree_id[ridge]) == regrow_id,
		"id=%d wood=%d" % [regrow_id, int(regrow_chop.get("wood", 0))])
	TreeEcologyScript.catch_up(regrow, 20.0)
	_check("stump_recovers_without_corruption", int(regrow.tree_growth[ridge]) > 0,
		"growth=%d" % int(regrow.tree_growth[ridge]))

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
		and _wood_at(atomic, alocal) == wood and int(atomic.tree_growth[ai]) == 0,
		"wood=%d ground=%d" % [wood, _wood_at(atomic, alocal)])
	_check("wood_does_not_use_plant_material", int(atomic.call("get_ground_item_count",
		alocal, ItemTypesScript.ID_PLANT_MATERIAL)) == 0, "plant.material=0")
	_check("conservation_exact_output", _wood_at(atomic, alocal) == wood
		and int(chop.get("wood", -1)) == wood, "expected=%d" % wood)
	_check("second_chop_refused", not bool(TreeEcologyScript.chop(
		atomic, alocal, 11.0, _wood_commit(atomic)).get("ok", false)), "stump has no wood")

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
	_check("sparse_roundtrip", restored.call("deserialize_ecology", saved_eco)
		and TreeEcologyScript.signature(restored) == TreeEcologyScript.signature(atomic),
		"signature restored")
	var full: Dictionary = atomic.serialize()
	var full_restored: Object = ChunkDataScript.new()
	_check("full_record_roundtrip", full_restored.call("deserialize", full)
		and TreeEcologyScript.signature(full_restored) == TreeEcologyScript.signature(atomic)
		and _wood_at(full_restored, alocal) == wood, "tree + wood survived")
	var legacy: Dictionary = {"version": 1, "plants": [], "corrupted": [], "next_slice": -1.0}
	var legacy_chunk: Object = ChunkDataScript.new(Vector2i(0, 0))
	_check("legacy_payload_starts_without_trees", legacy_chunk.call("deserialize_ecology", legacy)
		and TreeEcologyScript.count_trees(legacy_chunk) == 0, "rebuild by WorldSave")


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
	_check("colonist_felled_tree", chopped and int(info.get("tree_id", 0)) == 987654,
		"growth=%d id=%d" % [int(info.get("growth", -1)), int(info.get("tree_id", 0))])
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
	_check("unload_reload_keeps_stump", reloaded and int(after.get("tree_id", 0)) == 987654
		and int(after.get("growth", -1)) == 0, "id=%d growth=%d" % [
			int(after.get("tree_id", 0)), int(after.get("growth", -1))])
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
		"tree_id": 987654,
		"growth": 0,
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
	_check("restart_keeps_tree_identity", bool(info.get("available", false))
		and int(info.get("tree_id", 0)) == int(expected.get("tree_id", 0))
		and int(info.get("growth", -1)) == int(expected.get("growth", 0)),
		"id=%d growth=%d" % [int(info.get("tree_id", 0)), int(info.get("growth", -1))])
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
	if bool(natural.get("found", false)):
		var tree_view: Object = _controller.get("_tree_view")
		var tile: Vector2i = natural.get("tile", Vector2i.ZERO)
		_check("tree_overlay_rendered", tree_view != null
			and int(tree_view.call("rendered_tree_kind", tile)) == 1,
			"atlas=%d" % (int(tree_view.call("rendered_tree_kind", tile)) if tree_view != null else -1))
	await _shot("01_forest_generated")
	if bool(natural.get("found", false)):
		var tile: Vector2i = natural.get("tile", Vector2i.ZERO)
		var result: Dictionary = _controller.call("chop_tree", tile)
		_check("shot_chop_ok", bool(result.get("ok", false)), str(result.get("reason", "")))
		await _wait_frames(6)
		await _shot("02_tree_chopped")
	var planted: bool = bool(_controller.call("debug_set_tree", TARGET_TREE, 987654, 100))
	await _wait_frames(10)
	await _shot("03_cross_chunk_tree")
	_check("shot_cross_chunk_planted", planted, str(TARGET_TREE))
