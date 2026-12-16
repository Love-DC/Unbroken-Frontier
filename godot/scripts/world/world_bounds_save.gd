extends RefCounted

## Proposed finite-slot envelope only; WorldSave does not yet publish or
## accept it. Unlimited saves keep root versions 1–5 and no extent field.
## A distinct root version is required so old binaries cannot silently load
## a finite save as unlimited.
const Bounds := preload("res://scripts/world/world_chunk_bounds.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const FIELD := "world_bounds"
const LAST_UNBOUNDED_ROOT := 5
const FINITE_ROOT := 6
const SCHEMA := 1
## 32767 * 32 tiles * 16 pixels < 2^24, leaving exact 1px positions even
## on ordinary float32 Godot Vector2 builds. This is not a playable preset.
const MAX_ABS_CHUNK_EDGE := 32767
const INT32_MIN := -2147483648
const INT32_MAX := 2147483647


static func encode_finite(first: Vector2i, exclusive: Vector2i) -> Dictionary:
	if mini(first.x, first.y) < -MAX_ABS_CHUNK_EDGE or maxi(exclusive.x, exclusive.y) > MAX_ABS_CHUNK_EDGE:
		return _error("Finite bounds exceed safe world-pixel extent")
	var policy := Bounds.finite(first, exclusive)
	if not policy.ok:
		return policy
	return {"ok": true, "bounds": policy.bounds, "payload": {
		"schema": SCHEMA,
		"min_chunk": [first.x, first.y],
		"max_chunk_exclusive": [exclusive.x, exclusive.y],
	}}


## Read-only metadata and exposed spatial authorities. A future WorldSave
## must still validate its own payload schemas and decoded nested positions.
static func from_world(root: Dictionary) -> Dictionary:
	if root.get("format") != "uf_world":
		return _error("Unknown world format")
	var version: Variant = root.get("version")
	if not _int_in(version, 1, FINITE_ROOT):
		return _error("Unsupported world version for bounds")
	if int(version) <= LAST_UNBOUNDED_ROOT:
		if root.has(FIELD):
			return _error("An unlimited root cannot declare finite bounds")
		return {"ok": true, "bounds": null}
	var raw: Variant = root.get(FIELD)
	if not raw is Dictionary or raw.size() != 3 or not _int_in(raw.get("schema"), SCHEMA, SCHEMA):
		return _error("Finite root requires a supported world_bounds snapshot")
	var first: Variant = raw.get("min_chunk")
	var stop: Variant = raw.get("max_chunk_exclusive")
	if not _pair(first) or not _pair(stop):
		return _error("Finite bounds require exact integer chunk corner pairs")
	var result := encode_finite(_point(first), _point(stop))
	if not result.ok:
		return result
	var error := _check_spatial(root, result.bounds)
	if not error.is_empty():
		return _error(error)
	return result


static func _check_spatial(root: Dictionary, bounds: Bounds.Finite) -> String:
	var camera: Variant = root.get("camera_chunk")
	if not _pair(camera) or not bounds.contains_chunk(_point(camera)):
		return "Saved camera chunk is missing or outside finite bounds"
	var chunks: Variant = root.get("modified_chunks")
	if not chunks is Array:
		return "Finite snapshot requires modified_chunks array"
	var keys := {}
	for i in chunks.size():
		var row: Variant = chunks[i]
		if not row is Dictionary or not _pair(row.get("coord")):
			return "Modified chunk %d has invalid coordinate" % i
		var coord := _point(row.coord)
		var key := Coords.chunk_key(coord)
		if not bounds.contains_chunk(coord):
			return "Modified chunk %s is outside finite bounds" % key
		if not row.get("key") is String or row.key != key or keys.has(key):
			return "Modified chunk %s has noncanonical or duplicate key" % key
		keys[key] = true
	var manifest: Variant = root.get("plant_history_archive_manifest")
	if not manifest is Dictionary or not manifest.get("chunks") is Dictionary:
		return "Finite snapshot requires a chunk history manifest"
	for key in manifest.chunks:
		if not key is String or not keys.has(key):
			return "History chunk %s is outside or has no matching finite chunk" % [key]
	if manifest.chunks.size() != keys.size():
		return "Finite snapshot is missing a modified chunk history manifest entry"
	var fog: Variant = root.get("exploration")
	if not fog is Dictionary or not fog.get("cells") is Array:
		return "Finite snapshot requires exploration cells"
	for i in fog.cells.size():
		var row: Variant = fog.cells[i]
		if not row is Array or row.size() < 2 or not _int_in(row[0], INT32_MIN, INT32_MAX) or not _int_in(row[1], INT32_MIN, INT32_MAX):
			return "Exploration cell %d has invalid coordinate" % i
		if not bounds.contains_tile(Vector2i(int(row[0]), int(row[1]))):
			return "Exploration cell %d is outside finite bounds" % i
	return ""


## Second finite-only preflight, distinct from the root/page checks above.
## The building descriptor MUST come from the target slot's resolved type
## table, not the active old slot. Call after target content resolution but
## before archive reads, adoption, or generating/repainting anything.
## This checks spatial authority, not the full schemas of the existing codecs.
static func validate_nested(root: Dictionary, bounds: Bounds.Finite,
		building_shape: Callable) -> Dictionary:
	if bounds == null:
		return {"ok": true}
	if not building_shape.is_valid():
		return _error("Finite nested validation needs target building definitions")
	var colony: Variant = root.get("colony_state")
	if not colony is Dictionary or not colony.get("buildings") is Array \
			or not colony.get("underground_deposits") is Array:
		return _error("Finite snapshot has invalid spatial colony ledgers")
	for i in colony.buildings.size():
		var row: Variant = colony.buildings[i]
		if not row is Dictionary or not row.get("type") is String \
				or not _tile_in(bounds, row.get("x"), row.get("y")):
			return _error("Building %d origin is invalid or outside finite bounds" % i)
		var origin := Vector2i(int(row.x), int(row.y))
		var shape: Variant = building_shape.call(row.type)
		if not shape is Dictionary or not shape.get("size") is Vector2i:
			return _error("Building %d lacks target footprint" % i)
		var size: Vector2i = shape.size
		if size.x <= 0 or size.y <= 0:
			return _error("Building %d lacks target footprint" % i)
		# The registered footprint is a contiguous rectangle. Check its far
		# corner in int64 arithmetic; no wrapping or huge coordinate loops.
		if not _tile_in(bounds, int(origin.x) + size.x - 1, int(origin.y) + size.y - 1):
			return _error("Building %d footprint is outside finite bounds" % i)
		var offset: Variant = shape.get("interact_offset")
		if offset != null and (not offset is Vector2i \
				or not _tile_in(bounds, int(origin.x) + offset.x, int(origin.y) + offset.y)):
			return _error("Building %d interaction tile is outside finite bounds" % i)
	for i in colony.underground_deposits.size():
		var deposit: Variant = colony.underground_deposits[i]
		if not deposit is Dictionary or not deposit.get("cells") is Array:
			return _error("Underground deposit %d lacks cells" % i)
		for cell in deposit.cells:
			if not cell is Dictionary or not _tile_in(bounds, cell.get("x"), cell.get("y")):
				return _error("Underground deposit %d has an invalid or outside cell" % i)
	var threats: Variant = colony.get("frontier_threats")
	if not threats is Dictionary or not threats.get("monsters") is Array:
		return _error("Finite snapshot has invalid frontier records")
	for i in threats.monsters.size():
		var monster: Variant = threats.monsters[i]
		if not monster is Dictionary or not _tile_in(bounds, monster.get("x"), monster.get("y")):
			return _error("Frontier monster %d position is invalid or outside finite bounds" % i)

	var chunks: Variant = root.get("modified_chunks")
	if not chunks is Array:
		return _error("Finite snapshot has invalid chunk records")
	for i in chunks.size():
		var row: Variant = chunks[i]
		if not row is Dictionary or not _pair(row.get("coord")):
			return _error("Chunk %d owner is invalid" % i)
		var owner := _point(row.coord)
		var ecology: Variant = row.get("ecology")
		var fauna: Variant = ecology.get("fauna") if ecology is Dictionary else null
		if not fauna is Dictionary or not _pair(fauna.get("origin")) \
				or _point(fauna.origin) != owner or not bounds.contains_chunk(owner) \
				or not fauna.get("animals") is Array:
			return _error("Chunk %d fauna origin disagrees with finite owner" % i)
		for animal in fauna.animals:
			if not animal is Array or animal.size() < 6 or not _tile_in(bounds, animal[4], animal[5]):
				return _error("Chunk %d animal position is invalid or outside finite bounds" % i)
			if Coords.world_to_chunk(Vector2i(int(animal[4]), int(animal[5]))) != owner:
				return _error("Chunk %d animal position belongs to a different chunk" % i)

	var settings: Variant = root.get("work_settings", {})
	if not settings is Dictionary:
		return _error("Finite snapshot has invalid work settings")
	if settings.has("berries"):
		var orders: Variant = settings.berries
		if not orders is Dictionary:
			return _error("Finite snapshot has invalid berry orders")
		for field in ["marks", "farms"]:
			var points: Variant = orders.get(field, [])
			if not points is Array:
				return _error("Finite berry %s is not an array" % field)
			for point in points:
				if not _pair(point) or not bounds.contains_tile(_point(point)):
					return _error("Berry %s tile is invalid or outside finite bounds" % field)
	return {"ok": true}


static func _tile_in(bounds: Bounds.Finite, x: Variant, y: Variant) -> bool:
	return _int_in(x, INT32_MIN, INT32_MAX) and _int_in(y, INT32_MIN, INT32_MAX) \
		and bounds.contains_tile(Vector2i(int(x), int(y)))


static func _pair(value: Variant) -> bool:
	return value is Array and value.size() == 2 \
		and _int_in(value[0], INT32_MIN, INT32_MAX) and _int_in(value[1], INT32_MIN, INT32_MAX)


static func _point(value: Array) -> Vector2i:
	return Vector2i(int(value[0]), int(value[1]))


static func _int_in(value: Variant, least: int, most: int) -> bool:
	if value is int:
		return value >= least and value <= most
	if value is float:
		return is_finite(value) and floor(value) == value and value >= least and value <= most
	return false


static func _error(message: String) -> Dictionary:
	return {"ok": false, "error": message}
