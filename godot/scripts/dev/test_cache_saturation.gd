extends SceneTree
const Stream = preload("res://scripts/world/chunk_streamer.gd")
const Chunk = preload("res://scripts/world/chunk_data.gd")
class Rejector extends RefCounted:
	var attempts := 0
	func save_modified_chunk(_data: Object) -> bool:
		attempts += 1
		return false
	func has_modified_chunk(_key: String) -> bool:
		return false
func _initialize() -> void:
	var s := Stream.new()
	var rejecting := Rejector.new()
	s.set_disk_provider(rejecting)
	var owners: Array = []
	for i in Stream.CACHE_LIMIT:
		var d := Chunk.new(Vector2i(1000+i,1000))
		d.set_tile(Vector2i.ZERO,5)
		s._cache_chunk(d.key,d)
		owners.append(d)
	var coord := Vector2i(2,2)
	var candidate: Object = s._plant_history_source_for(coord)
	var seen := s.collect_modified_chunks()
	var kept := 0
	for d: Object in owners:
		kept += int(seen.has(d))
	var no_ghost: bool = candidate == null or is_same(s._streamed_ecology_owner(candidate.key),candidate)
	var bounded: bool = s._cached.size() <= Stream.CACHE_LIMIT
	print("UF_FULL held=",kept,"/",owners.size()," bounded=",bounded," no_ghost=",no_ghost," attempted=",rejecting.attempts)
	s.free()
	quit(0 if kept==Stream.CACHE_LIMIT and bounded and no_ghost else 1)
