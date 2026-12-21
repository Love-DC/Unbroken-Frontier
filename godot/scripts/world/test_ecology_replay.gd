extends SceneTree

const Chunk := preload("res://scripts/world/chunk_data.gd")
const Streamer := preload("res://scripts/world/chunk_streamer.gd")
const Plants := preload("res://scripts/world/plant_ecology.gd")
const Types := preload("res://scripts/world/plant_types.gd")
const Archive := preload("res://scripts/world/plant_history_archive_source.gd")
const View := preload("res://scripts/world/plant_history_view.gd")

var failures := 0


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		print("[FAIL] ", label)


func _initialize() -> void:
	var streamer := Streamer.new()
	for count in [256, 16384]:
		_bench(streamer, count)
	streamer.free()
	# Seed 30 samples the grass cell (0, 9) beside the only mature plant.
	for bite_time in [19.0, 20.0, 21.0]:
		_check(_spread(30, 288, bite_time) == (bite_time >= 20.0),
			"cross-chunk seed at 20, graze at %s" % bite_time)
	_long_clock()
	_archive()
	print("failures=", failures)
	quit(int(failures > 0))


func _spread(seed_value: int, idx: int, bite_time: float) -> bool:
	var source := Chunk.new()
	var target := Chunk.new(Vector2i.RIGHT)
	var edge := idx + 31
	source.tiles[edge] = Types.TERRAIN_GRASS
	source.plant_type[edge] = Types.WILD
	source.plant_flags[edge] = Types.FLAG_ROOTS
	source.plant_biomass[edge] = Types.max_biomass(Types.WILD)
	target.tiles[idx] = Types.TERRAIN_GRASS
	source.record_plant_history_event(bite_time, edge, Plants.HISTORY_GRAZE,
		Types.max_biomass(Types.WILD), false)
	var view := View.new(seed_value, false)
	view.add_chunk(source)
	view.add_chunk(target)
	view.begin_tick()
	view.advance_to(20.0)
	var remaining: float = view.snapshot(source.coord).plant_biomass[edge]
	_check((remaining < Types.mature_biomass(Types.WILD)) == (bite_time <= 20.0),
		"bite visibility at 20")
	var seeded: bool = view.snapshot(target.coord).plant_type[idx] == Types.WILD
	for boundary in [40.0, 60.0]:
		view.begin_tick(1)
		view.advance_to(boundary)
	var restored := Chunk.new()
	restored.tiles = source.tiles.duplicate()
	_check(restored.deserialize_ecology(source.serialize_ecology()), "reload edge")
	var jump := View.new(seed_value, false)
	jump.add_chunk(target)
	jump.add_chunk(restored)
	jump.begin_tick(3)
	_check(jump.advance_to(60.0, 3) == 3, "three slices after reload")
	for coord in [source.coord, target.coord]:
		_check(Plants.signature(view.snapshot(coord)) == Plants.signature(jump.snapshot(coord)),
			"step vs reload and jump at %s" % coord)
	return seeded


func _bench(streamer: Streamer, count: int) -> void:
	var data := Chunk.new()
	for i in count:
		data.record_plant_history_event(i, 0, Plants.HISTORY_GRAZE, 1.0)
	_check(streamer._fauna_history_gate_allows_live(data, count), "latest")
	var samples: Array[int] = []
	for trial in 21:
		var start := Time.get_ticks_usec()
		for j in 16:
			streamer._fauna_history_gate_allows_live(data, count)
		samples.append(Time.get_ticks_usec() - start)
	samples.sort()
	print("events=", count, " median_us_16=", samples[10])
	_check(not streamer._fauna_history_gate_allows_live(data, count - 2), "past")
	data.record_plant_history_event(4.0, 0, Plants.HISTORY_GRAZE, 1.0, false)
	data.record_plant_history_event(2.0, 0, Plants.HISTORY_GRAZE, 1.0, false)
	data.mark_plant_history_projection_applied(2.0)
	_check(data.has_unapplied_plant_history_events(), "partial checkpoint")
	data.mark_plant_history_projection_applied(4.0)
	_check(streamer._fauna_history_gate_allows_live(data, count), "checkpoint")
	data.commit_plant_history_archive(null, "")
	_check(streamer._fauna_history_gate_allows_live(data, 0), "flush")


