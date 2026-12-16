extends SceneTree

## Isolate the colony payload and building/foliage bindings from world I/O.
const Colony = preload("res://scripts/world/colony_state.gd")
const COUNT := 4096


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if "--creator-scale" in OS.get_cmdline_user_args():
		_creator_scale()
		quit()
		return
	var camera := Camera2D.new()
	root.add_child(camera)
	var view := preload("res://scripts/world/building_view.gd").new()
	var trees := preload("res://scripts/world/tree_view.gd").new()
	var plants := preload("res://scripts/world/plant_view.gd").new()
	for node in [view, trees, plants]:
		root.add_child(node)
	for spacing in [1, 32]:
		camera.position = Vector2.ZERO
		var original := Colony.new()
		for i in COUNT:
			var tile: Vector2i = Vector2i(i % 64 - 32, i / 64 - 32) * spacing
			var placed := original.place_building("wood_wall", tile)
			assert(placed.ok)
		var start := Time.get_ticks_usec()
		var payload := original.serialize()
		var encode := Time.get_ticks_usec() - start
		var colony := Colony.new()
		start = Time.get_ticks_usec()
		var valid := colony.deserialize(payload)
		assert(valid)
		var decode := Time.get_ticks_usec() - start
		await process_frame
		var mem := OS.get_static_memory_usage()
		start = Time.get_ticks_usec()
		view.set_colony(colony)
		trees.set_occupancy_source(colony)
		plants.set_occupancy_source(colony)
		var bind_us := Time.get_ticks_usec() - start
		await RenderingServer.frame_post_draw
		var first := Time.get_ticks_usec() - start
		await process_frame
		var memory := OS.get_static_memory_usage() - mem
		var nodes := view.get_child_count()
		var maximum := nodes
		for i in 32:
			camera.position = Vector2(i - 16, 0) * 16 * spacing
			await process_frame
			maximum = maxi(maximum, view.get_child_count())
		print("spacing=%d encode_us=%d decode_us=%d bind_us=%d first_draw_us=%d view_bytes=%d nodes=%d max_nodes=%d" % [
			spacing, encode, decode, bind_us, first, memory, nodes, maximum])
		view.set_colony(null)
		trees.set_occupancy_source(null)
		plants.set_occupancy_source(null)
		await process_frame
		await process_frame
		assert(view.get_child_count() == 0)
	quit()


## Same engine clock and allocation counter as the colony load benchmark.
## Feed the lookup layer directly so pre-extension revisions can run it too.
func _creator_scale() -> void:
	var active := preload("res://scripts/rules/active_content.gd")
	var menu := preload("res://scripts/world/architect_menu.gd")
	var recipes := preload("res://scripts/world/recipe_types.gd")
	for count in [0, 32, 256, 512]:
		var rows := []
		for i in count:
			rows.append({"id": "bench.work%d" % i, "name": "Mill %d" % i, "input": {"wood.log": 1},
				"output": {"wood.plank": 1}, "seconds": 5.0})
		active.swap({"recipes": rows})
		var target := "bench.work9" if count else "wood_workshop"
		var expected := "bench.work9" if count else "plank"
		var memory := OS.get_static_memory_usage()
		var size: int = menu.entries("function").size()
		assert(recipes.recipe_for_building(target) == expected)
		var retained := OS.get_static_memory_usage() - memory
		var start := Time.get_ticks_usec()
		for i in 200:
			var found: String = recipes.recipe_for_building(target)
			assert(found == expected)
		var lookup := Time.get_ticks_usec() - start
		start = Time.get_ticks_usec()
		for i in 100:
			var list: Array = menu.entries("function")
			assert(list.size() == size)
		print("[REGISTRY] count=%d lookup200_us=%d menu100_us=%d retained_delta=%d" %
			[count, lookup, Time.get_ticks_usec() - start, retained])
	active.swap({})
