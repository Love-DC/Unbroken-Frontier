extends SceneTree
const Stream = preload("res://scripts/world/chunk_streamer.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")

func _initialize() -> void:
	run.call_deferred()

func tail(xs: Array) -> Array:
	xs = xs.duplicate()
	xs.sort()
	return [xs[ceili(xs.size()*0.95)-1], xs.back()]

func generated(stream: Stream, coord: Vector2i) -> bool:
	var key := Coords.chunk_key(coord)
	stream._enqueue(coord, key)
	if stream._pending.size() != 1:
		return false
	var task_id: int = stream._pending.keys()[0]
	for n in 3000:
		if WorkerThreadPool.is_task_completed(task_id):
			break
		await create_timer(0.001).timeout
	if not WorkerThreadPool.is_task_completed(task_id):
		return false
	stream._polled_this_frame = 0
	stream._applied_this_frame = 0
	stream._tile_ops_last_frame = 0
	stream._poll_one_completed()
	stream._drain_one_op()
	return stream._active.has(key)

func run() -> void:
	var stream := Stream.new()
	var loaded := []
	for y in range(-3,4):
		for x in range(-3,4):
			var start := Time.get_ticks_usec()
			if not await generated(stream,Vector2i(x,y)):
				printerr("WORKER REJECT ", Vector2i(x,y))
				stream.free()
				quit(2)
				return
			loaded.append(Time.get_ticks_usec()-start)
	var startup_cached := stream._ecology_baseline_cache.size()
	var trace := []
	var all_us := []
	var fa_us := []
	var last_pos := {}
	for i in range(1,55):
		var start := Time.get_ticks_usec()
		var at := i * 0.25
		var eco := stream.update_ecology(at)
		var mid := Time.get_ticks_usec()
		var fauna := stream.update_fauna(at)
		var finish := Time.get_ticks_usec()
		all_us.append(finish-start)
		fa_us.append(finish-mid)
		trace.append([eco, fauna])
		last_pos[i] = [(finish-start), (finish-mid), (mid-start)]
	var keys := stream._active.keys()
	keys.sort()
	var final := []
	var events := []
	for k in keys:
		final.append(JSON.stringify(stream._active[k].serialize()).sha256_text())
		events.append(stream._active[k].plant_history_events_in_time_order())
	stream.free()
	print("STATE ",JSON.stringify({"trace":JSON.stringify(trace).sha256_text(),"end":JSON.stringify(final).sha256_text(),"events":JSON.stringify(events).sha256_text(),"ticks":trace.size(),"chunks":keys.size()}))
	print("TIME us startup_cached=", startup_cached, " full tick p95/peak=",tail(all_us),
		" fauna p95/peak=", tail(fa_us), " tick46 whole/fauna/eco=", last_pos[46],
		" tick49 whole/fauna/eco=", last_pos[49])
	quit()