func _archive() -> void:
	var archive := Archive.new()
	var pages := []
	for i in 2048:
		pages.append({"count": 1, "max_applied_time": float(i), "max_unapplied_time": -1.0})
	var manifest := {"version": 3, "chunks": {"a": {"count": pages.size(), "pages": pages}}}
	_check(archive.replace_manifest(manifest), "manifest")
	var samples: Array[int] = []
	for trial in 21:
		var start := Time.get_ticks_usec()
		for j in 16:
			archive.has_unapplied_events("a", -1.0)
			archive.has_applied_event_after("a", 2047.0, -1.0)
		samples.append(Time.get_ticks_usec() - start)
	samples.sort()
	print("pages=2048 median_us_16=", samples[10])
	_check(archive.has_applied_event_after("a", 2046.0, -1.0), "archived past")
	pages.back()["max_applied_time"] = -1.0
	pages.back()["max_unapplied_time"] = 2047.0
	_check(archive.replace_manifest(manifest), "new generation")
	_check(not archive.has_applied_event_after("a", 2046.0, -1.0), "old generation dropped")
	_check(archive.has_unapplied_events("a", 2046.0), "pending page")
	_check(not archive.has_unapplied_events("a", 2047.0), "checkpoint overlay")


func _long_clock() -> void:
	var data := Chunk.new()
	data.record_plant_history_event(1000002.0, 0, Plants.HISTORY_GRAZE, 1.0)
	data.record_plant_history_event(1000000.0, 0, Plants.HISTORY_GRAZE, 1.0, false)
	data.record_plant_history_event(1000000.0, 0, Plants.HISTORY_GRAZE, 1.0, false)
	var ordered := data.plant_history_events_in_time_order()
	_check(ordered[0].sequence == 2 and ordered[1].sequence == 3 and ordered[2].sequence == 1,
		"late bites sorted by time then sequence at 1M seconds")
	_check_page(ordered)
	var restored := Chunk.new()
	_check(restored.deserialize_ecology(data.serialize_ecology()), "reload")
	_check(restored.has_applied_plant_history_event_after(1000001.0), "reload future")
	_check(restored.has_unapplied_plant_history_events(), "reload pending")
	var origin := Chunk.new()
	origin.set_plant_history_event_source(restored)
	_check(origin.has_unapplied_plant_history_events(), "origin pending")
	restored.mark_plant_history_projection_applied(1000000.0)
	_check(not origin.has_unapplied_plant_history_events(), "origin checkpoint")
	restored.plant_history_events.clear()
	_check(not restored.has_applied_plant_history_event_after(0.0), "in-place clear")
	restored.plant_history_events = data.plant_history_events.duplicate(true)
	_check(restored.has_unapplied_plant_history_events(), "replace journal")
	restored.reset_ecology()
	_check(not restored.has_applied_plant_history_event_after(0.0), "reset")


func _check_page(ordered: Array) -> void:
	var name := "test_replay_%s_%s.bin" % [OS.get_process_id(), Time.get_ticks_usec()]
	var path := "user://" + name
	var file := FileAccess.open_compressed(path, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	_check(file != null, "open temporary page")
	if file == null:
		return
	file.store_var(ordered)
	file.close()
	var archive := Archive.new(ProjectSettings.globalize_path("user://"))
	var page := {"file": name, "count": 3, "max_applied_time": 1000002.0,
		"max_unapplied_time": 1000000.0}
	_check(archive.replace_manifest({"version": 3,
		"chunks": {"a": {"count": 3, "pages": [page]}}}), "page index")
	_check(archive.upper_bound("a", 1000000.0, 3) == 2, "resume before later time")
	_check(archive.event_at("a", 2).get("sequence") == 1, "page read")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
