extends SceneTree
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const Streamer = preload("res://scripts/world/chunk_streamer.gd")
const Save = preload("res://scripts/world/world_save.gd")

func _initialize() -> void:
	var streamer := Streamer.new(false)
	streamer.set_disk_provider(Save.new("memory_only_source"))
	var next := Save.new("memory_only_target")
	var active: Dictionary = streamer.get("_active")
	var regenerated := true
	var sample_usec: Array[int] = []
	for y in range(-3, 4):
		for x in range(-3, 4):
			var c := Vector2i(x, y)
			active[Coords.chunk_key(c)] = Generator.generate(c, Coords.SEED, {}, false)
	for trial in range(10):
		var start := Time.get_ticks_usec()
		var res: Dictionary = streamer.rebind_disk_provider(next)
		var elapsed := Time.get_ticks_usec() - start
		regenerated = regenerated and int(res.get("regenerated", -1)) == 49
		if trial > 0:
			sample_usec.append(elapsed)
	sample_usec.sort()
	streamer.free()
	print("UF_961 blocking_generate=%d n=%d p50_usec=%d min_usec=%d max_usec=%d" % [49 if regenerated else -1, sample_usec.size(), sample_usec[4], sample_usec[0], sample_usec[8]])
	quit(0 if regenerated else 1)
