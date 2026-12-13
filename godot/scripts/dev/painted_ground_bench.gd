extends SceneTree

## Isolate view costs from generation, simulation, disk and UI.
## Run windowed at 1280x720 with --disable-vsync, Compatibility renderer.
const View = preload("res://scripts/world/chunk_view.gd")
const Data = preload("res://scripts/world/chunk_data.gd")

class Fog:
	var state := 2

	func get_state(_tile: Vector2i) -> int:
		return state

	func get_remembered_terrain(_tile: Vector2i) -> int:
		return 2


func _initialize() -> void:
	_run.call_deferred()


func _report(tag: String, samples: Array[int]) -> void:
	samples.sort()
	print("%s n=%d median_us=%d p95_us=%d" % [tag, samples.size(),
		samples[samples.size() / 2], samples[ceili(samples.size() * .95) - 1]])


func _run() -> void:
	var camera := Camera2D.new()
	camera.zoom = Vector2(.5, .5)
	root.add_child(camera)
	var chunks := []
	var tiles := []
	for y in range(-2, 2):
		for x in range(-3, 3):
			var data := Data.new(Vector2i(x, y))
			for i in 1024:
				data.tiles[i] = 2 if i % 32 < 16 else 3
			chunks.append(data)
			tiles.append(data.coord * 32 + Vector2i(12, 12))
	var fog := Fog.new()
	for painted in [false, true]:
		var view := View.new()
		view.painted_ground = painted
		root.add_child(view)
		view.set_fog_state(fog)
		var mode := "paint" if painted else "atlas"
		for state in [0, 2]:
			fog.state = state
			var load_times: Array[int] = []
			var erase_times: Array[int] = []
			for n in 5:
				for data in chunks:
					var start := Time.get_ticks_usec()
					view.apply_chunk(data)
					load_times.append(Time.get_ticks_usec() - start)
				await RenderingServer.frame_post_draw
				if n == 4 and state == 2:
					break
				for data in chunks:
					var start := Time.get_ticks_usec()
					view.erase_chunk(data)
					erase_times.append(Time.get_ticks_usec() - start)
				await RenderingServer.frame_post_draw
			_report("%s state=%d apply" % [mode, state], load_times)
			_report("%s state=%d erase" % [mode, state], erase_times)
		for refresh in [false, true]:
			var frames: Array[int] = []
			var edits: Array[int] = []
			for i in 140:
				var tick := Time.get_ticks_usec()
				camera.position.x = 128.0 * sin(i * .07)
				if refresh:
					fog.state = 1 + (i % 2)
					view.refresh_tiles(tiles)
					if painted:
						view._paint._flush()
					if i >= 20:
						edits.append(Time.get_ticks_usec() - tick)
				await RenderingServer.frame_post_draw
				if i >= 20:
					frames.append(Time.get_ticks_usec() - tick)
			if refresh:
				_report(mode + " edit+flush", edits)
			_report(mode + (" pan+refresh" if refresh else " pan"), frames)
		view.queue_free()
		await process_frame
		await process_frame
	quit()
