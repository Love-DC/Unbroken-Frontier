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
const TreeHistoryViewScript = preload("res://scripts/world/tree_history_view.gd")
const TreeViewScript = preload("res://scripts/world/tree_view.gd")
const ExplorationStateScript = preload("res://scripts/world/exploration_state.gd")

const EXPECTED_PATH: String = "user://issue34a_expected.json"
const REPORT_PATH: String = "user://issue34a_report.json"
const SLOT: String = "issue34a"
const SLOT_MIGRATION: String = "issue34a_legacy_migration"
const SLOT_SCHEMA: String = "issue34a_schema_base"
const SLOT_V1: String = "issue34a_tree_v1"
const SLOT_REPLAY: String = "issue34a_tree_replay"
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
		"growth_view":
			await _growth_view_checks()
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


## --- exact fixtures ---------------------------------------------------------

## A chunk with no terrain and no trees at all. Cross-chunk and time-slice
## checks need exactly one source and one target; natural forest would make the
## result depend on which cells happened to be seeded first.
func _bare_chunk(coord: Vector2i) -> Object:
	var data: Object = ChunkDataScript.new(coord)
	data.tiles.fill(0)
	return data


func _forest_cell(data: Object, local: Vector2i) -> void:
	data.tiles[_cell_index(local)] = TreeTypesScript.TERRAIN_FOREST


func _place_tree(data: Object, local: Vector2i, tree_id: int, growth: int) -> void:
	var idx: int = _cell_index(local)
	data.tree_id[idx] = tree_id
	data.tree_growth[idx] = growth
	data.tree_roots[idx] = TreeTypesScript.FLAG_ROOTS
	data.tree_updated[idx] = 0.0


## Deterministic provider over an explicit set of fixture chunks. Every tile it
## is asked about is answered, so "no tree" here really means "this fixture has
## no tree", not "this tile was never loaded".
func _chunk_provider(chunks: Dictionary) -> Callable:
	return func(world_tile: Vector2i, _at_time: float) -> Dictionary:
		var coord: Vector2i = ChunkCoordsScript.world_to_chunk(world_tile)
		var key: String = ChunkCoordsScript.chunk_key(coord)
		var data_v: Variant = chunks.get(key, null)
		if data_v == null:
			return {"available": false, "tree_id": 0, "growth": 0, "mature": false, "corrupted": false}
		var data: Object = data_v as Object
		var local: Vector2i = ChunkCoordsScript.world_to_local_tile(world_tile)
		var idx: int = _cell_index(local)
		var id: int = int(data.tree_id[idx])
		var growth: int = int(data.tree_growth[idx])
		return {
			"available": true,
			"tree_id": id,
			"growth": growth,
			"mature": id != TreeTypesScript.TREE_NONE and growth >= TreeTypesScript.GROWTH_MATURE,
			"corrupted": int(data.corruption[idx]) != 0,
		}


## Time-aware variant of `_chunk_provider`: the reported growth is the cell's
## growth AT the requested moment, computed with the same closed form growth
## uses. A neighbour that is still immature at t=0 can therefore mature inside a
## slice, which is exactly the case the fast-forward must not skip.
func _timed_provider(chunks: Dictionary) -> Callable:
	return func(world_tile: Vector2i, at_time: float) -> Dictionary:
		var coord: Vector2i = ChunkCoordsScript.world_to_chunk(world_tile)
		var key: String = ChunkCoordsScript.chunk_key(coord)
		var data_v: Variant = chunks.get(key, null)
		if data_v == null:
			return {"available": false, "tree_id": 0, "growth": 0, "mature": false, "corrupted": false}
		var data: Object = data_v as Object
		var local: Vector2i = ChunkCoordsScript.world_to_local_tile(world_tile)
		var idx: int = _cell_index(local)
		var id: int = int(data.tree_id[idx])
		var growth: int = int(data.tree_growth[idx])
		if id != TreeTypesScript.TREE_NONE and growth < TreeTypesScript.GROWTH_MAX \
				and int(data.corruption[idx]) == 0:
			var elapsed: float = maxf(0.0, at_time - float(data.tree_updated[idx]))
			growth = mini(TreeTypesScript.GROWTH_MAX,
				growth + int(floor(elapsed * TreeTypesScript.GROWTH_PER_SECOND)))
		return {
			"available": true,
			"tree_id": id,
			"growth": growth,
			"mature": id != TreeTypesScript.TREE_NONE and growth >= TreeTypesScript.GROWTH_MATURE,
			"corrupted": int(data.corruption[idx]) != 0,
		}


func _advance_to(data: Object, target_time: float, step: float = TreeTypesScript.ESTABLISHMENT_INTERVAL) -> void:
	var t: float = step
	while t <= target_time + 0.001:
		TreeEcologyScript.catch_up(data, t)
		t += step


## Two-chunk fixture for the load-order check. `a` holds one mature tree on its
## east border, `b` is bare forest along its west border plus one inland source.
## Each target is replayed against its OWN time-aware view, built from the same
## origin state, so the order the two chunks are simulated in cannot change what
## either of them sees across the border.
func _load_order_pair(order: Array, target_time: float, seed: int) -> Array:
	var a: Object = _bare_chunk(Vector2i(6, 0))
	var b: Object = _bare_chunk(Vector2i(7, 0))
	_place_tree(a, Vector2i(31, 5), 620001, TreeTypesScript.GROWTH_MAX)
	_forest_cell(a, Vector2i(31, 5))
	for y in range(0, 32):
		_forest_cell(b, Vector2i(0, y))
	_place_tree(b, Vector2i(16, 16), 620002, TreeTypesScript.GROWTH_MAX)
	_forest_cell(b, Vector2i(16, 16))
	var view_a: Object = TreeHistoryViewScript.new(seed)
	view_a.call("add_chunk", a)
	view_a.call("add_chunk", b)
	var view_b: Object = TreeHistoryViewScript.new(seed)
	view_b.call("add_chunk", a)
	view_b.call("add_chunk", b)
	view_a.call("begin_tick", 100000)
	view_b.call("begin_tick", 100000)
	for role in order:
		if str(role) == "a":
			TreeEcologyScript.catch_up(a, target_time, seed, Callable(view_a, "cell_at"))
		else:
			TreeEcologyScript.catch_up(b, target_time, seed, Callable(view_b, "cell_at"))
	return [TreeEcologyScript.signature(a), TreeEcologyScript.signature(b),
		TreeEcologyScript.count_trees(a), TreeEcologyScript.count_trees(b)]


## First slice index whose establishment roll passes for this world tile.
func _first_passing_slice(wx: int, wy: int, seed: int, limit: int = 64) -> int:
	for k in limit:
		if TreeTypesScript.roll(seed, wx, wy,
				TreeTypesScript.establishment_salt_for_slice(k)) < TreeTypesScript.ESTABLISHMENT_CHANCE:
			return k
	return -1


## --- unit ------------------------------------------------------------------

