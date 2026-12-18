extends SceneTree
## Isolated native CanvasItem redraw check; it does not measure FPS.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Canvas := preload("res://scripts/ui/world_map_canvas.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")
const REPEATS := 8
var draws := 0

func _initialize() -> void:
	run.call_deferred()

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func count_draw() -> void:
	draws += 1

func run() -> void:
	if not Guard.exact_native_window("uf-map-marker-redraw") or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var map := Canvas.new()
	map.size = Vector2(600, 420)
	root.add_child(map)
	map.set_process(false)
	var memory := Memory.new()
	memory.mark_visible(Vector2i.ZERO, 0)
	map.bind_memory(memory, Vector2i.ZERO)
	for _i in 5:
		map.step_render()
	var resident_tiles: Array[Vector2i] = [Vector2i(1, 1)]
	map.set_markers(Vector2i.ZERO, resident_tiles)
	map.draw.connect(count_draw)
	await frames(3)
	draws = 0
	# Reproduce the former unconditional marker-triggered redraw exactly,
	# without modifying Godot's renderer or measuring wall-clock timing.
	for _i in REPEATS:
		map.queue_redraw()
		await frames(3)
	var old_draws := draws
	draws = 0
	for _i in REPEATS:
		var same: Array[Vector2i] = resident_tiles.duplicate()
		map.set_markers(Vector2i.ZERO, same)
		await frames(3)
	var unchanged := draws
	map.set_markers(Vector2i.RIGHT, resident_tiles)
	await frames(3)
	var camera_changed := draws
	resident_tiles.append(Vector2i(2, 2))
	map.set_markers(Vector2i.RIGHT, resident_tiles)
	await frames(3)
	var roster_changed := draws - camera_changed
	print("UF_MAP_MARKER_REDRAW baseline=%d unchanged=%d camera=%d roster=%d" % [old_draws, unchanged, camera_changed, roster_changed])
	quit(0 if old_draws == REPEATS and unchanged == 0 and camera_changed == 1 and roster_changed == 1 else 1)
