extends SceneTree
## Direct TileMap-layer work count, not a frame-time measurement.
const Coords := preload("res://scripts/world/chunk_coords.gd")

class CountedTrees extends "res://scripts/world/tree_view.gd":
	var erase_paint_calls := 0
	func _paint(tile: Vector2i, kind: int) -> void:
		if kind < 0:
			erase_paint_calls += 1
		super._paint(tile, kind)

	func emulate_legacy_erase(coord: Vector2i) -> void:
		var origin: Vector2i = CoordsScript.chunk_to_world_origin(coord)
		for ly in CoordsScript.CHUNK_SIZE:
			for lx in CoordsScript.CHUNK_SIZE:
				_paint(origin + Vector2i(lx, ly), -1)

class ChunkRecord extends RefCounted:
	var coord := Vector2i(-1, 0)
	var key: String = ""

func _initialize() -> void:
	run.call_deferred()

func seed(view: CountedTrees, inside: Array[Vector2i], outside: Array[Vector2i]) -> void:
	for tile in inside:
		view._paint(tile, 1)
	for tile in outside:
		view._paint(tile, 1)

func same_remaining(view: CountedTrees, inside: Array[Vector2i], outside: Array[Vector2i]) -> bool:
	for tile in inside:
		if view.rendered_tree_kind(tile) != -1:
			return false
	for tile in outside:
		if view.rendered_tree_kind(tile) != 1:
			return false
	return true

func run() -> void:
	var win := OS.get_name() == "Windows"
	var home := OS.get_environment("APPDATA" if win else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or home != home.simplify_path() or not home.get_file().begins_with("uf-tree-sparse-erase-") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var legacy := CountedTrees.new()
	var candidate := CountedTrees.new()
	root.add_child(legacy)
	root.add_child(candidate)
	var area := ChunkRecord.new()
	area.key = Coords.chunk_key(area.coord)
	var inside: Array[Vector2i] = [Vector2i(-32, 0), Vector2i(-1, 31)]
	var outside: Array[Vector2i] = [Vector2i(0, 0), Vector2i(-33, 0)]
	seed(legacy, inside, outside)
	seed(candidate, inside, outside)
	legacy.emulate_legacy_erase(area.coord)
	candidate.erase_chunk(area)
	var preserved := same_remaining(legacy, inside, outside) and same_remaining(candidate, inside, outside) \
		and legacy.ops_since_start() == candidate.ops_since_start() \
		and int(candidate.ops_since_start().get("erased", 0)) == inside.size()
	print("UF_TREE_SPARSE_ERASE legacy_calls=%d sparse_calls=%d erase_writes=%d preserved=%d" % [
		legacy.erase_paint_calls, candidate.erase_paint_calls, int(candidate.ops_since_start().get("erased", 0)), int(preserved)])
	quit(0 if preserved and legacy.erase_paint_calls == 1024 and candidate.erase_paint_calls == 2 else 1)
