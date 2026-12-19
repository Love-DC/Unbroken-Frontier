extends SceneTree

const Canvas = preload("res://scripts/ui/world_map_canvas.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
var checks: int = 0

class CountingMemory extends RefCounted:
	var first := Vector2i.ZERO
	var reads: int = 0

	func get_state(tile: Vector2i) -> int:
		if reads == 0:
			first = tile
		reads += 1
		return Memory.UNEXPLORED


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var canvas := Canvas.new()
	root.add_child(canvas)
	canvas.size = Vector2(512.0, 512.0)
	canvas.set_process(false)
	var memory := CountingMemory.new()
	canvas.bind_memory(memory, Vector2i.ZERO)
	canvas.change_zoom(1)
	var last_center := Vector2i(517, -267)
	for i in range(12):
		canvas.set_center(last_center - Vector2i(11 - i, 0))
	var first_tile := last_center - Vector2i(128, 128)
	_check(canvas.span() == 256 and canvas.bounds().position == first_tile
		and canvas.tile_at(Vector2(256.0, 256.0)) == last_center)
	_check(canvas.get("_image") == null and canvas.get("_texture") == null
		and memory.reads == 0 and canvas.get_node("MapUpdatingStatus").visible)
	_check(canvas.step_render(0) == 0 and canvas.get("_image") == null and memory.reads == 0)
	_check(canvas.step_render(1) == 1 and memory.reads == 1
		and memory.first == first_tile and canvas.get("_texture") == null)
	for i in range(16):
		canvas.step_render()
	var previous: Object = canvas.get("_texture")
	_check(memory.reads == 256 * 256 and previous != null
		and not canvas.get_node("MapUpdatingStatus").visible)
	canvas._process(1.0)
	_check(canvas.get("_image") == null and canvas.get("_texture") == previous
		and not canvas.get_node("MapUpdatingStatus").visible)
	canvas.set_center(last_center + Vector2i(1, 0))
	_check(canvas.get("_image") == null and canvas.get("_texture") == null
		and canvas.get_node("MapUpdatingStatus").visible)
	canvas.unbind_memory()
	_check(canvas.step_render() == 0 and canvas.get("_image") == null
		and not canvas.get_node("MapUpdatingStatus").visible)
	print("UF_MAP_LAZY_PAN_RASTER checks=%d/8" % checks)
	quit(0 if checks == 8 else 1)


func _check(ok: bool) -> void:
	if ok:
		checks += 1
