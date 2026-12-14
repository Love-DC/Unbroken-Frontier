extends SceneTree

## CPU only. Isolate occupancy bookkeeping and the idle per-frame view sync.
const Colony = preload("res://scripts/world/colony_state.gd")
const Buildings = preload("res://scripts/world/building_view.gd")
const Plants = preload("res://scripts/world/plant_view.gd")
const Trees = preload("res://scripts/world/tree_view.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var colony := Colony.new()
	var buildings := Buildings.new()
	var plants := Plants.new()
	var trees := Trees.new()
	for layer in [buildings, plants, trees]:
		root.add_child(layer)
	buildings.set_colony(colony)
	plants.set_occupancy_source(colony)
	var has_tree_mask := trees.has_method("set_occupancy_source")
	if has_tree_mask:
		trees.call("set_occupancy_source", colony)
	for n in [64, 256, 1024]:
		var start := Time.get_ticks_usec()
		var added: int = n - colony.building_count()
		for i in range(colony.building_count(), n):
			var result := colony.place_blueprint("wood_wall", Vector2i(i % 32, i / 32))
			if not result.ok:
				push_error(str(result))
				quit(1)
				return
		var place_us := Time.get_ticks_usec() - start
		var samples: Array[int] = []
		for i in 125:
			start = Time.get_ticks_usec()
			buildings._process(.016)
			plants.set_occupancy_source(colony)
			if has_tree_mask:
				trees.call("set_occupancy_source", colony)
			if i >= 5:
				samples.append(Time.get_ticks_usec() - start)
		samples.sort()
		print("buildings=%d added=%d place_us=%d idle_median_us=%d idle_p95_us=%d" % [
			n, added, place_us, samples[60], samples[113]])
	quit()
