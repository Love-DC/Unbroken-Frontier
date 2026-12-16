extends SceneTree

const Streamer = preload("res://scripts/world/chunk_streamer.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const Ecology = preload("res://scripts/world/plant_ecology.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Frontier = preload("res://scripts/world/frontier_threats.gd")
const COORD := Vector2i(12, 12)
const ANCHOR := Vector2i(15, 12)

class RestoredChunk extends RefCounted:
	var data: Object
	func _init(chunk: Object) -> void:
		data = chunk
	func has_modified_chunk(key: String) -> bool:
		return data.key == key
	func load_modified_chunk(key: String) -> Object:
		return data if has_modified_chunk(key) else null

var _checks: int = 0
var _failures: int = 0
var _on: Object
var _off: Object

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var script_ref: Variant = Streamer
	var supports: bool = script_ref.get_script_method_list().any(func(method):
		return method.name == "_init" and method.args.size() == 1)
	_on = Streamer.new()
	_off = script_ref.new(false) if supports else Streamer.new()
	var expected_on: Object = Generator.generate(COORD)
	var expected_off: Object = Generator.generate(COORD, Coords.SEED, {}, false)
	_check(supports, "streamer captures its policy on construction")
	var idx := _changed_cell(expected_on, expected_off)
	_check(idx >= 0, "seed has a corrosion-masked plant")
	if idx < 0:
		_finish()
		return
	var tile := Coords.chunk_to_world_origin(COORD) + Vector2i(idx % Coords.CHUNK_SIZE, floori(float(idx) / Coords.CHUNK_SIZE))
	var monster: Dictionary = Frontier.candidate(COORD)
	_check(_on.plant_cell_anywhere(tile).get("corrupted", false)
			and _on.tree_cell_anywhere(tile).get("corrupted", false), "default offscreen lookups unchanged")
	_check(not _off.plant_cell_anywhere(tile).get("corrupted", true)
			and _off.plant_cell_anywhere(tile).get("species", -1) == int(expected_off.plant_type[idx])
			and not _off.tree_cell_anywhere(tile).get("corrupted", true)
			and _off.tree_cell_anywhere(tile).get("tree_id", -1) == int(expected_off.tree_id[idx]),
			"fast offscreen plant and tree lookup agrees with clean terrain")
	_check(_same(_off._resolve_chunk_data(COORD), expected_off), "unloaded synchronous generation agrees")
	_check(_same(_off._ecology_origin_for(COORD), expected_off, false)
			and _off._tree_origin_for(COORD).tree_id == expected_off.tree_id,
			"cached registered plant and tree replay origins agree")
	var origin: Object = _off._resolve_chunk_data(ANCHOR)
	var plant_history: Object = _off._prepare_ecology_history(origin, 0.0)
	var tree_history: Object = _off._prepare_tree_history(origin)
	var fauna_history: Object = _off._prepare_fauna_history(origin, 0.0)
	_check(not plant_history.cell_at(tile, 0.0).get("corrupted", true)
			and plant_history.cell_at(tile, 0.0).get("species", -1) == int(expected_off.plant_type[idx]),
			"plant history factory preserves missing-chunk policy")
	_check(not tree_history.cell_at(tile, 0.0).get("corrupted", true)
			and tree_history.cell_at(tile, 0.0).get("tree_id", -1) == int(expected_off.tree_id[idx]),
			"tree history factory preserves missing-chunk policy")
	_check(not fauna_history.cell_at(tile, 0.0).get("corrupted", true),
			"fauna food history factory preserves missing-chunk policy")
	_on._ensure_chunk(COORD)
	_off._ensure_chunk(COORD)
	var settled := await _wait_queues()
	_check(settled and _same(_on.get_active_chunk(COORD), expected_on),
			"default background worker matched original generation")
	_check(settled and _same(_off.get_active_chunk(COORD), expected_off),
			"opposite background workers for the same coordinate do not share policy")
	# Rebind before polling an in-flight result. It belongs to the old provider
	# regardless of whether its worker has already finished by this point.
	_off._ensure_chunk(ANCHOR)
	var previous: Object = _off.get_active_chunk(COORD)
	var rebound: Dictionary = _off.rebind_disk_provider(null)
	var current: Object = _off.get_active_chunk(COORD)
	_check(rebound.get("regenerated") == 1 and not is_same(previous, current)
			and _same(current, expected_off), "provider rebind regenerates the same clean baseline")
	settled = await _wait_queues()
	_check(settled and _off.get_active_chunk(ANCHOR) == null
			and _off._stale_results_dropped == 1, "pre-rebind worker result is discarded")
	_off._ensure_chunk(ANCHOR)
	settled = await _wait_queues()
	_check(settled and _same(_off.get_active_chunk(ANCHOR), Generator.generate(ANCHOR, Coords.SEED, {}, false)),
			"retried worker still uses the pinned clean policy")
	var old_signature := Ecology.signature(expected_on)
	var restored: Dictionary = _off.rebind_disk_provider(RestoredChunk.new(expected_on))
	_check(restored.get("restored_from_session") == 1
			and _off.plant_cell_anywhere(tile).get("corrupted", false)
			and _off.tree_cell_anywhere(tile).get("corrupted", false)
			and Ecology.signature(expected_on) == old_signature, "restored old corruption is still authoritative")
	_check(not monster.is_empty() and Frontier.candidate(COORD) == monster,
			"stream settings do not change hostile candidate")
	_finish()

func _wait_queues() -> bool:
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		for stream in [_on, _off]:
			stream._polled_this_frame = 0
			stream._applied_this_frame = 0
			stream._tile_ops_last_frame = 0
			stream._poll_one_completed()
			stream._drain_one_op()
		if _on._pending.is_empty() and _off._pending.is_empty() and _on._ops.is_empty() and _off._ops.is_empty():
			return true
		await process_frame
	return false

func _changed_cell(on: Object, off: Object) -> int:
	for i: int in on.corruption.size():
		if on.corruption[i] != 0 and off.plant_type[i] != 0:
			return i
	return -1

func _same(a: Object, b: Object, trees: bool = true) -> bool:
	return a != null and b != null and Ecology.signature(a) == Ecology.signature(b) and (not trees or a.tree_id == b.tree_id)

func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
	print("[CORRUPTION_STREAMER_CHECK] ", str(ok), " ", label)

func _finish() -> void:
	for stream in [_on, _off]:
		if is_instance_valid(stream):
			for task_id in stream._pending.keys():
				WorkerThreadPool.wait_for_task_completion(int(task_id))
			stream.free()
	print("[CORRUPTION_STREAMER_RESULT] checks=", _checks, " failures=", _failures)
	quit(0 if _failures == 0 else 1)
