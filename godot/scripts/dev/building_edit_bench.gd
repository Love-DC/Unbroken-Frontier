extends SceneTree

## Actual process_frame intervals, including canvas submission. No AI or streaming.
const Colony = preload("res://scripts/world/colony_state.gd")
const View = preload("res://scripts/world/building_view.gd")
const EDIT := Vector2i(-1, 7)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var camera := Camera2D.new()
	camera.zoom = Vector2.ONE * 2.
	root.add_child(camera)
	var view := View.new()
	root.add_child(view)
	for count in [256, 1024, 4096]:
		var colony := Colony.new()
		for i in count:
			var tile := Vector2i(i % 32 - 16, i / 32)
			if tile != EDIT:
				var placed := colony.place_building("wood_wall", tile)
				assert(placed.ok)
		view.set_colony(colony)
		var id := ""
		for editing in [false, true]:
			var samples: Array[int] = []
			for i in 134:
				var start := Time.get_ticks_usec()
				if editing:
					if id.is_empty():
						id = colony.place_building("wood_door", EDIT).id
					else:
						var removed := colony.remove_building(id)
						assert(removed)
						id = ""
				await process_frame
				if i >= 14:
					samples.append(Time.get_ticks_usec() - start)
			samples.sort()
			print("slots=%d editing=%s median_us=%d p95_us=%d max_us=%d" % [
				count, editing, samples[60], samples[113], samples.back()])
	quit()
