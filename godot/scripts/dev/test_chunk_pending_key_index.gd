extends SceneTree
## Controlled real camera-chunk queue/cost probe. It measures membership
## operations, not renderer timings or FPS, and never opens a saved world.
const Coords := preload("res://scripts/world/chunk_coords.gd")

class CountedStreamer extends "res://scripts/world/chunk_streamer.gd":
	var index_probes := 0
	var former_entries := 0
	var equal := true

	func _is_pending_key(key: String) -> bool:
		var actual: bool = super._is_pending_key(key)
		index_probes += 1
		var former := false
		for info: Dictionary in _pending.values():
			former_entries += 1
			if str(info.get("key", "")) == key:
				former = true
				break
		equal = equal and actual == former
		return actual

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var native_windows := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if native_windows else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or home != home.simplify_path() or not home.get_file().begins_with("uf-chunk-pending-") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var streamer := CountedStreamer.new()
	var camera := Camera2D.new()
	root.add_child(camera)
	streamer.set_camera(camera)
	root.add_child(streamer)
	streamer.set_process(false)
	var start: Vector2i = streamer._camera_chunk()
	streamer._update_ranges(start)
	# Repeat the old and new membership queries on identical live pending
	# records. Don't poll during this controlled crossing, so worker speed
	# cannot change the workload between old scan and new index.
	camera.position.x = float(Coords.TILE_SIZE * Coords.CHUNK_SIZE + 1)
	var crossed: Vector2i = streamer._camera_chunk()
	for _i in 3:
		streamer._update_ranges(crossed)
	var index_count: int = streamer.index_probes
	var scan_count: int = streamer.former_entries
	var queue_count: int = streamer._pending.size()
	var queue_ok := queue_count > 0 and crossed == start + Vector2i.RIGHT and streamer.equal
	for _i in 120:
		streamer._poll_one_completed()
		if streamer._pending.size() < queue_count:
			break
		await create_timer(0.025).timeout
	streamer._drain_one_op()
	var completion_ok: bool = streamer._pending.size() == queue_count - 1 and not streamer.active_chunk_keys().is_empty()
	for key: String in streamer._pending_by_key:
		completion_ok = completion_ok and streamer._is_pending_key(key)
	completion_ok = completion_ok and streamer.equal and streamer._pending_by_key.size() == streamer._pending.size()
	# Rebinding leaves outstanding workers queued under the old epoch. Their
	# keys must stay in the index until the worker is actually drained.
	var pending_before_rebind: int = streamer._pending.size()
	var dropped_before: int = streamer._stale_results_dropped
	streamer.rebind_disk_provider(null)
	var stale_ok: bool = pending_before_rebind > 0 and streamer._pending_by_key.size() == pending_before_rebind
	streamer._polled_this_frame = 0
	for _i in 120:
		streamer._poll_one_completed()
		if streamer._pending.size() < pending_before_rebind:
			break
		await create_timer(0.025).timeout
	stale_ok = stale_ok and streamer._stale_results_dropped == dropped_before + 1 \
		and streamer._pending_by_key.size() == pending_before_rebind - 1
	# Join remaining bounded, read-only generator tasks before exit.
	for task in streamer._pending.keys():
		WorkerThreadPool.wait_for_task_completion(int(task))
	print("UF_CHUNK_PENDING_INDEX legacy_entries=%d index_probes=%d crossing=%d completion=%d stale=%d" % [
		scan_count, index_count, int(queue_ok), int(completion_ok), int(stale_ok)])
	quit(0 if queue_ok and completion_ok and stale_ok and scan_count > index_count else 1)
