extends SceneTree

## Windowed, --disable-vsync. Isolates pose rendering, no navigation, AI or HUD.
const Worker = preload("res://scripts/dev/colonist.gd")
const Atlas = preload("res://assets/art/colonists/frontier_worker.png")
const Light = preload("res://assets/art/colonists/worker_light.gdshader")
var people: Array[Worker] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1280, 720)
	var camera := Camera2D.new()
	camera.zoom = Vector2(2, 2)
	root.add_child(camera)
	var mat := ShaderMaterial.new()
	mat.shader = Light
	for i in 512:
		var worker := Worker.new()
		worker.worker_atlas = Atlas
		root.add_child(worker)
		worker.position = Vector2((i % 32) * 20 - 310, (i / 32) * 22 - 165)
		worker.has_move_target = true
		people.append(worker)
	# Reverse the order after the first pair to expose warm-up effects.
	for run in 6:
		var enabled: bool = [false, true, true, false, false, true][run]
		var hauling := run >= 4
		if run == 4:
			for n in range(0, people.size(), 4):
				people[n].set_cargo_visual("ore.iron", 1)
		for worker in people:
			worker.set_worker_light(mat if enabled else null)
		var samples: Array[int] = []
		for i in 180:
			var start := Time.get_ticks_usec()
			if enabled:
				mat.set_shader_parameter("sun", Vector2(.3 * sin(i * .025), 1.))
			for worker in people:
				worker._update_animation(.016, 1.)
			await RenderingServer.frame_post_draw
			if i >= 30:
				samples.append(Time.get_ticks_usec() - start)
		samples.sort()
		var draws := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
		var img := root.get_texture().get_image()
		# Count a body pixel per grid cell to catch offscreen/empty fixtures.
		var seen := 0
		for index in people.size():
			var centre := Vector2i(20 + (index % 32) * 40, 30 + (index / 32) * 44)
			if img.get_pixelv(centre) != img.get_pixel(5, 5):
				seen += 1
		if seen != people.size() or draws < 1:
			push_error("Invalid rendering sample: %d visible, %d draws" % [seen, draws])
			quit(1)
			return
		print("workers=512 hauling=%s shadow=%s n=%d median_us=%d p95_us=%d draws=%d" % [
			hauling, enabled, samples.size(), samples[75], samples[142], draws])
	quit()
