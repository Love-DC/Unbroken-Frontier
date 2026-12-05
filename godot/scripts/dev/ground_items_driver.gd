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
const TRUE_V1_SLOT: String = "issue28_v1_true"
const TRUE_V1_WORLD_TIME: float = 12.0
const TRUE_V1_ORIGIN := Vector2i(-1, 0)
const TRUE_V1_EDIT_LOCAL := Vector2i(7, 9)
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


func _rows_for(data: Object, local: Vector2i, item_type_id: String) -> Array:
	var idx: int = local.y * ChunkCoordsScript.CHUNK_SIZE + local.x
	var out: Array = []
	for row in _stack_rows(data):
		var s: Dictionary = row as Dictionary
		if int(s.get("cell_index", -1)) == idx and str(s.get("item_type_id", "")) == item_type_id:
			out.append(s)
	return out


func _rows_total(rows: Array) -> int:
	var total: int = 0
	for row in rows:
		total += int((row as Dictionary).get("count", 0))
	return total


## Canonical saved layout: every stack except the last is exactly full.
func _canonical_rows(rows: Array) -> bool:
	for i in rows.size():
		var count: int = int((rows[i] as Dictionary).get("count", 0))
		if count < 1 or count > ItemTypesScript.MAX_STACK_COUNT:
			return false
		if i < rows.size() - 1 and count != ItemTypesScript.MAX_STACK_COUNT:
			return false
	return true


func _row_ids(rows: Array) -> Array[String]:
	var out: Array[String] = []
	for row in rows:
		out.append(str((row as Dictionary).get("stack_id", "")))
	return out


func _same_ids(a: Array, b: Array) -> bool:
	var left: Dictionary = {}
	for id in a:
		left[str(id)] = true
	var right: Dictionary = {}
	for id in b:
		var key: String = str(id)
		if not left.has(key) or right.has(key):
			return false
		right[key] = true
	return left.size() == right.size()


func _ids_well_formed(rows: Array, coord: Vector2i, local: Vector2i, item_type_id: String) -> bool:
	var seen: Dictionary = {}
	for row in rows:
		var id: String = str((row as Dictionary).get("stack_id", ""))
		if seen.has(id) or not id.begins_with("s:"):
			return false
		seen[id] = true
		var parts: PackedStringArray = id.split(":")
		if parts.size() != 6:
			return false
		if not (parts[1].is_valid_int() and parts[2].is_valid_int() and parts[3].is_valid_int() and parts[5].is_valid_int()):
			return false
		if int(parts[1]) != coord.x or int(parts[2]) != coord.y:
			return false
		if int(parts[3]) != local.y * ChunkCoordsScript.CHUNK_SIZE + local.x:
			return false
		if parts[4] != item_type_id or int(parts[5]) < 1:
			return false
	return not rows.is_empty()


func _bytes_equal(a: PackedByteArray, b: PackedByteArray) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if int(a[i]) != int(b[i]):
			return false
	return true


