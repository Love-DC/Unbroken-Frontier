extends SceneTree

const Stream = preload("res://scripts/world/chunk_streamer.gd")
const Rules = preload("res://scripts/world/world_chunk_bounds.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")

var checks := 0
var failed := 0


class PageProvider extends RefCounted:
	var pages: Dictionary = {}
	var lookup: Array[String] = []
	var reads: Array[String] = []
	var writes: Array[String] = []

	func has_modified_chunk(key: String) -> bool:
		lookup.append(key)
		return pages.has(key)

	func load_modified_chunk(key: String) -> Object:
		reads.append(key)
		return pages.get(key)

	func save_modified_chunk(data: Object) -> bool:
		writes.append(data.key)
		return true


func expect(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		printerr("FAIL: ", label)


func _initialize() -> void:
	run.call_deferred()


func settle(stream: Node, expected: int) -> bool:
	# The generator runs on worker threads. A fixed simulation frame rate
	# can exhaust a frame counter before those threads have had 4.2 seconds.
	var deadline := Time.get_ticks_msec() + 4200
	while Time.get_ticks_msec() < deadline:
		var stats: Dictionary = stream.get_debug_stats()
		if stats.active_chunks == expected and stats.pending_chunks == 0 and stats.op_queue_size == 0:
			return true
		await create_timer(0.01).timeout
	return false


func run() -> void:
	var near := Vector2i(-1, -1)
	var out := Vector2i(1, 0)
	var pending_out := Vector2i(2, 2)
	var out_key := Coords.chunk_key(out)
	var provider := PageProvider.new()
	provider.pages[out_key] = Generator.generate(out)
	provider.pages[out_key].modified = true
	var stream := Stream.new()
	root.add_child(stream)
	stream.set_process(false)
	stream.set_disk_provider(provider)
	stream.set_simulation_chunks([out])
	stream.call("_ensure_chunk", out, out_key)
	stream.call("_process", 0.0)
	expect(stream.get_active_chunk(out) == provider.pages[out_key] and provider.reads == [out_key],
		"default infinite restores exact stored page")
	var before: int = int(stream.get_debug_stats().generation_epoch)
	expect(int(stream.get_debug_stats().pending_chunks) > 0, "real worker tasks still pending during transition")

	var finite: Rules.Finite = Rules.finite(Vector2i(-1, -1), Vector2i(1, 1)).bounds
	var target := PageProvider.new()
	target.pages[out_key] = provider.pages[out_key]
	var rebound: Dictionary = stream.rebind_disk_provider(target, false, finite)
	expect(rebound.get("dropped_outside_bounds") == 1 and not stream.is_chunk_active(out)
		and int(stream.get_debug_stats().generation_epoch) == before + 1, "finite rebind evicts old exterior and invalidates workers")
	expect(not stream.is_pinned_chunk(out) and provider.reads == [out_key]
		and provider.writes == [out_key] and rebound.preserved_to_previous_session == 1,
		"drop exterior pin, stage old dirty page only to its original provider")
	stream.set_simulation_chunks([out, near])
	expect(stream.pinned_chunk_count() == 1 and stream.is_pinned_chunk(near),
		"new exterior pins ignored before schedule")
	expect(stream.call("_resolve_chunk_data", out) == null and stream.call("_resolve_chunk_data", pending_out) == null,
		"out-of-bounds synchronous requests do not restore or generate")
	var sync_inside: Object = stream.call("_resolve_chunk_data", near)
	var expected: Object = Generator.generate(near, Coords.SEED, {}, false)
	expect(sync_inside != null and sync_inside.serialize() == expected.serialize(), "in-bounds synchronous generation keeps selected corruption policy")
	var tile := Coords.chunk_to_world_origin(out)
	var near_cross := tile - Vector2i(1, 0)
	var lookup_count := target.lookup.size()
	var mutation: Dictionary = stream.corrupt_area(near_cross, 1, 1.0)
	expect(not mutation.ok and mutation.reason == "world_boundary" and target.lookup.size() == lookup_count,
		"edge-crossing sync write is rejected atomically, not a missing page")
	expect(stream.plant_cell_anywhere(tile).species == 0 and stream.tree_cell_anywhere(tile).tree_id == 0
		and stream.call("_plant_history_source_for", out) == null and stream.debug_ecology_origin(out) == null,
		"direct exterior plant/tree/history source does not fetch saved page")
	stream.set_process(true)
	expect(await settle(stream, 4), "real worker stream loads exactly the 2x2 finite edge ring")
	for y in range(-1, 1):
		for x in range(-1, 1):
			expect(stream.is_chunk_active(Vector2i(x, y)), "inside ring chunk becomes resident")
	var details: Dictionary = stream.get_debug_stats()
	expect(int(details.stale_results_dropped) > 0 and not stream.is_chunk_active(out) and not stream.is_chunk_active(pending_out),
		"late old worker results cannot resurrect exterior chunks")
	var outside_lookup := false
	for key in target.lookup:
		var pieces := key.split(",")
		outside_lookup = outside_lookup or not finite.contains_chunk(Vector2i(int(pieces[0]), int(pieces[1])))
	expect(not outside_lookup and target.reads.is_empty() and target.writes.is_empty(),
		"no outside has/load/save reaches finite provider")
	print("FINITE active=", details.active_chunks, " stale=", details.stale_results_dropped, " reads=", target.reads.size())

	stream.rebind_disk_provider(target, false)
	expect(await settle(stream, 49), "return to infinite reloads the entire default radius")
	expect(stream.get_active_chunk(out) == provider.pages[out_key] and target.reads == [out_key], "same exterior coordinate restores exact page after returning to infinite")
	expect(stream.is_chunk_active(pending_out), "ordinary exterior workers load again")
	print("INFINITE active=", stream.get_debug_stats().active_chunks, " restored=", target.reads)
	stream.free()
	print("Finite streamer: %d/%d" % [checks - failed, checks])
	quit(0 if failed == 0 else 1)
