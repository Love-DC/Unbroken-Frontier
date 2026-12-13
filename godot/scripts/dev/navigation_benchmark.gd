extends SceneTree

## Run the same file against both checkouts with --headless --path godot
## --script res://scripts/dev/navigation_benchmark.gd. Compare signatures first.
const Walk = preload("res://scripts/world/walkability.gd")
const Nav = preload("res://scripts/world/navigation_service.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const RUNS := 11


class ResidentChunks extends RefCounted:
	var chunks: Dictionary = {}

	func get_active_chunk(coord: Vector2i) -> Object:
		if not chunks.has(coord):
			chunks[coord] = Generator.generate(coord)
		return chunks[coord]


func _initialize() -> void:
	var walk := Walk.new()
	var nav := Nav.new()
	nav.configure(walk, 1024)
	var resident := ResidentChunks.new()
	for goal in [Vector2i(-48, -25), Vector2i(64, 12), Vector2i(-70, 48)]:
		walk.configure(resident, null, null)
		# Prime the resident chunks and use full generation as the reference.
		var expected := nav.find_path(Vector2i.ONE, goal)
		for source in ["resident", "unloaded"]:
			walk.configure(resident if source == "resident" else null, null, null)
			var samples: Array[int] = []
			for i in RUNS + 1:
				var start := Time.get_ticks_usec()
				var result := nav.find_path(Vector2i.ONE, goal)
				var elapsed := Time.get_ticks_usec() - start
				for field in ["status", "path", "cost", "expanded"]:
					if result[field] != expected[field]:
						push_error("navigation mismatch %s %s %s" % [goal, source, field])
						quit(1)
						return
				if i > 0:
					samples.append(elapsed)
			samples.sort()
			print("[NAV_BENCH] %s goal=%s %s expanded=%d path_hash=%d median_us=%d" % [
				source, goal, expected.status, expected.expanded, hash(expected.path),
				samples[RUNS >> 1]])
	quit(0)