func _growth_partition_checks() -> void:
	var seed := ChunkCoordsScript.SEED
	var cell := Vector2i(8, 8)
	var index := _cell_index(cell)
	var direct := _bare_chunk(Vector2i.ZERO)
	var frequent := _bare_chunk(Vector2i.ZERO)
	for chunk in [direct, frequent]:
		_forest_cell(chunk, cell)
		_place_tree(chunk, cell, 9001, 67)
	TreeEcologyScript.grow_to(direct, 5.0)
	for now in [2.0, 4.0, 5.0]:
		TreeEcologyScript.grow_to(frequent, now)
	_check("growth_keeps_partial_seconds", direct.tree_growth[index] == 70
		and TreeEcologyScript.signature(frequent) == TreeEcologyScript.signature(direct),
		"frequent=%d direct=%d" % [frequent.tree_growth[index], direct.tree_growth[index]])

	# Resume between two ticks. Float32 seconds on disk must not invent
	# or lose a unit on the next growth boundary.
	var partial := ChunkGeneratorScript.generate(Vector2i(-1, 0), seed)
	var uninterrupted := ChunkGeneratorScript.generate(Vector2i(-1, 0), seed)
	TreeEcologyScript.catch_up(partial, 2.4, seed)
	var resumed := ChunkGeneratorScript.generate(Vector2i(-1, 0), seed)
	var restored: bool = resumed.deserialize_ecology(partial.serialize_ecology(), false, 2.4)
	for now in [4.0, 5.0, 17.2, 19.9, 20.0, 23.4, 61.25, 127.5]:
		TreeEcologyScript.catch_up(resumed, now, seed)
	TreeEcologyScript.catch_up(uninterrupted, 127.5, seed)
	_check("growth_clock_survives_partial_tick_reload", restored
		and TreeEcologyScript.signature(uninterrupted) == TreeEcologyScript.signature(resumed), "2.4 to 127.5")

	# At t=40 the source reaches maturity exactly. Choose a target whose
	# establishment roll succeeds in that slice and compare to explicit steps.
	var target := Vector2i.ZERO
	for x in range(2, 30):
		if TreeTypesScript.roll(seed, x, 16, TreeTypesScript.establishment_salt_for_slice(1)) < TreeTypesScript.ESTABLISHMENT_CHANCE:
			target = Vector2i(x, 16)
			break
	var source := target + Vector2i.RIGHT
	var reference := _bare_chunk(Vector2i.ZERO)
	var jump := _bare_chunk(Vector2i.ZERO)
	for chunk in [reference, jump]:
		_forest_cell(chunk, source)
		_forest_cell(chunk, target)
		_place_tree(chunk, source, 9002, 46)
	TreeEcologyScript.advance_one_slice(reference, 0, 20.0, seed)
	TreeEcologyScript.advance_one_slice(reference, 1, 40.0, seed)
	TreeEcologyScript.catch_up(jump, 40.0, seed)
	_check("maturity_boundary_can_seed", target != Vector2i.ZERO and reference.tree_id[_cell_index(target)] != 0
		and TreeEcologyScript.signature(reference) == TreeEcologyScript.signature(jump),
		"reference=%d jump=%d" % [reference.tree_id[_cell_index(target)], jump.tree_id[_cell_index(target)]])


