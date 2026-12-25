extends SceneTree
## Deterministic operation-count test. Records admission in the actual
## per-frame load path before any background generation is enqueued.

const Coords := preload("res://scripts/world/chunk_coords.gd")
const Bounds := preload("res://scripts/world/world_chunk_bounds.gd")

class Recorder:
	extends "res://scripts/world/chunk_streamer.gd"
	var seen: Array[String] = []

	func _enqueue(_coord: Vector2i, key: String) -> void:
		seen.append(key)

var _passed := 0
var _total := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	_total += 1
	_passed += int(ok)
	print("UF_CHUNK_CAMERA_KEYS %s %s" % ["PASS" if ok else "FAIL", label])


func _expected(center: Vector2i, b: Bounds.Finite = null) -> Array[String]:
	var keys: Array[String] = []
	for x in range(-3, 4):
		for y in range(-3, 4):
			var coord := center + Vector2i(x, y)
			if b == null or b.contains_chunk(coord):
				keys.append(Coords.chunk_key(coord))
	return keys


func _run() -> void:
	var streamer := Recorder.new()
	var camera := Camera2D.new()
	root.add_child(camera)
	streamer.set_camera(camera)
	camera.position = Vector2(48, 72)

	streamer._update_ranges(streamer._camera_chunk())
	var first := streamer._camera_load_keys(Vector2i.ZERO)
	_check(first.size() == 49 and streamer.seen == _expected(Vector2i.ZERO),
		"49 loads still considered in the original dx/dy order")
	streamer.seen.clear()

	camera.position = Vector2(318, 363)
	camera.zoom = Vector2(0.7, 0.7)
	streamer._update_ranges(streamer._camera_chunk())
	_check(is_same(first, streamer._camera_load_keys(Vector2i.ZERO)) and streamer.seen == _expected(Vector2i.ZERO),
		"same-chunk pan and zoom reuse the key table without suppressing admission retries")
	streamer.seen.clear()

	camera.position = Vector2(-1, 363)
	var negative := Vector2i(-1, 0)
	streamer._update_ranges(streamer._camera_chunk())
	var next := streamer._camera_load_keys(negative)
	_check(not is_same(first, next) and next.size() == 49 and streamer.seen == _expected(negative),
		"crossing past zero recalculates the correct negative chunk load square")
	streamer.seen.clear()

	var offscreen := Vector2i(40, 50)
	streamer.set_simulation_chunks([offscreen])
	streamer._update_ranges(streamer._camera_chunk())
	var with_pin := _expected(negative)
	with_pin.append(Coords.chunk_key(offscreen))
	_check(streamer.seen == with_pin and is_same(next, streamer._camera_load_keys(negative)),
		"new offscreen worker pin is still admitted after the same camera square")
	streamer.seen.clear()

	var finite: Bounds.Finite = Bounds.finite(Vector2i(-1, -1), Vector2i(1, 2)).bounds
	streamer.rebind_disk_provider(null, null, finite)
	streamer._update_ranges(streamer._camera_chunk())
	_check(streamer.seen == _expected(negative, finite) and is_same(next, streamer._camera_load_keys(negative)),
		"rebinding a finite world still filters all cached candidates and removes the old pin")

	camera.free()
	streamer.free()
	print("UF_CHUNK_CAMERA_KEYS passed=%d total=%d" % [_passed, _total])
	quit(0 if _passed == _total and _total == 5 else 1)
