extends SceneTree

## GPU test. Run with --resolution 1280x720 --script res://scripts/dev/painted_ground_test.gd
const View = preload("res://scripts/world/chunk_view.gd")
const Data = preload("res://scripts/world/chunk_data.gd")

class Fog:
	func get_state(tile: Vector2i) -> int:
		return 0 if tile == Vector2i.ZERO else (1 if tile == Vector2i.LEFT else 2)

	func get_remembered_terrain(_tile: Vector2i) -> int:
		return 2


func _initialize() -> void:
	_run.call_deferred()


func _capture() -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _run() -> void:
	var view := View.new()
	view.painted_ground = true
	root.add_child(view)
	var camera := Camera2D.new()
	camera.zoom = Vector2(2, 2)
	root.add_child(camera)
	var chunks := []
	for cy in range(-1, 1):
		for cx in range(-1, 1):
			var data := Data.new(Vector2i(cx, cy))
			for y in 32:
				for x in 32:
					var t := Vector2i(x, y) + data.coord * 32
					var coast := t.x + 9 + 2.6 * sin(t.y * .39) - t.y * .43
					var terrain := 0 if coast < 0 else (1 if coast < 3 + sin(t.y * .7) else 2)
					if t.x > 7 + 3 * sin(t.y * .37) - t.y * .5:
						terrain = 3
					data.set_tile(Vector2i(x, y), terrain)
			chunks.append(data)
			view.apply_chunk(data)
	var output := OS.get_environment("UF_ART_OUTPUT")
	view._paint.hide()
	var before := await _capture()
	view._paint.show()
	var after := await _capture()
	if output != "":
		before.save_png(output.path_join("before.png"))
		after.save_png(output.path_join("painted.png"))
	var ok := before.get_data() != after.get_data()
	camera.zoom = Vector2(.5, .5)
	var far := await _capture()
	camera.zoom = Vector2(2, 2)
	var cursor := view.begin_erase(chunks.back())
	view.erase_chunk_partial(cursor, 128)
	await _capture()
	ok = ok and view._paint._pages[Vector2i.ZERO].count == 896
	for chunk in chunks:
		view.erase_chunk(chunk)
	await _capture()
	ok = ok and view._paint.get_child_count() == 0
	chunks.reverse()
	for chunk in chunks:
		view.apply_chunk(chunk)
	var restored := await _capture()
	ok = ok and restored.get_data() == after.get_data()
	camera.zoom = Vector2(.5, .5)
	var far_restored := await _capture()
	ok = ok and far_restored.get_data() == far.get_data()
	camera.zoom = Vector2(2, 2)
	var fog := Fog.new()
	view.set_fog_state(fog)
	view.refresh_tiles([Vector2i.ZERO, Vector2i.LEFT])
	var hidden := await _capture()
	var mid := hidden.get_size() / 2
	ok = ok and hidden.get_pixelv(mid + Vector2i(5, 5)).v < .04
	var dim := mid + Vector2i(-5, 5)
	ok = ok and hidden.get_pixelv(dim).v < restored.get_pixelv(dim).v
	chunks[0].set_tile(Vector2i.ZERO, 0)
	chunks[1].set_tile(Vector2i(31, 0), 0)
	view.refresh_tiles([Vector2i.ZERO, Vector2i.LEFT])
	var changed := await _capture()
	ok = ok and changed.get_data() == hidden.get_data()
	print("GROUND RESULT ", ok)
	quit(0 if ok else 1)
