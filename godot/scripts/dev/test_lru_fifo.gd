extends SceneTree
const Stream=preload("res://scripts/world/chunk_streamer.gd")
const Chunk=preload("res://scripts/world/chunk_data.gd")
class Gate extends RefCounted:
	var accept:=false
	var held: Dictionary={}
	func save_modified_chunk(c:Object)->bool:
		if not accept:return false
		held[c.key]=c
		return true
	func has_modified_chunk(k:String)->bool:return held.has(k)
	func load_modified_chunk(k:String)->Object:return held.get(k)
var total:=0
var passed:=0
func ck(ok:bool,lab:String)->void:
	total+=1
	passed+=int(ok)
	print("FIFO ",ok," ",lab)
func _initialize()->void:run.call_deferred()
func run()->void:
	var s:=Stream.new()
	var gate:=Gate.new()
	s.set_disk_provider(gate)
	var first:Object
	for i in Stream.CACHE_LIMIT:
		var d:=Chunk.new(Vector2i(1000+i,800))
		d.set_tile(Vector2i.ZERO,4)
		s._cache_chunk(d.key,d)
		if i==0:first=d
	var last:=Chunk.new(Vector2i(999,777))
	last.set_tile(Vector2i.ZERO,5)
	s._active[last.key]=last
	s._queue_erase(last.key)
	s._drain_one_op()
	ck(s._ops.size()==1 and s._queued_keys.has(last.key) and is_same(s._streamed_ecology_owner(last.key),last),"rejected keeps original queued owner")
	ck(s.collect_modified_chunks().size()==257 and s.cache_size()==256,"cache and last complete batch")
	for i in 90:
		s._process(0.016)
		await process_frame
	ck(s._ops.size()==1 and s._pending.is_empty() and s.cache_size()==256,"90 blocked frames no new queue/jobs")
	gate.accept=true
	await process_frame
	s._drain_one_op()
	ck(s._ops.is_empty() and not s._queued_keys.has(last.key) and is_same(s._cached.get(last.key),last),"retry once moves same owner")
	ck(s._evicted_modified_staged==1 and s.cache_size()==256 and gate.held.has(last.key),"truthful accepted eviction")
	var copy:=Chunk.new(last.coord)
	s._cache_chunk(last.key,copy)
	ck(is_same(s._cached.get(last.key),last),"conflicting second owner cannot replace")
	gate.accept=false
	var back:=Chunk.new(Vector2i.ZERO)
	back.set_tile(Vector2i.ZERO,5)
	s._active[back.key]=back
	s._queue_erase(back.key)
	s._drain_one_op()
	ck(s._queued_keys.has(back.key),"in-range owner's erase initially blocked")
	s._process(0.016)
	ck(is_same(s._active.get(back.key),back) and not s._queued_keys.has(back.key),"camera return cancels erase with same owner")
	s.free()
	print("UF_FIFO ",passed,"/",total)
	quit(0 if passed==total else 1)
