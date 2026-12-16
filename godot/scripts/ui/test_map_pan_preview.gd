extends SceneTree

const Canvas = preload("res://scripts/ui/world_map_canvas.gd")
var checks := 0
var failed := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		printerr("FAIL: " + label)

func _run() -> void:
	for dimensions: Vector2 in [Vector2(1280, 720), Vector2(900, 600)]:
		var map := Canvas.new()
		root.add_child(map)
		map.size = dimensions * 0.6
		map.bind_memory(null, Vector2i.ZERO)
		map.change_zoom(1)
		while map.step_render() > 0:
			pass
		var stable: ImageTexture = map.get("_texture")
		var first := map.bounds().position
		var down := InputEventMouseButton.new()
		down.button_index = MOUSE_BUTTON_RIGHT
		down.pressed = true
		map._gui_input(down)
		var motion := InputEventMouseMotion.new()
		motion.relative = Vector2(12, 7)
		for i in range(4):
			map._gui_input(motion)
			_check(map.get("_texture") == stable and stable != null, "panning retains previously rendered map")
			_check(map.step_render() <= 4096, "panning preserves render budget")
		_check(first != map.bounds().position, "drag moves map bounds")
		while map.step_render() > 0:
			pass
		_check(map.get("_texture") != null and map.get("_texture") != stable, "completed pan publishes new texture")
		map.change_zoom(-1)
		_check(map.get("_texture") == null, "zoom discards incompatible previous scale")
		map.free()
	print("MAP_PAN: ", checks - failed, "/", checks)
	quit(0 if failed == 0 else 1)
