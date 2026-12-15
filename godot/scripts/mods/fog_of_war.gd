extends RefCounted

## Official fog rule. Only an explicit false in the world's resolved module
## selection opens resident chunks. Missing/invalid selections keep normal fog.
## The open view is transient: never generate chunks or write exploration memory.
const ID := "uf.fog_of_war"
const Coords = preload("res://scripts/world/chunk_coords.gd")
const SIZE := Coords.CHUNK_SIZE

var world: Object
var _resident: Array = []
var _keys: Array = []


static func enabled(selection: Dictionary) -> bool:
	var value: Variant = selection.get(ID, true)
	return not (value is bool and not value)


func _init(provider: Object) -> void:
	world = provider


func includes(tile: Vector2i) -> bool:
	return is_instance_valid(world) and world.has_active_chunk_at(tile)


func visible_count() -> int:
	return world.active_chunk_keys().size() * SIZE * SIZE if is_instance_valid(world) else 0


## Area orders enumerate keys. Build the finite projection only when requested
## and only rebuild it when the set of resident chunks changes.
func visible_keys() -> Array:
	if not is_instance_valid(world):
		return []
	var current: Array = world.active_chunk_keys()
	if current != _resident:
		_resident = current
		_keys.clear()
		for k in current:
			var origin: Vector2i = Coords.chunk_to_world_origin(_coord(k))
			for y in SIZE:
				for x in SIZE:
					_keys.append(Coords.chunk_key(origin + Vector2i(x, y)))
	return _keys.duplicate()


## Keep off-screen observations but replace any stale resident ore (including
## exhausted seams) with current deposits, without indexing untouched chunks.
func ore_keys(remembered: Dictionary) -> Array:
	if not is_instance_valid(world):
		return remembered.keys()
	var result: Array = []
	for k in remembered:
		if not includes(_coord(k)):
			result.append(k)
	for k in world.active_chunk_keys():
		var coord := _coord(k)
		var origin := Coords.chunk_to_world_origin(coord)
		var ids: PackedByteArray = world.get_active_chunk(coord).surface_ore_ids
		for i in ids.size():
			if ids[i] != 0:
				@warning_ignore("integer_division")
				var tile := origin + Vector2i(i % SIZE, i / SIZE)
				result.append(Coords.chunk_key(tile))
	return result


static func _coord(k: String) -> Vector2i:
	var parts := k.split(",")
	return Vector2i(int(parts[0]), int(parts[1]))
