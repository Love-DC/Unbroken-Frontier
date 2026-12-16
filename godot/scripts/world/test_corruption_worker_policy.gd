extends SceneTree

const Job = preload("res://scripts/world/chunk_job.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Ecology = preload("res://scripts/world/plant_ecology.gd")
const PlantView = preload("res://scripts/world/plant_history_view.gd")
const TreeView = preload("res://scripts/world/tree_history_view.gd")
const Frontier = preload("res://scripts/world/frontier_threats.gd")
const COORD := Vector2i(12, 12)
const YEAR_ZERO: float = 0.0

var _checks: int = 0
var _failures: int = 0

func _initialize() -> void:
	var construct: Variant = Job
	var supports_policy: bool = construct.get_script_method_list().any(func(method): return method.name == "_init")
	var results: Dictionary = {}
	var result_mutex := Mutex.new()
	var expected_on: Object = Generator.generate(COORD)
	var expected_off: Object = Generator.generate(COORD, Coords.SEED, {}, false)
	var candidate: Dictionary = Frontier.candidate(COORD)
	_check(Ecology.count_corrupted(expected_on) > 0 and Ecology.count_corrupted(expected_off) == 0,
			"fixture distinguishes the two baselines")
	_check(supports_policy, "worker captures explicit policy on construction")
	var default_job: Object = Job.new()
	var clean_job: Object = construct.new(false) if supports_policy else Job.new()
	var clean_regeneration: Object = construct.new(false) if supports_policy else Job.new()
	var jobs: Array[Object] = [default_job, clean_job, clean_regeneration]
	var ids: Array[int] = []
	for i: int in [1, 0, 2]:
		var job: Object = jobs[i]
		job.mutex = result_mutex
		job.results = results
		ids.append(WorkerThreadPool.add_task(Callable(job, "run").bind(COORD, Coords.SEED, i)))
	for id: int in ids:
		WorkerThreadPool.wait_for_task_completion(id)
	_check(results.size() == 3, "three real worker tasks delivered independent results")
	if results.size() != 3:
		_finish()
		return
	var on: Object = results[0]
	var off: Object = results[1]
	var rebuilt: Object = results[2]
	_check(_same(on, expected_on), "default worker matches existing generator")
	_check(_same(off, expected_off), "opt-out worker matches clean synchronous baseline")
	_check(_same(rebuilt, expected_off) and _same(rebuilt, off) and not is_same(rebuilt, off),
			"opt-out regeneration preserves policy with fresh data")
	_check(not candidate.is_empty() and Frontier.candidate(COORD) == candidate,
			"same seed and region still yield the same hostile spawn candidate")
	var index: int = _changed_vegetation_cell(expected_on, expected_off)
	_check(index >= 0, "fixture has a visible vegetation difference")
	if index < 0:
		_finish()
		return
	var plant_history := PlantView.new()
	var tree_history := TreeView.new()
	plant_history.add_chunk(off)
	tree_history.add_chunk(off)
	var tile := Coords.chunk_to_world_origin(COORD) + Vector2i(
			index % Coords.CHUNK_SIZE, floori(float(index) / Coords.CHUNK_SIZE))
	var plant: Dictionary = plant_history.cell_at(tile, YEAR_ZERO)
	var tree: Dictionary = tree_history.cell_at(tile, YEAR_ZERO)
	_check(not plant.get("corrupted", true) and plant.get("species", -1) == expected_off.plant_type[index],
			"registered plant rewind reads the captured clean worker baseline")
	_check(not tree.get("corrupted", true) and tree.get("tree_id", -1) == expected_off.tree_id[index],
			"registered tree rewind reads the captured clean worker baseline")
	if "--require-unregistered-replay-parity" in OS.get_cmdline_user_args():
		_check_history_fallback(tile, plant, tree, on)
	_finish()


func _check_history_fallback(tile: Vector2i, plant: Dictionary, tree: Dictionary, old: Object) -> void:
	# Reflect the constructor in this opt-in harness so the same assertions
	# also reproduce the missing policy on the older exact engine source.
	var plant_script: Variant = PlantView
	var tree_script: Variant = TreeView
	var ready := _has_world_policy(plant_script) and _has_world_policy(tree_script)
	_check(ready, "both history views accept an explicit fallback policy")
	var fallback_plant: Object = plant_script.new(Coords.SEED, false) if ready else PlantView.new()
	var fallback_tree: Object = tree_script.new(Coords.SEED, false) if ready else TreeView.new()
	var legacy_plant := PlantView.new()
	var legacy_tree := TreeView.new()
	var elsewhere: Object = Generator.generate(Vector2i.ZERO)
	fallback_plant.add_chunk(elsewhere)
	fallback_tree.add_chunk(elsewhere)
	_check(fallback_plant.cell_at(tile, YEAR_ZERO) == plant,
			"unregistered plant projection uses the same world policy")
	_check(fallback_tree.cell_at(tile, YEAR_ZERO) == tree,
			"unregistered tree projection uses the same world policy")
	_check(legacy_plant.cell_at(tile, YEAR_ZERO).get("corrupted", false)
			and legacy_tree.cell_at(tile, YEAR_ZERO).get("corrupted", false),
			"default projections still mark the previously corrupted tile")
	_check(fallback_plant.cell_at(tile, YEAR_ZERO) == plant and fallback_tree.cell_at(tile, YEAR_ZERO) == tree,
			"interleaved default and clean fallback caches stay isolated")
	var before := Ecology.signature(old)
	fallback_plant.add_chunk(old)
	fallback_tree.add_chunk(old)
	_check(fallback_plant.cell_at(tile, YEAR_ZERO).get("corrupted", false)
			and fallback_tree.cell_at(tile, YEAR_ZERO).get("corrupted", false)
			and Ecology.signature(old) == before,
			"registered original corruption is retained and existing data untouched")


func _has_world_policy(script: Variant) -> bool:
	return script.get_script_method_list().any(func(method):
		return method.name == "_init" and method.args.size() == 2)

func _same(left: Object, right: Object) -> bool:
	return Ecology.signature(left) == Ecology.signature(right) and left.tree_id == right.tree_id

func _changed_vegetation_cell(on: Object, off: Object) -> int:
	for i: int in on.corruption.size():
		if on.corruption[i] != 0 and (off.plant_type[i] != 0 or off.tree_id[i] != 0):
			return i
	return -1

func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
	print("[CORRUPTION_WORKER_CHECK] ", str(ok), " ", label)

func _finish() -> void:
	print("[CORRUPTION_WORKER_RESULT] checks=", _checks, " failures=", _failures)
	quit(0 if _failures == 0 else 1)
