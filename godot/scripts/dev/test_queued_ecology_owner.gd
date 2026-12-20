extends SceneTree
const Stream = preload("res://scripts/world/chunk_streamer.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const Plants = preload("res://scripts/world/plant_types.gd")
var checks := 0
var fails := 0
func _initialize() -> void:
	call_deferred("run")
func ck(ok: bool, label: String) -> bool:
	checks += 1
	if not ok: fails += 1
	print(("PASS " if ok else "FAIL ") + label)
	return ok
func drain(stream: Stream) -> void:
	stream._tile_ops_last_frame = 0
	stream._applied_this_frame = 0
	stream._drain_one_op()
func run() -> void:
	var stream := Stream.new()
	var coord := Vector2i.ZERO
	var source: Object
	var ore := -1
	var food := -1
	for candidate: Vector2i in [Vector2i(-1,-4), Vector2i(-9,2), Vector2i(2,2), Vector2i(-3,2)]:
		var fresh: Object = Generator.generate(candidate)
		ore = -1
		food = -1
		for i in 1024:
			if ore < 0 and fresh.surface_ore_ids[i] != 0:
				ore = i
			if food < 0 and fresh.plant_type[i] != Plants.NONE and fresh.corruption[i] == 0 and fresh.plant_biomass[i] >= 2:
				food = i
		if ore >= 0 and food >= 0:
			source = fresh
			coord = candidate
			break
	if not ck(source != null, "naturally generated test chunk contains both ore and food"):
		stream.free()
		quit(2)
		return
	var key: String = Coords.chunk_key(coord)
	var origin: Vector2i = Coords.chunk_to_world_origin(coord)
	var ore_world := origin + Vector2i(ore % 32, int(ore / 32))
	var food_world := origin + Vector2i(food % 32, int(food / 32))
	stream._apply_chunk(source, coord, key)
	var original: Dictionary = stream.get_surface_ore_at(ore_world)
	var mined: Dictionary = stream.mine_surface_ore(ore_world)
	var expected: Dictionary = stream.get_surface_ore_at(ore_world)
	ck(mined.get("ok",false) and expected.remaining == original.remaining - 1, "native one-unit mining marks current owner")
	stream.set_drain_enabled(false)
	stream._queue_erase(key)
	ck(stream.is_chunk_erasing(coord) and not stream._active.has(key) and not stream._cached.has(key), "existing mined owner is queued for erase")
	var queued_apply := "--queued-apply" in OS.get_cmdline_user_args()
	if queued_apply:
		stream._ensure_chunk(coord,key)
		ck(stream._queued_keys.has(key) and stream._ops.size() == 1 and stream._ops[0].kind == "apply" and is_same(stream._ops[0].data,source), "camera return cancels erase and queues apply of already mined owner")
	var value: Object = stream._plant_history_source_for(coord)
	ck(not stream._cached.has(key) or is_same(stream._cached[key],source), "history read does not create a second writable owner")
	var animal_home: Object = Generator.generate(coord + Vector2i.LEFT)
	var grazed: bool = stream._fauna_graze_at(food_world,1.0,0.0,animal_home)
	var event_size: int = value.plant_history_events_in_time_order().size()
	var seq := -1
	if grazed and event_size > 0:
		seq = int(value.plant_history_events_in_time_order()[0].sequence)
	var staged_before: Array = stream.collect_modified_chunks().filter(func(chunk: Object) -> bool: return chunk.key == key)
	ck(grazed and seq > 0 and source.plant_history_events_in_time_order().size() == 1, "successful bite appends one event to the original queued owner")
	ck(staged_before.size() == 1 and is_same(staged_before[0],source), "before painting, staging sees the original queued owner exactly once")
	print("BEFORE_DRAIN: ore remaining saved=",expected.remaining," same_history=",is_same(source,value)," grazed=",grazed," history_events=",event_size," source_events=",source.plant_history_events_in_time_order().size()," sequence=",seq)
	stream.set_drain_enabled(true)
	drain(stream)
	stream._ensure_chunk(coord,key)
	drain(stream)
	var live: Object = stream._active.get(key)
	var hit: Dictionary = stream.get_surface_ore_at(ore_world)
	var live_events: Array = live.plant_history_events_in_time_order() if live != null else []
	var dirty_list := []
	for item in stream.collect_modified_chunks():
		if item.key == key: dirty_list.append(item)
	print("AFTER_LOAD: ore remaining=",hit.get("remaining",-1)," same_original=",is_same(source,live)," live_events=",live_events.size()," dirty_owners=",dirty_list.size())
	ck(live != null and hit == expected,"reloaded owner retains exact mined ore")
	ck(live_events.size() == 1 and int(live_events[0].sequence) == seq,"any successful bite retains exactly one history event across erase and load")
	ck(dirty_list.size() == 1 and is_same(dirty_list[0],live) and not stream._cached.has(key),"staging sees one dirty owner, the actual live owner")
	stream.free()
	print("UF841_QUEUED_", "APPLY " if queued_apply else "ERASE ",checks-fails,"/",checks)
	quit(int(fails > 0))
