extends RefCounted

## Optional finite simulation envelope, in half-open CHUNK coordinates.
## An absent envelope means the existing infinite world; callers must reject
## malformed finite bounds instead of substituting an absent envelope.
const Coords := preload("res://scripts/world/chunk_coords.gd")
# Keep a complete chunk of headroom at both int32 tile extremes so neighbour
# probes never wrap around to an allowed tile on the opposite edge.
const MIN_CHUNK_EDGE: int = -67108863
const MAX_CHUNK_EDGE: int = 67108863


class Finite extends RefCounted:
	var _first: Vector2i
	var _stop: Vector2i
	var _tile_first: Vector2i
	var _tile_stop: Vector2i

	func _init(first: Vector2i, stop: Vector2i) -> void:
		_first = first
		_stop = stop
		_tile_first = Coords.chunk_to_world_origin(first)
		_tile_stop = Coords.chunk_to_world_origin(stop)

	func contains_chunk(coord: Vector2i) -> bool:
		return _first.x <= coord.x and coord.x < _stop.x \
			and _first.y <= coord.y and coord.y < _stop.y

	func contains_tile(tile: Vector2i) -> bool:
		return _tile_first.x <= tile.x and tile.x < _tile_stop.x \
			and _tile_first.y <= tile.y and tile.y < _tile_stop.y

	func clamp_camera_center(world_pos: Vector2) -> Vector2:
		var first := Vector2(_tile_first * Coords.TILE_SIZE)
		var last := Vector2(_tile_stop * Coords.TILE_SIZE) - Vector2.ONE
		return world_pos.clamp(first, last)


## Integer chunk corners, not tile positions, guarantee whole-chunk ownership.
## Does not enforce a gameplay size or pick a map preset.
static func finite(first: Vector2i, stop: Vector2i) -> Dictionary:
	if first.x >= stop.x or first.y >= stop.y:
		return {"ok": false, "error": "empty or inverted chunk bounds"}
	if mini(first.x, first.y) < MIN_CHUNK_EDGE or maxi(stop.x, stop.y) > MAX_CHUNK_EDGE:
		return {"ok": false, "error": "chunk bounds lack safe int32 tile headroom"}
	return {"ok": true, "bounds": Finite.new(first, stop)}
