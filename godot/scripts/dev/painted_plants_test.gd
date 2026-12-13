extends SceneTree

## Run with the Compatibility renderer and a window, like painted_ground_test.
const View = preload("res://scripts/world/plant_view.gd")
const Data = preload("res://scripts/world/chunk_data.gd")
const Ecology = preload("res://scripts/world/plant_ecology.gd")
const Types = preload("res://scripts/world/plant_types.gd")

class Fog:
	var state := 2

	func get_state(_tile: Vector2i) -> int:
		return state

	func get_remembered_plant(_tile: Vector2i) -> Dictionary:
		return {"known": true, "species": Types.BERRY_BUSH, "mature": true}


func _initialize() -> void:
	_run.call_deferred()


func _frame() -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	var screen := root.get_texture().get_image()
	return screen.get_region(Rect2i(screen.get_size() / 2 - Vector2i(24, 24), Vector2i(48, 48)))


func _red_pixels(img: Image) -> int:
	var count := 0
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.r > .4 and c.r > 1.6 * maxf(c.g, c.b):
				count += 1
	return count


func _run() -> void:
	var view := View.new()
	view.painted_plants = true
	root.add_child(view)
	var camera := Camera2D.new()
	camera.position = Vector2(8, 8)
	root.add_child(camera)
	var fog := Fog.new()
	view.set_fog_state(fog)
	var data := Data.new()
	var tile := Vector2i.ZERO
	data.plant_type[0] = Types.BERRY_BUSH
	data.plant_biomass[0] = Types.max_biomass(Types.BERRY_BUSH)
	var empty := await _frame()
	view.apply_chunk(data)
	var ok := true
	for zoom in [.5, 1., 3.]:
		camera.zoom = Vector2.ONE * zoom
		var pixels := _red_pixels(await _frame())
		print("zoom=", zoom, " red=", pixels)
		ok = ok and pixels > 0
	fog.state = 1
	view.refresh_tile(tile)
	var memory := await _frame()
	ok = ok and memory.get_data() != empty.get_data() and _red_pixels(memory) == 0
	var cut := Ecology.harvest(data, tile, 16., 1.)
	ok = ok and cut.ok and not data.is_plant_mature(tile)
	view.refresh_tile(tile)
	var hidden := await _frame()
	ok = ok and hidden.get_data() == memory.get_data()
	fog.state = 2
	view.refresh_tile(tile)
	var young := await _frame()
	ok = ok and young.get_data() != empty.get_data() and _red_pixels(young) == 0
	fog.state = 0
	view.refresh_tile(tile)
	var unknown := await _frame()
	ok = ok and unknown.get_data() == empty.get_data()
	print("PLANTS RESULT ", ok)
	quit(0 if ok else 1)