func _unit_checks() -> void:
	_growth_partition_checks()
	_check("visual_stage_boundaries", TreeTypesScript.visual_stage(0) == TreeViewScript.KIND_STUMP
		and TreeTypesScript.visual_stage(5) == TreeViewScript.KIND_SEEDLING
		and TreeTypesScript.visual_stage(24) == TreeViewScript.KIND_SEEDLING
		and TreeTypesScript.visual_stage(25) == TreeViewScript.KIND_YOUNG
		and TreeTypesScript.visual_stage(69) == TreeViewScript.KIND_YOUNG
		and TreeTypesScript.visual_stage(70) == TreeViewScript.KIND_MATURE
		and TreeTypesScript.visual_stage(100) == TreeViewScript.KIND_MATURE)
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
	TreeEcologyScript.catch_up(corrupt_chunk, 2000.0)
	var recovered: int = 0
	for i in TreeEcologyScript.CELL_COUNT:
		if int(corrupt_chunk.corruption[i]) != 0 and (int(corrupt_chunk.tree_id[i]) != TreeTypesScript.TREE_NONE
				or int(corrupt_chunk.tree_growth[i]) > 0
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
	for t in [1.0, 20.0, 120.0, 2000.0]:
		TreeEcologyScript.catch_up(felled, t)
	# The felled individual never returns. A NEW tree may legitimately be
	# established on the same cell by seed dispersal from a living neighbour --
	# but only as a different, valid individual, never as a refreshed old id.
	var occupant: int = int(felled.tree_id[ridge])
	_check("no_time_refreshes_felled_tree", _find_tree_with_id(felled, ridge_id) < 0
		and (occupant == TreeTypesScript.TREE_NONE
			or (TreeTypesScript.is_valid_id(occupant) and occupant != ridge_id)),
		"old=%d cell=%d" % [ridge_id, occupant])

	# Empty forest with no living seed source must stay empty, however long the
	# replay runs (no provider: this chunk has no neighbours in this fixture).
	var barren: Object = ChunkGeneratorScript.generate(Vector2i(0, 0), seed)
	for i in TreeEcologyScript.CELL_COUNT:
		TreeEcologyScript.clear_tree(barren, i)
	var barren_target: Vector2i = Vector2i(16, 16)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			barren.tiles[_cell_index(Vector2i(16 + dx, 16 + dy))] = TreeTypesScript.TERRAIN_FOREST
	TreeEcologyScript.catch_up(barren, 20.0)
	TreeEcologyScript.catch_up(barren, 2000.0)
	_check("no_seed_source_no_tree", int(barren.tree_id[_cell_index(barren_target)]) == TreeTypesScript.TREE_NONE
		and TreeEcologyScript.count_trees(barren) == 0,
		"cell=%d trees=%d" % [int(barren.tree_id[_cell_index(barren_target)]),
			TreeEcologyScript.count_trees(barren)])

	# --- Issue #34-A round 3: dispersal time slices -------------------------
	var cursor_probe: Object = ChunkGeneratorScript.generate(Vector2i(3, 3), seed)
	_check("tree_cursor_unset_before_first_tick", float(cursor_probe.tree_next_slice) < 0.0,
		"cursor=%.1f" % float(cursor_probe.tree_next_slice))
	var first_tick: Dictionary = TreeEcologyScript.catch_up(cursor_probe, 45.0)
	_check("tree_cursor_advances_on_slice_boundary",
		bool(first_tick.get("initialized", false))
		and absf(float(cursor_probe.tree_next_slice) - 40.0) < 0.001,
		"cursor=%.1f slices=%d" % [float(cursor_probe.tree_next_slice), int(first_tick.get("slices", 0))])
	var cursor_eco: Dictionary = cursor_probe.serialize_ecology()
	var cursor_restored: Object = ChunkDataScript.new(Vector2i(3, 3))
	# The save time is part of the record contract now: a cursor may not claim
	# more history than the moment the file was written. 45.0 is the world time
	# the chunk above was actually caught up to.
	_check("tree_cursor_persisted_roundtrip",
		bool(cursor_restored.call("deserialize_ecology", cursor_eco, false, 45.0))
		and absf(float(cursor_restored.tree_next_slice) - float(cursor_probe.tree_next_slice)) < 0.001
		and TreeEcologyScript.signature(cursor_restored) == TreeEcologyScript.signature(cursor_probe),
		"cursor=%.1f" % float(cursor_restored.tree_next_slice))

	# Stepping slice by slice and jumping straight to the same time must agree.
	var stepped: Object = ChunkGeneratorScript.generate(Vector2i(1, 3), seed)
	var jumped: Object = ChunkGeneratorScript.generate(Vector2i(1, 3), seed)
	_advance_to(stepped, 400.0)
	var jump_step: Dictionary = TreeEcologyScript.catch_up(jumped, 400.0)
	_check("jump_replays_every_slice", TreeEcologyScript.signature(stepped) == TreeEcologyScript.signature(jumped)
		and absf(float(stepped.tree_next_slice) - float(jumped.tree_next_slice)) < 0.001
		and int(jump_step.get("backlog", -1)) == 0,
		"established=%d slices=%d cursor=%.1f" % [int(jump_step.get("established", 0)),
			int(jump_step.get("slices", 0)), float(jumped.tree_next_slice)])
	_check("jump_and_steps_establish_the_same_trees",
		TreeEcologyScript.count_trees(stepped) == TreeEcologyScript.count_trees(jumped),
		"stepped=%d jumped=%d" % [TreeEcologyScript.count_trees(stepped),
			TreeEcologyScript.count_trees(jumped)])

	# Unload at t=120, save, reload, finish the replay: identical to a chunk that
	# never left memory. This is the bug the cursor exists to prevent.
	var reference: Object = ChunkGeneratorScript.generate(Vector2i(2, -2), seed)
	_advance_to(reference, 400.0)
	var interrupted: Object = ChunkGeneratorScript.generate(Vector2i(2, -2), seed)
	_advance_to(interrupted, 120.0)
	var interrupted_eco: Dictionary = interrupted.serialize_ecology()
	var reloaded: Object = ChunkGeneratorScript.generate(Vector2i(2, -2), seed)
	var reloaded_ok: bool = bool(reloaded.call("deserialize_ecology", interrupted_eco, false, 120.0))
	var reload_resume: Dictionary = TreeEcologyScript.catch_up(reloaded, 400.0)
	_check("unload_reload_matches_continuous",
		reloaded_ok and TreeEcologyScript.signature(reference) == TreeEcologyScript.signature(reloaded),
		"cursor=%.1f slices=%d" % [float(reloaded.tree_next_slice),
			int(reload_resume.get("slices", 0))])

	# Corruption that happens between the save and the resume stays barren
	# through the whole replay gap.
	var gap: Object = ChunkGeneratorScript.generate(Vector2i(0, 0), seed)
	_advance_to(gap, 40.0)
	PlantEcologyScript.apply_corruption(gap, Vector2i(16, 16), 5)
	var gap_resume: Dictionary = TreeEcologyScript.catch_up(gap, 2000.0)
	var gap_trees: int = 0
	for i in TreeEcologyScript.CELL_COUNT:
		if int(gap.corruption[i]) != 0 and int(gap.tree_id[i]) != TreeTypesScript.TREE_NONE:
			gap_trees += 1
	_check("corruption_survives_replay_gap", gap_trees == 0
		and int(gap_resume.get("backlog", -1)) == 0, "trees=%d" % gap_trees)

	# A paused frame must not move the clock: same call, same time, no change.
	var paused: Object = ChunkGeneratorScript.generate(Vector2i(0, 0), seed)
	TreeEcologyScript.catch_up(paused, 200.0)
	var paused_sig: String = TreeEcologyScript.signature(paused)
	var paused_cursor: float = float(paused.tree_next_slice)
	TreeEcologyScript.catch_up(paused, 200.0)
	TreeEcologyScript.catch_up(paused, 200.0)
	_check("no_advance_without_time",
		paused_sig == TreeEcologyScript.signature(paused)
		and absf(paused_cursor - float(paused.tree_next_slice)) < 0.001,
		"cursor=%.1f" % float(paused.tree_next_slice))

	# A seedling established in slice k must not seed its neighbours in the SAME
	# slice. Fixture: one mature source, target A next to it, target B two tiles
	# away -- B can only be reached after A has grown into a source.
	var source_local := Vector2i(16, 16)
	var pass_slice: int = -1
	for ox in range(1, 28):
		source_local = Vector2i(ox, 16)
		var probe_wx: int = origin.x + ox + 1
		if _first_passing_slice(probe_wx, origin.y + 16, seed, 1) == 0:
			pass_slice = 0
			break
	_check("same_slice_fixture_found", pass_slice == 0, "source=%s" % str(source_local))
	var same_slice: Object = _bare_chunk(Vector2i(0, 0))
	same_slice.corruption.fill(0)
	for i in TreeEcologyScript.CELL_COUNT:
		TreeEcologyScript.clear_tree(same_slice, i)
	var target_a := Vector2i(source_local.x + 1, 16)
	var target_b := Vector2i(source_local.x + 2, 16)
	_forest_cell(same_slice, source_local)
	_forest_cell(same_slice, target_a)
	_forest_cell(same_slice, target_b)
	_place_tree(same_slice, source_local, 555001, TreeTypesScript.GROWTH_MAX)
	var slice_one: Dictionary = TreeEcologyScript.catch_up(same_slice, 20.0)
	var a_idx: int = _cell_index(target_a)
	var b_idx: int = _cell_index(target_b)
	_check("seedling_not_source_in_same_slice",
		int(slice_one.get("slices", 0)) == 1
		and int(same_slice.tree_id[a_idx]) != TreeTypesScript.TREE_NONE
		and int(same_slice.tree_id[b_idx]) == TreeTypesScript.TREE_NONE,
		"a=%d b=%d" % [int(same_slice.tree_id[a_idx]), int(same_slice.tree_id[b_idx])])
	var young_ok: bool = true
	for t in [40.0, 60.0, 80.0, 100.0, 120.0]:
		TreeEcologyScript.catch_up(same_slice, t)
		if int(same_slice.tree_id[b_idx]) != TreeTypesScript.TREE_NONE:
			young_ok = false
	_check("seedling_needs_to_mature_before_seeding", young_ok
		and int(same_slice.tree_growth[a_idx]) < TreeTypesScript.GROWTH_MATURE,
		"a_growth=%d b=%d" % [int(same_slice.tree_growth[a_idx]), int(same_slice.tree_id[b_idx])])

	# A living mature neighbour is the ONLY way a new tree is established, and
	# its identity is the seedling id of the slice that established it.
	var seeded: Object = _bare_chunk(Vector2i(4, 4))
	var cell_local := Vector2i(16, 16)
	var source := Vector2i(17, 16)
	_forest_cell(seeded, cell_local)
	_forest_cell(seeded, source)
	_place_tree(seeded, source, 111111, TreeTypesScript.GROWTH_MAX)
	var seeded_wx: int = ChunkCoordsScript.chunk_to_world_origin(Vector2i(4, 4)).x + cell_local.x
	var seeded_wy: int = ChunkCoordsScript.chunk_to_world_origin(Vector2i(4, 4)).y + cell_local.y
	var wanted_slice: int = _first_passing_slice(seeded_wx, seeded_wy, seed, 64)
	var wanted_time: float = float(wanted_slice + 1) * TreeTypesScript.ESTABLISHMENT_INTERVAL
	_check("establishment_slice_found", wanted_slice >= 0, "slice=%d" % wanted_slice)
	if wanted_slice >= 0:
		var step_result: Dictionary = TreeEcologyScript.catch_up(seeded, wanted_time)
		var new_id: int = int(seeded.tree_id[_cell_index(cell_local)])
		var expected_id: int = TreeTypesScript.seedling_id(seed, seeded_wx, seeded_wy, wanted_time)
		_check("seed_source_establishes_tree", int(step_result.get("established", 0)) > 0
			and new_id != TreeTypesScript.TREE_NONE,
			"established=%d id=%d" % [int(step_result.get("established", 0)), new_id])
		_check("new_tree_has_stable_identity", new_id == expected_id
			and TreeTypesScript.is_valid_id(new_id), "id=%d expected=%d" % [new_id, expected_id])
		_check("new_tree_differs_from_old_identity", new_id != int(felled.tree_id[ridge])
			and new_id != ridge_id, "new=%d old=%d" % [new_id, ridge_id])

	# --- Issue #34-A round 3: cross-chunk seed sources ----------------------
	# (31,y) -> (32,y): the eastern border of chunk (0,0) into chunk (1,0).
	var west: Object = _bare_chunk(Vector2i(0, 0))
	var east: Object = _bare_chunk(Vector2i(1, 0))
	_place_tree(west, Vector2i(31, 5), 610001, TreeTypesScript.GROWTH_MAX)
	_forest_cell(east, Vector2i(0, 5))
	var pair: Dictionary = {"0,0": west, "1,0": east}
	var east_step: Dictionary = TreeEcologyScript.catch_up(east,
		float(_first_passing_slice(32, 5, seed, 64) + 1) * TreeTypesScript.ESTABLISHMENT_INTERVAL,
		seed, _chunk_provider(pair))
	_check("east_border_seeded_from_west_chunk",
		int(east.tree_id[_cell_index(Vector2i(0, 5))]) != TreeTypesScript.TREE_NONE
		and int(east_step.get("unresolved", -1)) == 0,
		"id=%d unresolved=%d" % [int(east.tree_id[_cell_index(Vector2i(0, 5))]),
			int(east_step.get("unresolved", -1))])

	# (-1,y) -> (0,y): negative coordinates, same absolute world-space rule.
	var west_neg: Object = _bare_chunk(Vector2i(-1, 0))
	var east_neg: Object = _bare_chunk(Vector2i(0, 0))
	_place_tree(west_neg, Vector2i(31, 9), 610002, TreeTypesScript.GROWTH_MAX)
	_forest_cell(east_neg, Vector2i(0, 9))
	var pair_neg: Dictionary = {"-1,0": west_neg, "0,0": east_neg}
	var neg_step: Dictionary = TreeEcologyScript.catch_up(east_neg,
		float(_first_passing_slice(0, 9, seed, 64) + 1) * TreeTypesScript.ESTABLISHMENT_INTERVAL,
		seed, _chunk_provider(pair_neg))
	_check("negative_border_seeded_across_chunks",
		int(east_neg.tree_id[_cell_index(Vector2i(0, 9))]) != TreeTypesScript.TREE_NONE
		and int(neg_step.get("unresolved", -1)) == 0,
		"id=%d" % int(east_neg.tree_id[_cell_index(Vector2i(0, 9))]))

	# Vertical border: chunk (0,-1) local (5,31) -> chunk (0,0) local (5,0).
	var north: Object = _bare_chunk(Vector2i(0, -1))
	var south: Object = _bare_chunk(Vector2i(0, 0))
	_place_tree(north, Vector2i(5, 31), 610003, TreeTypesScript.GROWTH_MAX)
	_forest_cell(south, Vector2i(5, 0))
	var pair_v: Dictionary = {"0,-1": north, "0,0": south}
	var v_step: Dictionary = TreeEcologyScript.catch_up(south,
		float(_first_passing_slice(5, 0, seed, 64) + 1) * TreeTypesScript.ESTABLISHMENT_INTERVAL,
		seed, _chunk_provider(pair_v))
	_check("vertical_border_seeded_across_chunks",
		int(south.tree_id[_cell_index(Vector2i(5, 0))]) != TreeTypesScript.TREE_NONE
		and int(v_step.get("unresolved", -1)) == 0,
		"id=%d" % int(south.tree_id[_cell_index(Vector2i(5, 0))]))

	# Simulating the two sides in either order must land on the same world. The
	# provider is the time-aware view, so the second chunk never reads the first
	# one's already-advanced state.
	var order_ab: Array = _load_order_pair(["a", "b"], 240.0, seed)
	var order_ba: Array = _load_order_pair(["b", "a"], 240.0, seed)
	_check("chunk_load_order_independent", order_ab == order_ba,
		"ab=%s ba=%s" % [str(order_ab.slice(2, 4)), str(order_ba.slice(2, 4))])
	_check("load_order_fixture_really_established", int(order_ab[3]) > 1,
		"trees_b=%d" % int(order_ab[3]))

	# No mature neighbour, unsuitable ground and corruption all refuse to seed.
	# The target sits ON the west border of chunk (2,2) so the only legal source
	# is the immature tree across the chunk line in (1,2).
	var sterile: Object = _bare_chunk(Vector2i(2, 2))
	_forest_cell(sterile, Vector2i(0, 10))
	var immature_west: Object = _bare_chunk(Vector2i(1, 2))
	_place_tree(immature_west, Vector2i(31, 10), 610004, TreeTypesScript.GROWTH_MATURE - 1)
	TreeEcologyScript.catch_up(sterile, 400.0, seed,
		_chunk_provider({"1,2": immature_west, "2,2": sterile}))
	_check("immature_neighbour_cannot_seed",
		int(sterile.tree_id[_cell_index(Vector2i(0, 10))]) == TreeTypesScript.TREE_NONE, "no tree")

	var bare_target: Object = _bare_chunk(Vector2i(2, 3))
	_place_tree(bare_target, Vector2i(10, 10), 610005, TreeTypesScript.GROWTH_MAX)
	TreeEcologyScript.catch_up(bare_target, 400.0)
	_check("non_forest_target_cannot_be_seeded",
		TreeEcologyScript.count_trees(bare_target) == 1, "trees=%d" % TreeEcologyScript.count_trees(bare_target))

	var corrupt_target: Object = _bare_chunk(Vector2i(2, 4))
	_forest_cell(corrupt_target, Vector2i(10, 10))
	_place_tree(corrupt_target, Vector2i(11, 10), 610006, TreeTypesScript.GROWTH_MAX)
	PlantEcologyScript.apply_corruption(corrupt_target, Vector2i(10, 10), 0)
	TreeEcologyScript.catch_up(corrupt_target, 400.0)
	_check("corrupted_target_cannot_be_seeded",
		int(corrupt_target.tree_id[_cell_index(Vector2i(10, 10))]) == TreeTypesScript.TREE_NONE, "no tree")

	var corrupt_source: Object = _bare_chunk(Vector2i(2, 5))
	_forest_cell(corrupt_source, Vector2i(10, 10))
	_place_tree(corrupt_source, Vector2i(11, 10), 610007, TreeTypesScript.GROWTH_MAX)
	corrupt_source.corruption[_cell_index(Vector2i(11, 10))] = 1
	TreeEcologyScript.catch_up(corrupt_source, 400.0)
	_check("corrupted_source_cannot_seed",
		int(corrupt_source.tree_id[_cell_index(Vector2i(10, 10))]) == TreeTypesScript.TREE_NONE, "no tree")

	# "Unloaded" must never be read as "empty": an unavailable neighbour leaves
	# the cell alone and is reported, instead of silently forbidding the tree.
	var unknown_target: Object = _bare_chunk(Vector2i(0, 0))
	_forest_cell(unknown_target, Vector2i(0, 5))
	var unknown_step: Dictionary = TreeEcologyScript.catch_up(unknown_target, 400.0, seed,
		_chunk_provider({}))
	_check("unavailable_neighbour_is_not_empty",
		int(unknown_step.get("unresolved", 0)) > 0
		and int(unknown_target.tree_id[_cell_index(Vector2i(0, 5))]) == TreeTypesScript.TREE_NONE,
		"unresolved=%d" % int(unknown_step.get("unresolved", 0)))

	# Atomics: a rejected wood write must leave the tree untouched.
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
	var west_own: Object = ChunkGeneratorScript.generate(Vector2i(0, 0), seed)
	var east_own: Object = ChunkGeneratorScript.generate(Vector2i(1, 0), seed)
	west_own.tree_id[_cell_index(Vector2i(31, 5))] = 424242
	west_own.tree_growth[_cell_index(Vector2i(31, 5))] = 90
	west_own.tree_roots[_cell_index(Vector2i(31, 5))] = 1
	var east_attempt: Dictionary = TreeEcologyScript.prepare_chop(east_own, Vector2i(0, 5))
	_check("cross_chunk_chunk_authority", not bool(east_attempt.get("ok", false))
		and int(west_own.tree_id[_cell_index(Vector2i(31, 5))]) == 424242,
		str(east_attempt.get("reason", "")))

	# Save channels: sparse ecology + full record + legacy payload.
	var saved_eco: Dictionary = atomic.serialize_ecology()
	var restored: Object = ChunkDataScript.new(Vector2i(0, 0))
	_check("ecology_payload_has_trees", saved_eco.has("trees") and saved_eco.has("tree_version")
		and saved_eco.has("tree_cursor"),
		"version=%s" % str(saved_eco.get("tree_version", -1)))
	_check("sparse_roundtrip", restored.call("deserialize_ecology", saved_eco, false)
		and TreeEcologyScript.signature(restored) == TreeEcologyScript.signature(atomic),
		"signature restored")
	var full: Dictionary = atomic.serialize()
	var full_restored: Object = ChunkDataScript.new()
	_check("full_record_roundtrip", full_restored.call("deserialize", full, true, true, false)
		and TreeEcologyScript.signature(full_restored) == TreeEcologyScript.signature(atomic)
		and _wood_at(full_restored, alocal) == wood, "tree + cursor + wood survived")
	var legacy: Dictionary = {"version": 1, "plants": [], "corrupted": [], "next_slice": -1.0}
	var legacy_chunk: Object = ChunkDataScript.new(Vector2i(0, 0))
	_check("legacy_payload_starts_without_trees", legacy_chunk.call("deserialize_ecology", legacy, true)
		and TreeEcologyScript.count_trees(legacy_chunk) == 0
		and float(legacy_chunk.tree_next_slice) < 0.0, "rebuild by WorldSave")

	# Chunk-level schema strictness, before the full WorldSave negative suite.
	var missing_trees: Dictionary = saved_eco.duplicate()
	missing_trees.erase("trees")
	_check("chunk_current_root_requires_trees", not restored.call(
		"deserialize_ecology", missing_trees, false), "tree_version only")
	var missing_version: Dictionary = saved_eco.duplicate()
	missing_version.erase("tree_version")
	_check("chunk_current_root_requires_tree_version", not restored.call(
		"deserialize_ecology", missing_version, false), "trees only")
	var missing_cursor: Dictionary = saved_eco.duplicate()
	missing_cursor.erase("tree_cursor")
	_check("chunk_current_root_requires_cursor", not restored.call(
		"deserialize_ecology", missing_cursor, false), "v2 without tree_cursor")
	var wrong_version: Dictionary = saved_eco.duplicate()
	wrong_version["tree_version"] = 999
	_check("chunk_tree_version_mismatch_rejected", not restored.call(
		"deserialize_ecology", wrong_version, false), "version=999")
	var legacy_with_tree: Dictionary = legacy.duplicate()
	legacy_with_tree["trees"] = []
	_check("legacy_chunk_with_tree_fields_rejected", not restored.call(
		"deserialize_ecology", legacy_with_tree, true), "pre-tree + trees")
	var v1_payload: Dictionary = saved_eco.duplicate()
	v1_payload["tree_version"] = TreeTypesScript.LEGACY_SCHEMA_VERSION
	v1_payload.erase("tree_cursor")
	var v1_chunk: Object = ChunkDataScript.new(Vector2i(0, 0))
	_check("v1_payload_migrates_with_save_time",
		bool(v1_chunk.call("deserialize_ecology", v1_payload, false, 300.0, TreeTypesScript.LEGACY_SCHEMA_VERSION))
		and absf(float(v1_chunk.tree_next_slice) - 300.0) < 0.001
		and TreeEcologyScript.count_trees(v1_chunk) == TreeEcologyScript.count_trees(atomic),
		"cursor=%.1f" % float(v1_chunk.tree_next_slice))
	var v1_with_cursor: Dictionary = v1_payload.duplicate()
	v1_with_cursor["tree_cursor"] = 40.0
	_check("v1_payload_with_cursor_rejected", not restored.call(
		"deserialize_ecology", v1_with_cursor, false), "v1 + tree_cursor")
	var mismatched: Dictionary = saved_eco.duplicate()
	_check("chunk_version_must_match_root", not restored.call(
		"deserialize_ecology", mismatched, false, 0.0, TreeTypesScript.LEGACY_SCHEMA_VERSION),
		"root=1 chunk=2")

	# --- Issue #34-A round 4: fast-forward must respect neighbour maturity ----
	# A chunk whose own cells hold no tree used to skip every remaining slice in
	# one jump, because the only maturity clock it consulted was its own. Since a
	# tree across the border is now a legal source, that jump could land after the
	# neighbour matured and drop every establishment roll in between.
	var nb_jumped: Object = _bare_chunk(Vector2i(0, 0))
	_forest_cell(nb_jumped, Vector2i(31, 5))
	var nb_source: Object = _bare_chunk(Vector2i(1, 0))
	# A seedling needs (70-5)/0.6 = 108 s to mature, so it is still immature for
	# slices 0..4 (t=20..100) and becomes a source at slice 5 (t=120). That gap
	# is what a fast-forward must not skip: with only this chunk's own clock
	# consulted, the jump goes straight to 400 and every roll from 120 to 400 is
	# lost.
	_place_tree(nb_source, Vector2i(0, 5), 640001, TreeTypesScript.GROWTH_SEEDLING)
	var nb_pair: Dictionary = {"0,0": nb_jumped, "1,0": nb_source}
	var nb_jump_step: Dictionary = TreeEcologyScript.catch_up(nb_jumped, 400.0, seed,
		_timed_provider(nb_pair))
	var nb_stepped: Object = _bare_chunk(Vector2i(0, 0))
	_forest_cell(nb_stepped, Vector2i(31, 5))
	var nb_time: float = TreeTypesScript.ESTABLISHMENT_INTERVAL
	while nb_time <= 400.0 + 0.001:
		TreeEcologyScript.catch_up(nb_stepped, nb_time, seed, _timed_provider(nb_pair))
		nb_time += TreeTypesScript.ESTABLISHMENT_INTERVAL
	_check("neighbour_maturity_is_not_fast_forwarded",
		TreeEcologyScript.signature(nb_jumped) == TreeEcologyScript.signature(nb_stepped),
		"jump_slices=%d trees=%d steps_trees=%d" % [int(nb_jump_step.get("slices", 0)),
			TreeEcologyScript.count_trees(nb_jumped), TreeEcologyScript.count_trees(nb_stepped)])
	_check("neighbour_maturity_replay_established_a_tree",
		TreeEcologyScript.count_trees(nb_jumped) > 0,
		"trees=%d slices=%d" % [TreeEcologyScript.count_trees(nb_jumped),
			int(nb_jump_step.get("slices", 0))])
	# A neighbour that is permanently unavailable must forbid the jump outright:
	# the chunk cannot know whether that tree would have matured in between.
	var nb_blind: Object = _bare_chunk(Vector2i(0, 0))
	_forest_cell(nb_blind, Vector2i(31, 5))
	var nb_blind_step: Dictionary = TreeEcologyScript.catch_up(nb_blind, 400.0, seed,
		_chunk_provider({}))
	_check("unavailable_neighbour_forbids_the_jump",
		int(nb_blind_step.get("slices", 0)) >= 20,
		"slices=%d unresolved=%d" % [int(nb_blind_step.get("slices", 0)),
			int(nb_blind_step.get("unresolved", 0))])

	# --- Issue #34-A round 4: growth precedes dispersal within one slice ------
	# Two live chunks share a lockstep view. The east border of chunk a can only
	# be seeded by chunk b's west border tree, which matures exactly when the
	# first slice ends. Growing each shadow just before dispersing it made this
	# depend on the sorted key order: "a" runs first and asked "b", which still
	# described the previous slice.
	var ord_y: int = -1
	for y in 32:
		if _first_passing_slice(8 * ChunkCoordsScript.CHUNK_SIZE + 31, y, seed, 1) == 0:
			ord_y = y
			break
	_check("same_slice_fixture_found", ord_y >= 0, "y=%d" % ord_y)
	if ord_y >= 0:
		var ord_a: Object = _bare_chunk(Vector2i(8, 0))
		var ord_b: Object = _bare_chunk(Vector2i(9, 0))
		_forest_cell(ord_a, Vector2i(31, ord_y))
		_forest_cell(ord_b, Vector2i(0, ord_y))
		_place_tree(ord_b, Vector2i(0, ord_y), 640010, TreeTypesScript.GROWTH_MATURE - 6)
		var ord_view: Object = TreeHistoryViewScript.new(seed)
		ord_view.call("add_chunk", ord_a)
		ord_view.call("add_chunk", ord_b)
		ord_view.call("begin_tick", 8)
		ord_view.call("advance_to", TreeTypesScript.ESTABLISHMENT_INTERVAL, 8)
		var ord_shadow_a: Object = ord_view.call("snapshot", Vector2i(8, 0))
		_check("same_slice_growth_precedes_dispersal",
			ord_shadow_a != null and int(ord_shadow_a.tree_id[_cell_index(
				Vector2i(31, ord_y))]) != TreeTypesScript.TREE_NONE,
			"seedling=%d" % (0 if ord_shadow_a == null else
				int(ord_shadow_a.tree_id[_cell_index(Vector2i(31, ord_y))])))

		# Control: 13 units short is still immature when the slice ends
		# (57 + 20*0.6 = 69 < 70), so the same cell must stay empty. Without this
		# pair the check above would also pass for "any neighbour tree counts".
		var ord_a2: Object = _bare_chunk(Vector2i(8, 0))
		var ord_b2: Object = _bare_chunk(Vector2i(9, 0))
		_forest_cell(ord_a2, Vector2i(31, ord_y))
		_forest_cell(ord_b2, Vector2i(0, ord_y))
		_place_tree(ord_b2, Vector2i(0, ord_y), 640011, TreeTypesScript.GROWTH_MATURE - 13)
		var ord_view2: Object = TreeHistoryViewScript.new(seed)
		ord_view2.call("add_chunk", ord_a2)
		ord_view2.call("add_chunk", ord_b2)
		ord_view2.call("begin_tick", 8)
		ord_view2.call("advance_to", TreeTypesScript.ESTABLISHMENT_INTERVAL, 8)
		var ord_shadow_a2: Object = ord_view2.call("snapshot", Vector2i(8, 0))
		_check("immature_neighbour_at_slice_end_still_blocks",
			ord_shadow_a2 != null and int(ord_shadow_a2.tree_id[_cell_index(
				Vector2i(31, ord_y))]) == TreeTypesScript.TREE_NONE,
			"growth=%d" % (0 if ord_shadow_a2 == null else
				int(ord_shadow_a2.tree_growth[_cell_index(Vector2i(0, ord_y))])))

	# --- Issue #34-A round 4: the v2 cursor is validated, not just present ----
	# A cursor that is off the slice grid would shift every following slice's
	# salt, and a cursor ahead of the save time claims history that never
	# happened. Both are broken files, not "a chunk with an exotic clock".
	var cursor_off_grid: Dictionary = saved_eco.duplicate()
	cursor_off_grid["tree_cursor"] = 37.0
	_check("tree_cursor_off_slice_boundary_rejected", not restored.call(
		"deserialize_ecology", cursor_off_grid, false, 100.0), "cursor=37")
	var cursor_ahead: Dictionary = saved_eco.duplicate()
	cursor_ahead["tree_cursor"] = 400.0
	_check("tree_cursor_ahead_of_save_time_rejected", not restored.call(
		"deserialize_ecology", cursor_ahead, false, 100.0), "cursor=400 save=100")
	var cursor_fraction: Dictionary = saved_eco.duplicate()
	cursor_fraction["tree_cursor"] = -0.5
	_check("tree_cursor_negative_fraction_rejected", not restored.call(
		"deserialize_ecology", cursor_fraction, false, 100.0), "cursor=-0.5")
	var cursor_valid: Dictionary = saved_eco.duplicate()
	cursor_valid["tree_cursor"] = 40.0
	var cursor_ok_chunk: Object = ChunkDataScript.new(Vector2i(0, 0))
	_check("tree_cursor_on_boundary_accepted",
		bool(cursor_ok_chunk.call("deserialize_ecology", cursor_valid, false, 100.0))
		and absf(float(cursor_ok_chunk.tree_next_slice) - 40.0) < 0.001,
		"cursor=%.1f" % float(cursor_ok_chunk.tree_next_slice))
	# -1 stays legal: it is the documented "never simulated" baseline state of a
	# chunk that has just been generated and saved before any catch-up ran.
	var cursor_origin: Dictionary = saved_eco.duplicate()
	cursor_origin["tree_cursor"] = -1.0
	var cursor_origin_chunk: Object = ChunkDataScript.new(Vector2i(0, 0))
	_check("tree_cursor_origin_sentinel_accepted",
		bool(cursor_origin_chunk.call("deserialize_ecology", cursor_origin, false, 100.0))
		and float(cursor_origin_chunk.tree_next_slice) < 0.0,
		"cursor=%.1f" % float(cursor_origin_chunk.tree_next_slice))

	# --- Issue #34-A round 4: the signature covers the growth clock -----------
	# Same ids, same growth bytes, same roots, same cursor, different
	# `tree_updated`: the next slice divides elapsed time differently, so the
	# forests diverge. Without the clock in the hash the signature would call
	# them identical.
	var sig_cell := Vector2i(5, 5)
	var sig_a: Object = _bare_chunk(Vector2i(0, 0))
	var sig_b: Object = _bare_chunk(Vector2i(0, 0))
	_forest_cell(sig_a, sig_cell)
	_forest_cell(sig_b, sig_cell)
	_place_tree(sig_a, sig_cell, 640020, 50)
	_place_tree(sig_b, sig_cell, 640020, 50)
	sig_b.tree_updated[_cell_index(sig_cell)] = 30.0
	_check("signature_fixture_differs_only_by_the_clock",
		sig_a.tree_id == sig_b.tree_id and sig_a.tree_growth == sig_b.tree_growth
		and sig_a.tree_roots == sig_b.tree_roots
		and absf(float(sig_a.tree_next_slice) - float(sig_b.tree_next_slice)) < 0.001,
		"ids/growth/roots/cursor equal")
	_check("signature_tracks_growth_clock",
		TreeEcologyScript.signature(sig_a) != TreeEcologyScript.signature(sig_b),
		"a=%s b=%s" % [TreeEcologyScript.signature(sig_a).substr(0, 8),
			TreeEcologyScript.signature(sig_b).substr(0, 8)])
	# And the clock really changes the outcome: the same wall time gives the
	# older-clock chunk more growth.
	TreeEcologyScript.grow_to(sig_a, 40.0)
	TreeEcologyScript.grow_to(sig_b, 40.0)
	_check("growth_clock_changes_the_outcome",
		int(sig_a.tree_growth[_cell_index(sig_cell)]) \
			> int(sig_b.tree_growth[_cell_index(sig_cell)]),
		"a=%d b=%d" % [int(sig_a.tree_growth[_cell_index(sig_cell)]),
			int(sig_b.tree_growth[_cell_index(sig_cell)])])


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

	# --- real streamer: replay must be independent of how time arrived ------
	# Same world, same camera, same seed. Run A walks the clock in 20 s steps;
	# run B jumps straight to the same world time and drains the backlog. The
	# tree layer of the observed chunk must be byte-identical, and the replay
	# clock must end on the requested boundary with nothing left unknown.
	var stepped_run: Dictionary = await _replay_run(200.0, 10)
	var jumped_run: Dictionary = await _replay_run(200.0, 1)
	_check("streamer_step_and_jump_agree", stepped_run.get("signature", "-") == jumped_run.get("signature", "?"),
		"step=%s jump=%s" % [str(stepped_run.get("signature", "-")).substr(0, 12),
			str(jumped_run.get("signature", "?")).substr(0, 12)])
	var ring: Dictionary = stepped_run.get("ring", {})
	_check("streamer_loaded_ring_agrees", ring.size() == 49 and ring == jumped_run.get("ring", {})
		and stepped_run.get("backlog", -1) == 0 and jumped_run.get("backlog", -1) == 0,
		"chunks=%d backlog=%d/%d" % [ring.size(), stepped_run.get("backlog", -1), jumped_run.get("backlog", -1)])
	_check("streamer_cursor_follows_world_time",
		absf(float(stepped_run.get("cursor", -1.0)) - 200.0) < 0.001
		and absf(float(jumped_run.get("cursor", -1.0)) - 200.0) < 0.001,
		"step=%.1f jump=%.1f" % [float(stepped_run.get("cursor", -1.0)),
			float(jumped_run.get("cursor", -1.0))])
	_check("streamer_replay_never_guessed_a_neighbour",
		int(stepped_run.get("unresolved", -1)) == 0 and int(jumped_run.get("unresolved", -1)) == 0,
		"step=%d jump=%d" % [int(stepped_run.get("unresolved", -1)),
			int(jumped_run.get("unresolved", -1))])

	# A paused world must not advance the clock or a single dispersal slice.
	var pause_chunk: Object = _controller.call("chunk_data", Vector2i(1, 0))
	var pause_cursor: float = float(pause_chunk.tree_next_slice) if pause_chunk != null else -2.0
	var pause_time: float = float(_controller.call("simulation_time"))
	_controller.call("set_simulation_paused", true)
	await _wait_frames(60)
	var paused_time: float = float(_controller.call("simulation_time"))
	var paused_cursor: float = float(pause_chunk.tree_next_slice) if pause_chunk != null else -2.0
	_controller.call("set_simulation_paused", false)
	_check("paused_world_does_not_advance_tree_slices",
		pause_chunk != null and absf(paused_time - pause_time) < 0.0001
		and absf(paused_cursor - pause_cursor) < 0.0001,
		"clock=%.3f->%.3f cursor=%.1f->%.1f" % [pause_time, paused_time, pause_cursor, paused_cursor])


## Rebuild a fresh world, wait for it, then advance `target_time` in `steps`
## equal chunks. Returns the tree signature/cursor of chunk (1,0) plus the number
## of neighbour queries the replay could not answer.
func _replay_run(target_time: float, steps: int) -> Dictionary:
	_controller.call("start_new_world", SLOT_REPLAY)
	# Chunk loading takes a variable number of real frames. Pin the setup
	# time, then start both runs between growth ticks, as in a live game.
	_controller.call("set_simulation_paused", true)
	var ready: bool = await _wait_until(func() -> bool: return _queue_empty(), 900)
	if not ready:
		return {"signature": "-", "cursor": -1.0, "unresolved": -1}
	_controller.call("debug_move_camera", Vector2(528.0, 88.0))
	var resident: bool = await _wait_until(_replay_ring_ready, 900)
	if not resident:
		return {"signature": "-", "cursor": -1.0, "unresolved": -1}
	_controller.call("set_simulation_paused", false)
	_controller.call("debug_advance_ecology", 2.4, true)
	var step: float = target_time / float(maxi(1, steps))
	for i in steps:
		_controller.call("debug_advance_ecology", step, true)
	# The shipped loop is bounded per tick; drain whatever a single jump could
	# not finish so the comparison is about the final state, not the budget.
	var drained: Dictionary = _controller.call("debug_tree_drain", 0.0)
	var data: Object = _controller.call("chunk_data", Vector2i(1, 0))
	if data == null:
		return {"signature": "-", "cursor": -1.0, "unresolved": -1}
	var ring := {}
	for y in range(-3, 4):
		for x in range(-2, 5):
			var coord := Vector2i(x, y)
			var resident_data: Object = _controller.call("chunk_data", coord)
			if resident_data != null:
				ring[coord] = TreeEcologyScript.signature(resident_data)
	var report: Dictionary = _controller.call("ecology_report")
	return {
		"signature": TreeEcologyScript.signature(data),
		"ring": ring,
		"cursor": float(data.tree_next_slice),
		"unresolved": int(report.get("tree_unresolved_total", -1)),
		"backlog": int(drained.get("backlog", -1)),
	}


func _replay_ring_ready() -> bool:
	for y in range(-3, 4):
		for x in range(-2, 5):
			if not _controller.call("chunk_active", Vector2i(x, y)):
				return false
	return true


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
	# Give the chunk a real dispersal history before saving, so the persisted
	# cursor is a meaningful boundary rather than the "never simulated" -1.
	_controller.call("debug_advance_ecology", 200.0, true)
	var drained: Dictionary = _controller.call("debug_tree_drain", 0.0)
	_check("write_tree_replay_drained", int(drained.get("backlog", -1)) == 0,
		"backlog=%d" % int(drained.get("backlog", -1)))
	var planted: bool = bool(_controller.call("debug_set_tree", TARGET_TREE, 987654, 100))
	await _wait_frames(20)
	var result: Dictionary = _controller.call("chop_tree", TARGET_TREE)
	_check("write_chop_ok", planted and bool(result.get("ok", false)), str(result.get("reason", "")))
	var owner: Object = _controller.call("chunk_data", Vector2i(1, 0))
	var cursor_at_save: float = float(owner.tree_next_slice) if owner != null else -2.0
	var saved: bool = bool(_controller.call("save_slot", SLOT))
	_check("write_save_ok", saved, str(_controller.call("last_save_error")))
	var expected: Dictionary = {
		"slot": SLOT,
		"tile": [TARGET_TREE.x, TARGET_TREE.y],
		"tree_id": TreeTypesScript.TREE_NONE,
		"wood": 5,
		"world_time": _controller.call("simulation_time"),
		"tree_cursor": cursor_at_save,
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
	var cursor_in_file: float = _saved_tree_cursor(root, Vector2i(1, 0))
	var cursor_expected: float = float(expected.get("tree_cursor", -2.0))
	_check("saved_chunk_carries_disperal_cursor",
		cursor_in_file >= 0.0 and cursor_expected >= 0.0
		and absf(cursor_in_file - cursor_expected) < 0.001,
		"file=%.1f written=%.1f" % [cursor_in_file, cursor_expected])
	var reloaded_cursor: float = -2.0
	var reloaded_chunk: Object = _controller.call("chunk_data", Vector2i(1, 0))
	if reloaded_chunk != null:
		reloaded_cursor = float(reloaded_chunk.tree_next_slice)
	_check("restart_resumes_cursor_at_or_after_saved_slice",
		reloaded_cursor >= cursor_expected - 0.001
		and absf(reloaded_cursor - TreeTypesScript.slice_boundary(reloaded_cursor)) < 0.001,
		"reloaded=%.1f saved=%.1f" % [reloaded_cursor, cursor_expected])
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
	# Keep the untouched current-format file: the tree sub-schema v1 migration
	# below downgrades THIS save instead of writing a second one.
	var current_root: Dictionary = root.duplicate(true)
	for row in (chunks_v as Array):
		var eco: Variant = (row as Dictionary).get("ecology", null)
		if eco is Dictionary and (eco as Dictionary).has("trees"):
			strippable = true
			(eco as Dictionary).erase("trees")
			(eco as Dictionary).erase("tree_version")
			(eco as Dictionary).erase("tree_cursor")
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

	# --- tree sub-schema v1 -> v2 migration --------------------------------
	# A save written before the dispersal cursor existed: root says 1, every
	# chunk says 1, `trees` is present, `tree_cursor` is absent. The rule is
	# explicit -- keep the saved trees, restart the replay at the file's own
	# world time -- and the file must never be read as "a brand new forest".
	var v1_root: Dictionary = current_root.duplicate(true)
	v1_root["tree_version"] = TreeTypesScript.LEGACY_SCHEMA_VERSION
	# A save taken at a later moment, so the migration rule ("restart the replay
	# at the file's own world time") is observable instead of collapsing to 0.
	v1_root["world_time"] = 600.0
	var downgraded: int = 0
	for row in (v1_root.get("modified_chunks", []) as Array):
		var eco_v: Variant = (row as Dictionary).get("ecology", null)
		if not (eco_v is Dictionary):
			continue
		var eco: Dictionary = eco_v as Dictionary
		if not eco.has("trees"):
			continue
		eco["tree_version"] = TreeTypesScript.LEGACY_SCHEMA_VERSION
		eco.erase("tree_cursor")
		downgraded += 1
	_check("v1_migration_fixture_written", downgraded > 0
		and _write_slot_json(SLOT_V1, v1_root), "chunks=%d" % downgraded)
	var ws_v1: Object = WorldSaveScript.new(SLOT_V1)
	var loaded_v1: Dictionary = ws_v1.call("load_world")
	_check("v1_migration_load_ok", bool(loaded_v1.get("ok", false)),
		str(loaded_v1.get("error", "")))
	if bool(loaded_v1.get("ok", false)):
		var saved_time: float = float(v1_root.get("world_time", 0.0))
		var expected_cursor: float = TreeTypesScript.slice_boundary(saved_time)
		var v1_key: String = "-"
		var v1_chunk: Object = null
		for key_v in ws_v1.call("modified_keys"):
			var candidate: Object = ws_v1.call("load_modified_chunk", str(key_v))
			if candidate != null and TreeEcologyScript.count_trees(candidate) > 0:
				v1_chunk = candidate
				v1_key = str(key_v)
				break
		_check("v1_migration_keeps_saved_trees", v1_chunk != null, "key=%s" % v1_key)
		if v1_chunk != null:
			var expected_trees: int = -1
			for row in (v1_root.get("modified_chunks", []) as Array):
				var entry: Dictionary = row as Dictionary
				var coords: Array = entry.get("coord", []) as Array
				if coords.size() != 2:
					continue
				if int(coords[0]) != (v1_chunk.coord as Vector2i).x \
						or int(coords[1]) != (v1_chunk.coord as Vector2i).y:
					continue
				var eco_v: Variant = entry.get("ecology", null)
				if eco_v is Dictionary:
					expected_trees = ((eco_v as Dictionary).get("trees", []) as Array).size()
			_check("v1_migration_adopts_exactly_the_saved_trees",
				expected_trees >= 0 and TreeEcologyScript.count_trees(v1_chunk) == expected_trees,
				"saved=%d adopted=%d" % [expected_trees, TreeEcologyScript.count_trees(v1_chunk)])
			_check("v1_migration_cursor_from_save_time",
				absf(float(v1_chunk.tree_next_slice) - expected_cursor) < 0.001,
				"cursor=%.1f expected=%.1f" % [float(v1_chunk.tree_next_slice), expected_cursor])
			_check("v1_migration_marks_chunk_for_upgrade", bool(v1_chunk.ecology_dirty), "dirty=true")
			_check("v1_migration_no_tree_on_blocked_cells", _no_tree_on_blocked(v1_chunk),
				"corrupted/non-forest empty")
		_check("v1_migration_reports_current_schema",
			int(loaded_v1.get("tree_version", -1)) == TreeTypesScript.SCHEMA_VERSION
			and int(loaded_v1.get("tree_version_saved", -1)) == TreeTypesScript.LEGACY_SCHEMA_VERSION,
			"saved=%s current=%s" % [str(loaded_v1.get("tree_version_saved", "?")),
				str(loaded_v1.get("tree_version", "?"))])


## True when no corrupted cell and no non-forest cell carries a tree or any
## residual growth state.
func _no_tree_on_blocked(data: Object) -> bool:
	for i in TreeEcologyScript.CELL_COUNT:
		var blocked: bool = int(data.corruption[i]) != 0 \
			or int(data.tiles[i]) != TreeTypesScript.TERRAIN_FOREST
		if blocked and (int(data.tree_id[i]) != TreeTypesScript.TREE_NONE
				or int(data.tree_growth[i]) != 0 or int(data.tree_roots[i]) != 0
				or float(data.tree_updated[i]) != 0.0):
			return false
	return true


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
	_negative_schema("missing_cursor", base, "missing_cursor")
	_negative_schema("chunk_version_mismatch", base, "chunk_version_mismatch")
	_negative_schema("legacy_root_with_trees", base, "legacy_root_with_trees")
	_negative_schema("root_version_mismatch", base, "root_version_mismatch")
	_negative_schema("tree_without_ecology_marker", base, "tree_without_ecology_marker")
	_negative_schema("v1_root_with_v2_chunks", base, "v1_root_with_v2_chunks")
	_negative_schema("v1_chunk_with_cursor", base, "v1_chunk_with_cursor")
	_negative_schema("v1_chunk_missing_trees", base, "v1_chunk_missing_trees")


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
		"missing_cursor":
			# Current format with a forest but no clock: must be refused, never
			# read as "a chunk that was never simulated".
			eco.erase("tree_cursor")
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
		# Root declares v1 (no cursor) while the chunks still carry the current
		# format. Silently reinterpreting either side would change the replay.
		"v1_root_with_v2_chunks":
			payload["tree_version"] = TreeTypesScript.LEGACY_SCHEMA_VERSION
		"v1_chunk_with_cursor":
			payload["tree_version"] = TreeTypesScript.LEGACY_SCHEMA_VERSION
			for row in chunks:
				var c: Dictionary = (row as Dictionary).get("ecology", {}) as Dictionary
				c["tree_version"] = TreeTypesScript.LEGACY_SCHEMA_VERSION
				c["tree_cursor"] = 40.0
		"v1_chunk_missing_trees":
			payload["tree_version"] = TreeTypesScript.LEGACY_SCHEMA_VERSION
			for row in chunks:
				var c2: Dictionary = (row as Dictionary).get("ecology", {}) as Dictionary
				c2["tree_version"] = TreeTypesScript.LEGACY_SCHEMA_VERSION
				c2.erase("tree_cursor")
				c2.erase("trees")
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

## Persisted dispersal cursor of one chunk record, read straight out of the
## save file. Returns -1 when the record (or its cursor) is missing, so the
## caller can tell "absent" from a legal 0.0.
func _saved_tree_cursor(root: Dictionary, coord: Vector2i) -> float:
	for row in (root.get("modified_chunks", []) as Array):
		var entry: Dictionary = row as Dictionary
		var coords: Array = entry.get("coord", []) as Array
		if coords.size() != 2 or int(coords[0]) != coord.x or int(coords[1]) != coord.y:
			continue
		var eco: Variant = entry.get("ecology", null)
		if not (eco is Dictionary):
			return -1.0
		if not (eco as Dictionary).has("tree_cursor"):
			return -1.0
		return float((eco as Dictionary).get("tree_cursor"))
	return -1.0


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


## Render the actual tile layer and shader on a transparent, isolated viewport.
## No screenshots of private game assets are uploaded by the public runner.
func _growth_view_checks() -> void:
	if DisplayServer.get_name() == "headless":
		_check("growth_view_requires_renderer", false)
		return
	for painted in [false, true]:
		var tag: String = "painted" if painted else "fallback"
		var viewport := SubViewport.new()
		viewport.size = Vector2i(112, 48)
		viewport.transparent_bg = true
		viewport.world_2d = World2D.new()
		viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		add_child(viewport)
		var trees := TreeViewScript.new()
		trees.painted_trees = painted
		viewport.add_child(trees)
		var fog := ExplorationStateScript.new()
		trees.set_fog_state(fog)
		var data: Object = _bare_chunk(Vector2i.ZERO)
		var tiles: Array[Vector2i] = [Vector2i(1, 1), Vector2i(3, 1), Vector2i(5, 1)]
		var growths: Array[int] = [5, 40, 100]
		for i in tiles.size():
			_forest_cell(data, tiles[i])
			_place_tree(data, tiles[i], 1000 + i, growths[i])
			fog.mark_visible(tiles[i], TreeTypesScript.TERRAIN_FOREST)
		trees.apply_chunk(data)
		_check(tag + "_three_atlas_stages", trees.rendered_tree_kind(tiles[0]) == TreeViewScript.KIND_SEEDLING
			and trees.rendered_tree_kind(tiles[1]) == TreeViewScript.KIND_YOUNG
			and trees.rendered_tree_kind(tiles[2]) == TreeViewScript.KIND_MATURE)
		await _wait_frames(4)
		await RenderingServer.frame_post_draw
		var img: Image = viewport.get_texture().get_image()
		var pixels: Array[int] = []
		for tile in tiles:
			pixels.append(_tree_alpha_pixels(img, tile))
		_check(tag + "_three_distinct_silhouettes", pixels[0] > 0
			and pixels[0] < pixels[1] and pixels[1] < pixels[2], str(pixels))
		var before: int = trees.ops_since_start()["set"]
		var step: Dictionary = TreeEcologyScript.grow_to(data, 120.0)
		_check(tag + "_stage_crossings_reported", int(step.get("stage_changes", 0)) == 2, str(step))
		trees.apply_chunk(data)
		_check(tag + "_growth_repaints_only_changed_cells", trees.rendered_tree_kind(tiles[0]) == TreeViewScript.KIND_MATURE
			and trees.rendered_tree_kind(tiles[1]) == TreeViewScript.KIND_MATURE
			and int(trees.ops_since_start()["set"]) - before == 2)
		await _wait_frames(4)
		await RenderingServer.frame_post_draw
		var grown_img: Image = viewport.get_texture().get_image()
		_check(tag + "_seedling_becomes_larger", _tree_alpha_pixels(grown_img, tiles[0]) > pixels[0])
		fog.clear_visible()
		trees.refresh_tiles(tiles)
		_check(tag + "_fog_hides_all_stages", trees.rendered_tree_kind(tiles[0]) == -1
			and trees.rendered_tree_kind(tiles[1]) == -1 and trees.rendered_tree_kind(tiles[2]) == -1)
		viewport.queue_free()
		await _wait_frames(2)


func _tree_alpha_pixels(img: Image, tile: Vector2i) -> int:
	var count: int = 0
	var origin := tile * 16
	for y in range(origin.y, origin.y + 16):
		for x in range(origin.x, origin.x + 16):
			if img.get_pixel(x, y).a > 0.35:
				count += 1
	return count
