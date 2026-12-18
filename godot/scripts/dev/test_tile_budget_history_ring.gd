extends SceneTree

const Streamer := preload("res://scripts/world/chunk_streamer.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if OS.get_name() != "Windows":
		quit(2)
		return
	var stream := Streamer.new()
	stream.call("_record_frame_ops", 11)
	stream.call("_record_frame_ops", 23)
	var short_stats: Dictionary = stream.get_tile_ops_stats()
	var short_samples: Array = short_stats["per_frame"]
	var short_ok: bool = short_stats["frames_recorded"] == 2 and short_samples == [11, 23]
	short_samples[0] = 99
	var detached: bool = stream.get_tile_ops_stats()["per_frame"] == [11, 23]
	stream.reset_tile_ops_stats()
	for i in 8195:
		stream.call("_record_frame_ops", i)
	var wrapped: Dictionary = stream.get_tile_ops_stats()
	var samples: Array = wrapped["per_frame"]
	var order_ok: bool = samples.size() == 8192
	for i in samples.size():
		order_ok = order_ok and samples[i] == i + 3
	stream.call("_record_frame_ops", 8195)
	detached = detached and samples.front() == 3 and samples.back() == 8194
	stream.reset_tile_ops_stats()
	stream.call("_record_frame_ops", 44)
	var reset_stats: Dictionary = stream.get_tile_ops_stats()
	var reset_ok: bool = reset_stats["frames_recorded"] == 1 and reset_stats["per_frame"] == [44]
	var kept: int = int(wrapped["frames_recorded"])
	print("UF_TILE_BUDGET_RING short=%d kept=%d order=%d detached=%d reset=%d" % [int(short_ok), kept, int(order_ok), int(detached), int(reset_ok)])
	stream.free()
	quit(0 if short_ok and kept == 8192 and order_ok and detached and reset_ok else 1)
