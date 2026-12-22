extends SceneTree

## Run headless with --script res://scripts/dev/test_work_index.gd.
## Fixed data and matching results across revisions. Timings are diagnostic.
const Stream = preload("res://scripts/world/chunk_streamer.gd")
const Data = preload("res://scripts/world/chunk_data.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const Trees = preload("res://scripts/world/tree_types.gd")
const RUNS := 31
var failed := 0


class LiveOre extends RefCounted:
	var keys: Array = []

	func ore_keys(_remembered: Dictionary) -> Array:
		return keys


func check(ok: bool, label: String) -> void:
	if not ok:
		failed += 1
		printerr("FAIL ", label)


func _initialize() -> void:
	var stream := Stream.new()
	var state := Memory.new()
	var active: Dictionary = stream.get("_active")
	for x in range(-3, 4):
		for y in range(-3, 4):
			var chunk := Data.new(Vector2i(x, y))
			for i in range(0, 1024, 32):
				chunk.tree_id[i] = Trees.TREE_FOREST
				chunk.tree_growth[i] = Trees.GROWTH_MATURE
			active[chunk.key] = chunk
	var ore := {"ore_id": 1, "remaining": 5}
	var expected: Array = []
	for i in 1024:
		var tile := Vector2i(i % 32 - 16, (i >> 5) - 16)
		expected.append(tile)
		state.mark_visible(Vector2i(-1, -1) - tile, 1, ore)
	var trees: Array = []
	var keys := active.keys()
	keys.sort()
	for key in keys:
		for y in 32:
			trees.append(active[key].coord * 32 + Vector2i(0, y))
	var first = active[keys.front()]
	var game := preload("res://scripts/dev/colony_exploration.gd").new()
	game._streamer = stream
	game.fog = preload("res://scripts/world/fog_controller.gd").new()
	game.fog.state = state
	game.scheduler = preload("res://scripts/world/work_scheduler.gd").new()
	for x in [-8, 8]:
		var actor := preload("res://scripts/dev/colonist.gd").new()
		actor.position = Memory.tile_center_world(Vector2i(x, 0))
		game._colonists.append(actor)
		game.add_child(actor)
	var reference := game._tree_candidates() + game._mining_candidates()
	check(reference.size() == 64, "both jobs reach their normal caps")
	var times := [[], [], [], []]
	for i in RUNS + 1:
		var start := Time.get_ticks_usec()
		var live := stream.active_tree_tiles()
		var mid := Time.get_ticks_usec()
		var known := state.remembered_ore_tiles()
		var end := Time.get_ticks_usec()
		check(live == trees and known == expected, "ordered candidates")
		first.corruption[0] = 1
		var before := Time.get_ticks_usec()
		var changed := stream.active_tree_tiles()
		var after := Time.get_ticks_usec()
		check(changed == trees.slice(1), "one changed chunk")
		first.corruption[0] = 0
		stream.active_tree_tiles()
		var begin := Time.get_ticks_usec()
		var jobs := game._tree_candidates() + game._mining_candidates()
		var elapsed := Time.get_ticks_usec() - begin
		check(jobs == reference, "worker candidates")
		if i > 0:
			times[3].append(elapsed)
			times[0].append(mid - start)
			times[1].append(end - mid)
			times[2].append(after - before)
	for sample in times:
		sample.sort()
	print("WORK_INDEX median_us trees=%d ore=%d one_dirty=%d jobs=%d" % [
		times[0][RUNS >> 1], times[1][RUNS >> 1], times[2][RUNS >> 1], times[3][RUNS >> 1]])
	print("WORK_INDEX ordered_jobs=", hash(reference))
	game.scheduler.claim(reference[0].key, "a")
	game.scheduler.claim(reference[32].key, "b")
	check(not game._tree_candidates().has(reference[0]) and not game._mining_candidates().has(reference[32]), "claims")
	state.clear_visible()
	check(game._tree_candidates().is_empty() and game._mining_candidates().size() == 31, "fog and memory")
	# This controller never enters the scene tree to parent its views.
	game._frontier_view.free()
	game._underground_view.free()
	game.free()
	check(stream.active_tree_tiles(7) == trees.slice(0, 7), "limit")
	first.tree_growth[0] -= 1
	check(stream.active_tree_tiles() == trees.slice(1), "sapling")
	first.tree_growth[0] += 1
	check(stream.active_tree_tiles() == trees, "mature")
	first.tree_id[0] = Trees.TREE_NONE
	check(stream.active_tree_tiles() == trees.slice(1), "chopped")
	stream.call("_queue_erase", first.key)
	check(stream.active_tree_tiles() == trees.slice(32), "unloaded")
	active[first.key] = Data.new(first.coord)
	check(stream.active_tree_tiles() == trees.slice(32), "replaced")
	var saved := state.serialize()
	state.set_world_bounds(Memory.BoundsScript.Finite.new(Vector2i.ZERO, Vector2i.ONE))
	check(state.remembered_ore_tiles().size() == 256, "bounded view")
	state.set_world_bounds(null)
	var provider := LiveOre.new()
	state.bind_visibility_provider(provider)
	check(state.remembered_ore_tiles().is_empty(), "live override")
	provider.keys = ["1,3", "-1,0"]
	check(state.remembered_ore_tiles() == [Vector2i.LEFT, Vector2i(1, 3)], "live provider refresh")
	state.bind_visibility_provider(null)
	state.remembered_ore_tiles()
	state.mark_visible(expected.front(), 1, {"ore_id": 0})
	state.mark_visible(expected.front(), 1, ore)
	check(state.remembered_ore_tiles() == expected, "coalesced edits")
	state.remembered_ore_tiles().clear()
	check(state.remembered_ore_tiles() == expected, "caller isolation")
	state.mark_visible(expected.front(), 1, {"ore_id": 0})
	state.mark_visible(Vector2i(40, 40), 1, ore)
	check(state.remembered_ore_tiles() == expected.slice(1) + [Vector2i(40, 40)], "ore replacement")
	check(state.deserialize(saved) and state.remembered_ore_tiles() == expected, "reload")
	check(state.deserialize({}) and state.remembered_ore_tiles().is_empty(), "empty slot")
	stream.free()
	print("WORK_INDEX failures=", failed)
	quit(0 if failed == 0 else 1)
