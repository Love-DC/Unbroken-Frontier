extends SceneTree
const Stream = preload("res://scripts/world/chunk_streamer.gd")
const Chunk = preload("res://scripts/world/chunk_data.gd")
const Gen = preload("res://scripts/world/chunk_generator.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Fauna = preload("res://scripts/world/fauna_ecology.gd")
class Gate extends RefCounted:
	var accept := false
	var attempts := 0
	var held := {}
	func has_modified_chunk(k: String) -> bool:
		return held.has(k)
	func load_modified_chunk(k: String) -> Object:
		return held.get(k)
	func save_modified_chunk(c: Object) -> bool:
		attempts+=1
		if not accept: return false
		held[c.key]=c
		return true
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	var gated := Stream.new()
	var healthy := Stream.new()
	var gp := Gate.new()
	var hp := Gate.new()
	hp.accept=true
	gated.set_disk_provider(gp)
	healthy.set_disk_provider(hp)
	var home: Object
	for i in 64:
		var trial: Object=Gen.generate(Vector2i(i,0))
		Fauna.ensure_initialized(trial,0.0,Coords.SEED)
		if Fauna.count(trial)>0:
			home=trial
			break
	if home == null:
		print("no fauna fixture");quit(2);return
	var ref: Object=Gen.generate(home.coord)
	Fauna.ensure_initialized(ref,0.0,Coords.SEED)
	for stream: Object in [gated,healthy]:
		var own: Object=home if stream==gated else ref
		stream._active[own.key]=own
		var first: Object=Gen.generate(own.coord+Vector2i(-1,-1))
		first.plant_next_slice=100.0 if "--early" in OS.get_cmdline_user_args() else 0.0
		stream._active[first.key]=first
	var all_owners: Array=[]
	for i in Stream.CACHE_LIMIT:
		var d:=Chunk.new(Vector2i(1000+i,1000))
		d.set_tile(Vector2i.ZERO,5)
		gated._cache_chunk(d.key,d)
		all_owners.append(d)
	var original:=JSON.stringify(home.fauna_animals,"",true)
	var early: bool="--early" in OS.get_cmdline_user_args()
	var no_due: bool="--no-due" in OS.get_cmdline_user_args()
	var stats: Dictionary=gated._empty_fauna_stats(2)
	gated._tick_fauna_chunk(home,5.0 if no_due else 10.0,stats)
	var attempts_at_gate:=gp.attempts
	var waited: bool
	if early:
		waited = attempts_at_gate==0 and home.fauna_next_update==10.0 and int(stats.slices)==1 and int(stats.history_budget_deferred)==0
	else:
		waited = attempts_at_gate>0 and home.fauna_next_update==0.0 and JSON.stringify(home.fauna_animals,"",true)==original and int(stats.slices)==0 and int(stats.history_budget_deferred)==(0 if no_due else 1)
	var preserved: bool=true
	var dirty:=gated.collect_modified_chunks()
	for rec: Object in all_owners:
		preserved = preserved and dirty.has(rec)
	gp.accept=true
	await process_frame
	for stream: Object in [gated,healthy]:
		var own: Object=home if stream==gated else ref
		for i in 12:
			await process_frame
			var counts: Dictionary=stream._empty_fauna_stats(2)
			stream._tick_fauna_chunk(own,10.0,counts)
			if own.fauna_next_update==10.0: break
	var parity: bool=home.fauna_next_update==10.0 and ref.fauna_next_update==10.0 and JSON.stringify(home.fauna_animals,"",true)==JSON.stringify(ref.fauna_animals,"",true)
	var events_equal:=true
	for dy in range(-1,2):
		for dx in range(-1,2):
			var key:=Coords.chunk_key(home.coord+Vector2i(dx,dy))
			var a:Object=gated._streamed_ecology_owner(key)
			var b:Object=healthy._streamed_ecology_owner(key)
			if (a==null)!=(b==null) or (a!=null and JSON.stringify(a.plant_history_events_in_time_order(),"",true)!=JSON.stringify(b.plant_history_events_in_time_order(),"",true)):
				events_equal=false
	print("UF_LRU_FAUNA wait=",waited," retained=",preserved," parity=",parity," events=",events_equal," attempts=",attempts_at_gate," early=",early," no_due=",no_due," cursor=",home.fauna_next_update," sample=",home.coord)
	gated.free();healthy.free();quit(0 if waited and preserved and parity and events_equal else 1)
