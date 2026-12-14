extends SceneTree

## GPU test with one vein at the centre of the viewport, no other overlays.
const Ore = preload("res://scripts/world/ore_view.gd")
const Data = preload("res://scripts/world/chunk_data.gd")
const Types = preload("res://scripts/world/surface_ore.gd")

class Fog:
	var state := 2

	func get_state(_tile: Vector2i) -> int:
		return state

	func get_remembered_ore(_tile: Vector2i) -> Dictionary:
		return {"ore_id": Types.ORE_IRON, "ore_remaining": 1,
			"ground_id": Types.ORE_COPPER, "ground_count": 1}


func _initialize() -> void:
	_run.call_deferred()


func _capture() -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	var screen := root.get_texture().get_image()
	return screen.get_region(Rect2i(screen.get_size() / 2 - Vector2i(24, 24), Vector2i(48, 48)))


func _copper_count(img: Image) -> int:
	var count := 0
	for y in range(24, 48):
		for x in range(24, 48):
			var c := img.get_pixel(x, y)
			if c.r > .6 and c.r > c.g * 1.35 and c.g > c.b * 1.5:
				count += 1
	return count


func _run() -> void:
	var v := Ore.new()
	v.painted_ore = true
	root.add_child(v)
	var camera := Camera2D.new()
	camera.position = Vector2(8, 8)
	camera.zoom = Vector2(3, 3)
	root.add_child(camera)
	var fog := Fog.new()
	v.set_fog_state(fog)
	var data := Data.new()
	var p := Vector2i.ZERO
	var empty := await _capture()
	var ok := data.set_surface_ore(p, Types.ORE_IRON, 2)
	v.apply_chunk(data)
	var iron := await _capture()
	ok = ok and iron.get_data() != empty.get_data()
	ok = ok and data.add_ground_items(p, "ore.copper", 1).ok
	v.refresh_tile(p)
	var both := await _capture()
	ok = ok and _copper_count(both) > _copper_count(iron) + 10
	ok = ok and v.rendered_ore_atlas(p) == Ore.KIND_IRON_BOTH
	fog.state = 1
	v.refresh_tile(p)
	var memory := await _capture()
	ok = ok and memory.get_data() != both.get_data() and memory.get_data() != empty.get_data()
	data.set_surface_ore(p, Types.ORE_NONE, 0)
	v.refresh_tile(p)
	var hidden := await _capture()
	ok = ok and hidden.get_data() == memory.get_data()
	fog.state = 2
	v.refresh_tile(p)
	var pile := await _capture()
	ok = ok and _copper_count(pile) > 10 and pile.get_data() != both.get_data()
	fog.state = 0
	v.refresh_tile(p)
	var unknown := await _capture()
	ok = ok and unknown.get_data() == empty.get_data()
	print("ORE GPU RESULT ", ok)
	quit(0 if ok else 1)