func _floats_equal(a: PackedFloat32Array, b: PackedFloat32Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if not is_equal_approx(float(a[i]), float(b[i])):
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
	# MVP-04A added food.berry as a fourth stable ground-item id. The registry is
	# still a closed allow-list: an unknown id must stay invalid.
	_check("registry_four_ids", ItemTypes.is_valid_id(ItemTypes.ID_IRON_ORE)
		and ItemTypes.is_valid_id(ItemTypes.ID_COPPER_ORE)
		and ItemTypes.is_valid_id(ItemTypes.ID_PLANT_MATERIAL)
		and ItemTypes.is_valid_id(ItemTypes.ID_FOOD_BERRY)
		and not ItemTypes.is_valid_id("ore.gold"), "stable IDs only")
	_check("registry_count_bounds", ItemTypes.is_valid_count(1) and ItemTypes.is_valid_count(255)
		and not ItemTypes.is_valid_count(0) and not ItemTypes.is_valid_count(256), "1..255")
	_check("plant_output_integer_remainder", ItemTypes.plant_output(0.9) == 0
		and ItemTypes.plant_output(1.0) == 1 and ItemTypes.plant_output(2.7) == 2, "floor, no free unit")
	_stack_layout_checks()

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
	_check("illegal_stack_input_rejected", not bool(c.call("add_ground_items", Vector2i(1, 1), "ore.gold", 1).get("ok", true))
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


## Review fix: a public partial remove must never produce a layout the strict
## loader rejects. Every scenario ends with serialize -> fresh deserialize.
func _stack_layout_checks() -> void:
	var coord := Vector2i(0, 0)
	var cell := Vector2i(4, 4)
	var iron: String = ItemTypes.ID_IRON_ORE
	var p: Object = ChunkDataScript.new(coord)
	p.call("add_ground_items", cell, iron, 260)
	var initial: Array = _rows_for(p, cell, iron)
	_check("layout_initial_255_5", initial.size() == 2 and _canonical_rows(initial)
		and int((initial[0] as Dictionary)["count"]) == 255
		and int((initial[1] as Dictionary)["count"]) == 5, str(initial))
	_check("layout_initial_ids_stable", _ids_well_formed(initial, coord, cell, iron)
		and _same_ids(_row_ids(initial), _row_ids(initial)), str(initial))

	var rem: Dictionary = p.call("remove_ground_items", cell, iron, 1)
	var after_one: Array = _rows_for(p, cell, iron)
	_check("layout_partial_remove_one", bool(rem.get("ok", false))
		and int(rem.get("remaining", -1)) == 259 and after_one.size() == 2
		and _rows_total(after_one) == 259 and _canonical_rows(after_one)
		and int((after_one[0] as Dictionary)["count"]) == 255
		and int((after_one[1] as Dictionary)["count"]) == 4, str(after_one))
	_check("layout_partial_remove_ids_kept", _same_ids(_row_ids(initial), _row_ids(after_one))
		and _ids_well_formed(after_one, coord, cell, iron), str(after_one))
	var record: Dictionary = p.call("serialize")
	var loaded: Object = ChunkDataScript.new()
	_check("layout_partial_roundtrip", bool(loaded.call("deserialize", record))
		and _rows_equal(_rows_for(loaded, cell, iron), after_one)
		and _canonical_rows(_rows_for(loaded, cell, iron)), str(_rows_for(loaded, cell, iron)))

	var added: Dictionary = p.call("add_ground_items", cell, iron, 2)
	var after_add: Array = _rows_for(p, cell, iron)
	_check("layout_readd_merges_and_splits", bool(added.get("ok", false))
		and _rows_total(after_add) == 261 and after_add.size() == 2
		and _canonical_rows(after_add)
		and int((after_add[0] as Dictionary)["count"]) == 255
		and int((after_add[1] as Dictionary)["count"]) == 6, str(after_add))
	_check("layout_readd_ids_kept", _same_ids(_row_ids(initial), _row_ids(after_add))
		and (added.get("added", []) as Array).is_empty(), str(added))

	# Drain the primary stack first, then remove from the overflow stack only.
	var q: Object = ChunkDataScript.new(coord)
	q.call("add_ground_items", cell, iron, 260)
	var q_initial: Array = _rows_for(q, cell, iron)
	var overflow_id: String = str((q_initial[1] as Dictionary)["stack_id"])
	q.call("remove_ground_items", cell, iron, 255)
	_check("layout_primary_stack_drained", _rows_for(q, cell, iron).size() == 1
		and str((_rows_for(q, cell, iron)[0] as Dictionary)["stack_id"]) == overflow_id
		and _rows_total(_rows_for(q, cell, iron)) == 5, str(_rows_for(q, cell, iron)))
	q.call("remove_ground_items", cell, iron, 1)
	_check("layout_overflow_stack_partial", _rows_total(_rows_for(q, cell, iron)) == 4
		and _canonical_rows(_rows_for(q, cell, iron))
		and str((_rows_for(q, cell, iron)[0] as Dictionary)["stack_id"]) == overflow_id,
		str(_rows_for(q, cell, iron)))
	q.call("remove_ground_items", cell, iron, 4)
	_check("layout_complete_removal", q.call("get_ground_item_count", cell, iron) == 0
		and (q.item_stacks as Array).is_empty(), "no stacks")

	# Ten consecutive one-unit removals take 260 down to a single canonical
	# stack of 250; the original primary ID survives, the overflow ID is retired.
	var d: Object = ChunkDataScript.new(coord)
	d.call("add_ground_items", cell, iron, 260)
	var d_initial: Array = _rows_for(d, cell, iron)
	for _i in 10:
		d.call("remove_ground_items", cell, iron, 1)
	var repeated: Array = _rows_for(d, cell, iron)
	_check("layout_repeated_partial_removes", _rows_total(repeated) == 250
		and repeated.size() == 1 and _canonical_rows(repeated)
		and str((repeated[0] as Dictionary)["stack_id"]) == str((d_initial[0] as Dictionary)["stack_id"]),
		str(repeated))
	var d_record: Dictionary = d.call("serialize")
	var d_loaded: Object = ChunkDataScript.new()
	_check("layout_repeated_roundtrip", bool(d_loaded.call("deserialize", d_record))
		and _rows_equal(_rows_for(d_loaded, cell, iron), repeated), str(_rows_for(d_loaded, cell, iron)))
	d.call("remove_ground_items", cell, iron, 250)
	_check("layout_final_complete_removal", d.call("get_ground_item_count", cell, iron) == 0
		and (d.item_stacks as Array).is_empty(), "no stacks")

	# Other item types in the same cell keep their own canonical groups.
	var m: Object = ChunkDataScript.new(coord)
	m.call("add_ground_items", cell, iron, 260)
	m.call("add_ground_items", cell, ItemTypes.ID_COPPER_ORE, 300)
	m.call("add_ground_items", cell, ItemTypes.ID_PLANT_MATERIAL, 1)
	m.call("remove_ground_items", cell, iron, 1)
	m.call("remove_ground_items", cell, ItemTypes.ID_COPPER_ORE, 1)
	var iron_rows: Array = _rows_for(m, cell, iron)
	var copper_rows: Array = _rows_for(m, cell, ItemTypes.ID_COPPER_ORE)
	var plant_rows: Array = _rows_for(m, cell, ItemTypes.ID_PLANT_MATERIAL)
	_check("layout_multi_type_after_removes", _rows_total(iron_rows) == 259
		and _rows_total(copper_rows) == 299 and _rows_total(plant_rows) == 1
		and _canonical_rows(iron_rows) and _canonical_rows(copper_rows)
		and _canonical_rows(plant_rows), "iron=%s copper=%s plant=%s" % [str(iron_rows), str(copper_rows), str(plant_rows)])
	var all_rows: Array = _stack_rows(m)
	var all_ids: Dictionary = {}
	var unique_ids: bool = true
	for row in all_rows:
		var id: String = str((row as Dictionary)["stack_id"])
		if all_ids.has(id):
			unique_ids = false
		all_ids[id] = true
	_check("layout_multi_type_ids_unique", unique_ids and all_ids.size() == all_rows.size(), str(all_rows))
	var m_record: Dictionary = m.call("serialize")
	var m_loaded: Object = ChunkDataScript.new()
	_check("layout_multi_type_roundtrip", bool(m_loaded.call("deserialize", m_record))
		and _rows_equal(_stack_rows(m_loaded), all_rows), str(_stack_rows(m_loaded)))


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
		var label: String = "compat_v1_additive" if version == 1 else "v%d_migrate" % version
		_check("%s_fixture_written" % label, _write_slot(slot, raw), "version=%d" % version)
		var ws: Object = WorldSaveScript.new(slot)
		var loaded: Dictionary = ws.call("load_world")
		if not bool(loaded.get("ok", false)):
			_check("%s_load" % label, false, str(loaded.get("error", "")))
			continue
		var chunk: Object = ws.call("load_modified_chunk", "-1,0")
		var rows: Array = _stack_rows(chunk)
		var expected_count: int = 5
		_check("%s_pile_exact" % label, rows.size() == 1
			and int(rows[0]["count"]) == expected_count
			and str(rows[0]["item_type_id"]) == ItemTypes.ID_IRON_ORE
			and int(rows[0]["cell_index"]) == iron_idx
			and str(rows[0]["stack_id"]).begins_with("m:"), str(rows))
		_check("%s_vein_stays_depleted" % label,
			int(chunk.call("get_surface_ore_id", iron_local)) == 0
			and int(chunk.call("get_surface_ore_remaining", iron_local)) == 0, "no resurrection")
		_check("%s_flag" % label, int(loaded.get("migrated_from_version", -1)) == version, "flag")
		var saved: bool = bool(ws.call("save_world", Vector2i.ZERO, 1.0, {}, []))
		var again: Dictionary = ws.call("load_world")
		var chunk2: Object = ws.call("load_modified_chunk", "-1,0")
		_check("%s_rewrite_no_duplicate" % label, saved and bool(again.get("ok", false))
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
		# v1 here is the deliberate additive-channel compatibility fixture, not
		# the historical v1 shape. It is kept to prove old ground piles migrate.
		_check("compat_v1_additive_write" if version == 1 else "mig_v%d_write" % version,
			ok, MIG_SLOTS[i])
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

	# Real historical v1: terrain only, no resource channels, no ecology payload
	# and no item stacks. It proves the deterministic rebuild path, not pile
	# migration (a genuine v1 file cannot contain a ground pile).
	var true_v1: Array = _true_v1_record()
	var v1_record: Dictionary = true_v1[0] as Dictionary
	var v1_meta: Dictionary = (true_v1[1] as Dictionary).duplicate(true)
	var v1_raw: Dictionary = _legacy_root(1, [v1_record])
	v1_raw["world_time"] = TRUE_V1_WORLD_TIME
	_check("true_v1_native_write", _write_slot(TRUE_V1_SLOT, v1_raw), TRUE_V1_SLOT)
	v1_meta["slot"] = TRUE_V1_SLOT
	expected["true_v1"] = v1_meta
	_check("migrate_expected_written", _write_json(MIGRATE_PATH, expected), MIGRATE_PATH)


func _true_v1_record() -> Array:
	var generated: Object = ChunkGeneratorScript.generate(TRUE_V1_ORIGIN)
	var original_tile: int = int(generated.call("get_tile", TRUE_V1_EDIT_LOCAL))
	var edited_tile: int = original_tile + 1 if original_tile < 255 else 0
	generated.call("set_tile", TRUE_V1_EDIT_LOCAL, edited_tile)
	var record: Dictionary = generated.call("serialize_v1_compat")
	var meta: Dictionary = {
		"coord": [TRUE_V1_ORIGIN.x, TRUE_V1_ORIGIN.y],
		"tiles_b64": str(record.get("tiles_b64", "")),
		"local": [TRUE_V1_EDIT_LOCAL.x, TRUE_V1_EDIT_LOCAL.y],
		"original_tile": original_tile,
		"edited_tile": edited_tile,
		"world_time": TRUE_V1_WORLD_TIME,
	}
	return [record, meta]


func _check_migrated(version: int, slot: String, rows: Array, rewrite: bool) -> void:
	var label: String = "compat_v1" if version == 1 else "mig_v%d" % version
	var ws: Object = WorldSaveScript.new(slot)
	var loaded: Dictionary = ws.call("load_world")
	if not bool(loaded.get("ok", false)):
		_check("%s_load" % label, false, str(loaded.get("error", "")))
		return
	_check("%s_load" % label,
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
	_check("%s_cells_exact" % label, mismatches == 0, "rows=%d mismatches=%d" % [rows.size(), mismatches])
	var iron_local: Vector2i = ChunkCoordsScript.world_to_local_tile(IRON_TILE + Vector2i(-32, 0))
	var chunk0: Object = ws.call("load_modified_chunk", "-1,0")
	_check("%s_depleted_stays" % label, chunk0 != null
		and int(chunk0.call("get_surface_ore_id", iron_local)) == 0, "no vein resurrection")
	if rewrite:
		var ok: bool = bool(ws.call("save_world", Vector2i.ZERO, 1.0, {}, []))
		var raw: Dictionary = _raw_slot(slot)
		_check("%s_rewrite_v4" % label, ok and int(raw.get("version", -1)) == 4
			and int(raw.get("item_version", -1)) == 1, "version=%s" % str(raw.get("version", -1)))


func _check_true_v1(rewrite: bool) -> void:
	var all: Dictionary = _read_json(MIGRATE_PATH)
	if not all.has("true_v1"):
		_check("true_v1_expected_present", false, MIGRATE_PATH)
		return
	var meta: Dictionary = all.get("true_v1") as Dictionary
	var slot: String = str(meta.get("slot", TRUE_V1_SLOT))
	var raw: Dictionary = _raw_slot(slot)
	var raw_chunks: Array = raw.get("modified_chunks", []) as Array
	var raw_chunk: Dictionary = raw_chunks[0] if raw_chunks.size() > 0 else {}
	if rewrite:
		_check("true_v1_native_shape", int(raw.get("version", -1)) == 1
			and not raw.has("item_version")
			and not raw.has("surface_resource_generator_version")
			and not raw.has("ecology_version")
			and not raw_chunk.has("surface_ore_ids_b64")
			and not raw_chunk.has("surface_ore_remaining_b64")
			and not raw_chunk.has("ground_ore_ids_b64")
			and not raw_chunk.has("ground_ore_counts_b64")
			and not raw_chunk.has("item_stacks")
			and not raw_chunk.has("ecology"), "genuine v1: terrain only")
	else:
		_check("true_v1_rewritten_shape", int(raw.get("version", -1)) == 4
			and int(raw.get("item_version", -1)) == 1
			and raw_chunk.has("item_stacks")
			and not raw_chunk.has("ground_ore_ids_b64")
			and not raw_chunk.has("ground_ore_counts_b64")
			and raw_chunk.has("ecology"), "v4 rewrite")

	var ws: Object = WorldSaveScript.new(slot)
	var loaded: Dictionary = ws.call("load_world")
	if not bool(loaded.get("ok", false)):
		_check("true_v1_load", false, str(loaded.get("error", "")))
		return
	_check("true_v1_load", int(loaded.get("migrated_from_version", -1)) == 1 if rewrite else int(loaded.get("version", -1)) == 4,
		"flag=%s version=%s" % [str(loaded.get("migrated_from_version", -1)), str(loaded.get("version", -1))])
	_check("true_v1_ecology_mode", bool(loaded.get("legacy_ecology", false)) == rewrite,
		"legacy=%s" % str(loaded.get("legacy_ecology", false)))

	var pair: Array = meta.get("coord", []) as Array
	if pair.size() != 2:
		_check("true_v1_coord", false, "missing coord")
		return
	var coord := Vector2i(int(pair[0]), int(pair[1]))
	var chunk: Object = ws.call("load_modified_chunk", ChunkCoordsScript.chunk_key(coord)) as Object
	if chunk == null:
		_check("true_v1_chunk_present", false, ChunkCoordsScript.chunk_key(coord))
		return
	var local_pair: Array = meta.get("local", []) as Array
	var local := Vector2i(int(local_pair[0]), int(local_pair[1]))
	var generated: Object = ChunkGeneratorScript.generate(coord)
	var chunk_record: Dictionary = chunk.call("serialize") as Dictionary
	_check("true_v1_terrain_preserved", str(chunk_record.get("tiles_b64", "")) == str(meta.get("tiles_b64", ""))
		and int(chunk.call("get_tile", local)) == int(meta.get("edited_tile", -1))
		and int(generated.call("get_tile", local)) == int(meta.get("original_tile", -2)),
		"v1 terrain edit kept, generator baseline differs")
	_check("true_v1_resources_rebuilt", _bytes_equal(chunk.surface_ore_ids, generated.surface_ore_ids)
		and _bytes_equal(chunk.surface_ore_remaining, generated.surface_ore_remaining)
		and _bytes_equal(chunk.ground_ore_ids, generated.ground_ore_ids)
		and _bytes_equal(chunk.ground_ore_counts, generated.ground_ore_counts)
		and (chunk.item_stacks as Array).is_empty(), "deterministic rebuild, no invented piles")
	_check("true_v1_no_item_data", chunk.call("get_ground_item_count", local, ItemTypes.ID_IRON_ORE) == 0
		and chunk.call("get_ground_item_count", local, ItemTypes.ID_COPPER_ORE) == 0
		and chunk.call("get_ground_item_count", local, ItemTypes.ID_PLANT_MATERIAL) == 0, "genuine v1 has no ground items")

	var eco_expected: Object = ChunkGeneratorScript.generate(coord)
	# WorldSave normalises the legacy cursor to 0.0 before historical catch-up.
	eco_expected.plant_next_slice = 0.0
	PlantEcologyScript.catch_up(eco_expected, float(meta.get("world_time", 0.0)))
	var eco_fields: Array[String] = []
	if not _bytes_equal(chunk.plant_type, eco_expected.plant_type):
		eco_fields.append("type")
	if not _floats_equal(chunk.plant_biomass, eco_expected.plant_biomass):
		eco_fields.append("biomass")
	if not _bytes_equal(chunk.plant_flags, eco_expected.plant_flags):
		eco_fields.append("flags")
	if not _floats_equal(chunk.plant_updated, eco_expected.plant_updated):
		eco_fields.append("updated")
	if not _bytes_equal(chunk.corruption, eco_expected.corruption):
		eco_fields.append("corruption")
	if not is_equal_approx(float(chunk.plant_next_slice), float(eco_expected.plant_next_slice)):
		eco_fields.append("next_slice")
	_check("true_v1_ecology_rebuilt", eco_fields.is_empty(),
		"baseline + catch-up to %.1f mismatch=%s" % [float(meta.get("world_time", 0.0)), ", ".join(eco_fields)])

	if rewrite:
		var saved: bool = bool(ws.call("save_world", Vector2i.ZERO, 1.0, {}, []))
		var after: Dictionary = _raw_slot(slot)
		var after_chunks: Array = after.get("modified_chunks", []) as Array
		var after_chunk: Dictionary = after_chunks[0] if after_chunks.size() > 0 else {}
		_check("true_v1_rewrite_v4", saved and int(after.get("version", -1)) == 4
			and int(after.get("item_version", -1)) == 1
			and after_chunk.has("item_stacks")
			and not after_chunk.has("ground_ore_ids_b64")
			and not after_chunk.has("ground_ore_counts_b64"), "v4, stacks only")


func _migrate_read() -> void:
	var expected: Dictionary = _read_json(MIGRATE_PATH)
	if expected.is_empty():
		_check("migrate_expected_present", false, MIGRATE_PATH)
		return
	for case in (expected.get("cases", []) as Array):
		_check_migrated(int((case as Dictionary)["version"]), str((case as Dictionary)["slot"]),
			(case as Dictionary)["rows"], true)
	_check_true_v1(true)


func _migrate_reload() -> void:
	var expected: Dictionary = _read_json(MIGRATE_PATH)
	if expected.is_empty():
		_check("migrate_expected_present", false, MIGRATE_PATH)
		return
	for case in (expected.get("cases", []) as Array):
		_check_migrated(int((case as Dictionary)["version"]), str((case as Dictionary)["slot"]),
			(case as Dictionary)["rows"], false)
	_check_true_v1(false)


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
