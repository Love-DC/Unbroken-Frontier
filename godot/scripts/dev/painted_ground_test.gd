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


## Independent oracle for copied edges, including negative chunk coordinates.
func _valid_masks(view: View) -> bool:
	for coord in view._paint._pages:
		var page: Dictionary = view._paint._pages[coord]
		var mask: Image = page.image
		var known := 0
		for y in 34:
			for x in 34:
				var tile: Vector2i = coord * 32 + Vector2i(x - 1, y - 1)
				var row := view.rendered_atlas(tile)
				var expected := 0 if row < 0 or row == View.UNEXPLORED_ROW else row + 1
				if roundi(mask.get_pixel(x, y).r * 255.) != expected:
					push_error("Incorrect mask at %s in page %s" % [tile, coord])
					return false
				if expected > 0 and x > 0 and x < 33 and y > 0 and y < 33:
					known += 1
		if page.count != known:
			return false
	return true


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
	ok = ok and view._paint._pages[Vector2i.ZERO].count == 896 and _valid_masks(view)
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
	# One full unknown tile stays black. Feathering is strictly on the
	# known side, with the tile centre still at full brightness.
	for x in 32:
		for y in 32:
			ok = ok and hidden.get_pixelv(mid + Vector2i(x, y)).v < .04
	var rim := mid + Vector2i(34, 16)
	var inside := mid + Vector2i(48, 16)
	ok = ok and hidden.get_pixelv(rim).v < restored.get_pixelv(rim).v * .4
	ok = ok and hidden.get_pixelv(inside) == restored.get_pixelv(inside)
	var dim := mid + Vector2i(-5, 5)
	ok = ok and hidden.get_pixelv(dim).v < restored.get_pixelv(dim).v
	chunks[0].set_tile(Vector2i.ZERO, 0)
	chunks[1].set_tile(Vector2i(31, 0), 0)
	view.refresh_tiles([Vector2i.ZERO, Vector2i.LEFT])
	var changed := await _capture()
	ok = ok and changed.get_data() == hidden.get_data()
	ok = ok and _valid_masks(view)
	view.erase_chunk(chunks[0])
	await _capture()
	ok = ok and _valid_masks(view) and view._paint._pages.size() == 3
	view.apply_chunk(chunks[0])
	view.erase_chunk(chunks[1])
	view.apply_chunk(chunks[1])
	var rebound := await _capture()
	ok = ok and _valid_masks(view) and rebound.get_data() == hidden.get_data()
	print("GROUND RESULT ", ok)
	quit(0 if ok else 1)
