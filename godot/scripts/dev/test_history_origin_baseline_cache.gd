extends SceneTree

const Coords := preload("res://scripts/world/chunk_coords.gd")
const Chunk := preload("res://scripts/world/chunk_data.gd")
const FIXTURE: Array[Vector2i] = [
	Vector2i(-3, -2), Vector2i(-2, 2), Vector2i(0, 0), Vector2i(1, 3), Vector2i(2, -2), Vector2i(4, 1),
]

class Counted:
	extends "res://scripts/world/chunk_streamer.gd"
	var generated := 0

	func _cache_ecology_baseline(key: String, coord: Vector2i) -> Object:
		generated += 1
		return super._cache_ecology_baseline(key, coord)


class Reference:
	extends Counted

	# Pre-change missing-live/disk path. This fixture supplies neither.
	func _plant_history_source_for(coord: Vector2i) -> Object:
		var key := CoordsScript.chunk_key(coord)
		var generated_baseline: Object = _cache_ecology_baseline(key, coord)
		var baseline: Object = ChunkDataScript.new(coord)
		baseline.tiles = (generated_baseline.tiles as PackedByteArray).duplicate()
		baseline.plant_type = (generated_baseline.plant_type as PackedByteArray).duplicate()
		baseline.plant_biomass = (generated_baseline.plant_biomass as PackedFloat32Array).duplicate()
		baseline.plant_flags = (generated_baseline.plant_flags as PackedByteArray).duplicate()
		baseline.plant_updated = (generated_baseline.plant_updated as PackedFloat32Array).duplicate()
		baseline.corruption = (generated_baseline.corruption as PackedByteArray).duplicate()
		_cache_chunk(key, baseline)
		return baseline


class ModifiedReader extends RefCounted:
	var data: Object
	var loads := 0

	func has_modified_chunk(key: String) -> bool:
		return key == str(data.key)

	func load_modified_chunk(_key: String) -> Object:
		loads += 1
		return data


var passed := 0
var total := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	total += 1
	passed += int(ok)
	print("UF_HISTORY_ORIGIN_CACHE %s %s" % ["PASS" if ok else "FAIL", label])


func _run() -> void:
	var reference := Reference.new()
	var actual := Counted.new()
	for coord: Vector2i in FIXTURE:
		reference._ecology_origin_for(coord)
		actual._ecology_origin_for(coord)
	_check(reference.generated == 6 and actual.generated == 6,
		"both use the real generator to warm exactly six immutable baselines")
	var parity := true
	var distinct := true
	for coord: Vector2i in FIXTURE:
		var key := Coords.chunk_key(coord)
		var before: Object = actual._ecology_baseline_cache[key]
		var old := reference._plant_history_source_for(coord)
		var now := actual._plant_history_source_for(coord)
		parity = parity and JSON.stringify(old.serialize(), "", true) == JSON.stringify(now.serialize(), "", true)
		distinct = distinct and is_same(actual._ecology_baseline_cache[key], before) and not is_same(now, before)
	_check(parity and distinct and reference.generated == 12 and actual.generated == 6,
		"same source bytes and object isolation, but six redundant real generations avoided")
	var expected: Array[String] = []
	for coord: Vector2i in FIXTURE:
		expected.append(Coords.chunk_key(coord))
	var order: Array[String] = actual._ecology_baseline_order
	_check(order == expected and order.size() == actual._ecology_baseline_cache.size(),
		"resident projection repopulation did not duplicate LRU keys")
	var changed_coord := FIXTURE[0]
	var changed_key := Coords.chunk_key(changed_coord)
	var fresh_baseline: Object = actual._ecology_baseline_cache[changed_key]
	var original_bytes := JSON.stringify(fresh_baseline.serialize(), "", true)
	var projection: Object = actual._take_cached(changed_key)
	var projection_bytes := JSON.stringify(projection.serialize(), "", true)
	projection.plant_type[0] = int(projection.plant_type[0]) ^ 1
	var replacement := actual._plant_history_source_for(changed_coord)
	_check(JSON.stringify(fresh_baseline.serialize(), "", true) == original_bytes
		and JSON.stringify(replacement.serialize(), "", true) == projection_bytes
		and actual.generated == 6 and actual._ecology_baseline_order.back() == changed_key,
		"mutable copy cannot corrupt baseline; repeat cache miss reuses and touches original")
	var disk_coord := Vector2i(-9, 2)
	var disk_key := Coords.chunk_key(disk_coord)
	actual._ecology_origin_for(disk_coord)
	var reader := ModifiedReader.new()
	reader.data = Chunk.new(disk_coord)
	actual.set_disk_provider(reader)
	var on_disk := actual._plant_history_source_for(disk_coord)
	_check(is_same(on_disk, reader.data) and reader.loads == 1 and actual.generated == 7
		and is_same(actual._plant_history_source_for(disk_coord), reader.data) and reader.loads == 1
		and actual._cached.has(disk_key),
		"modified disk remains authoritative and is only loaded once")
	reference.free()
	actual.free()
	print("UF_HISTORY_ORIGIN_CACHE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 5 else 1)
