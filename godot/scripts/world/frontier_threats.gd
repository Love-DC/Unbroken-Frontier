class_name FrontierThreats
extends RefCounted

## One persistent monster candidate per corrupt region. No timed respawn.
## Region discovery is driven by colonists and assets, never the camera.
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Ecology = preload("res://scripts/world/plant_ecology.gd")
const Terrain = preload("res://scripts/world/chunk_generator.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const REGION_SIZE: int = 32
const SHELTER_RADIUS: int = 120
const SENSE_RADIUS: int = 14
const MONSTER_HP: int = 48
const MONSTER_DAMAGE: int = 8
const COLONIST_DAMAGE: int = 12
const STRUCTURE_HP: int = BuildingTypesScript.DEFAULT_STRUCTURE_HP
const WALL_HP: int = BuildingTypesScript.WOOD_WALL_HP
const DEATH_RADIUS: int = 2
const TICK_SECONDS: float = 1.0

var _monsters: Dictionary = {}
var _living_count: int = 0
var _damage: Dictionary = {}

static func region_of(tile: Vector2i) -> Vector2i:
	return Vector2i(floori(float(tile.x) / REGION_SIZE), floori(float(tile.y) / REGION_SIZE))

static func region_id(region: Vector2i) -> String:
	return "corrupt:%d,%d" % [region.x, region.y]

static func exposed(tile: Vector2i) -> bool:
	return Vector2(tile).length_squared() > float(SHELTER_RADIUS * SHELTER_RADIUS)

static func candidate(region: Vector2i) -> Dictionary:
	var id: String = region_id(region)
	for i in range(32):
		var key: String = "%d:%s:%d" % [Coords.SEED, id, i]
		var h: String = key.sha256_text()
		var x: int = int(region.x) * REGION_SIZE + posmod(h.substr(0, 8).hex_to_int(), REGION_SIZE)
		var y: int = int(region.y) * REGION_SIZE + posmod(h.substr(8, 8).hex_to_int(), REGION_SIZE)
		if x < -2147483648 or x > 2147483647 or y < -2147483648 or y > 2147483647:
			continue
		var tile := Vector2i(x, y)
		if not exposed(tile) or not Ecology.corruption_at(x, y, Coords.SEED):
			continue
		if Terrain.tile_id_at_world(x, y, Coords.SEED) == Terrain.TERRAIN_OCEAN:
			continue
		return {"id": id, "rx": region.x, "ry": region.y, "x": x, "y": y, "hp": MONSTER_HP}
	return {}

func has_region(region: Vector2i) -> bool:
	return _monsters.has(region_id(region))

func introduce(row: Dictionary) -> bool:
	if row.is_empty():
		return false
	var id: String = str(row.get("id", ""))
	if id.is_empty() or _monsters.has(id):
		return false
	_monsters[id] = row.duplicate(true)
	if int(row.get("hp", 0)) > 0:
		_living_count += 1
	return true

func has_living() -> bool:
	return _living_count > 0

func living() -> Array:
	var ids: Array = _monsters.keys()
	ids.sort()
	var rows: Array = []
	for id in ids:
		if int(_monsters[id]["hp"]) > 0:
			rows.append((_monsters[id] as Dictionary).duplicate(true))
	return rows

func get_monster(id: String) -> Dictionary:
	return (_monsters.get(id, {}) as Dictionary).duplicate(true)

func move(id: String, tile: Vector2i) -> bool:
	if not _monsters.has(id) or int(_monsters[id]["hp"]) <= 0:
		return false
	_monsters[id]["x"] = tile.x
	_monsters[id]["y"] = tile.y
	return true

## The lethal event is not committed until its permanent corruption succeeds.
func hit(id: String, amount: int, corrupt: Callable) -> Dictionary:
	if amount <= 0 or not _monsters.has(id):
		return {}
	var row: Dictionary = _monsters[id]
	var before: int = int(row["hp"])
	if before <= 0:
		return {}
	var after: int = maxi(0, before - amount)
	if after == 0:
		if not corrupt.is_valid() or not bool(corrupt.call(Vector2i(int(row["x"]), int(row["y"])), DEATH_RADIUS)):
			return {}
	row["hp"] = after
	if after == 0:
		_living_count -= 1
	return {"damage": before - after, "dead": after == 0}

static func structure_max(type_id: String) -> int:
	return BuildingTypesScript.structure_max_health(type_id)

func structure_health(id: String, type_id: String) -> int:
	return int(_damage.get(id, structure_max(type_id)))

func damage_structure(id: String, type_id: String, amount: int) -> int:
	var hp: int = maxi(0, structure_health(id, type_id) - maxi(0, amount))
	_damage[id] = hp
	return hp

func repair_structure(id: String, type_id: String, amount: int) -> int:
	var maximum := structure_max(type_id)
	var hp := mini(maximum, structure_health(id, type_id) + maxi(0, amount))
	if hp >= maximum:
		_damage.erase(id)
	else:
		_damage[id] = hp
	return hp


func forget_structure(id: String) -> void:
	_damage.erase(id)

func serialize() -> Dictionary:
	var ids: Array = _monsters.keys()
	ids.sort()
	var rows: Array = []
	for id in ids:
		rows.append((_monsters[id] as Dictionary).duplicate(true))
	return {"monsters": rows, "damage": _damage.duplicate()}

func deserialize(payload: Variant, buildings: Dictionary) -> bool:
	if not (payload is Dictionary) or not (payload.get("monsters") is Array) or not (payload.get("damage") is Dictionary):
		return false
	var decoded: Dictionary = {}
	var decoded_living: int = 0
	for raw in payload["monsters"]:
		if not (raw is Dictionary):
			return false
		var row: Dictionary = raw
		for key in ["rx", "ry", "x", "y"]:
			if not _whole(row.get(key), -2147483648, 2147483647):
				return false
		var region := Vector2i(int(row["rx"]), int(row["ry"]))
		var id: String = region_id(region)
		if row.get("id") != id or decoded.has(id) or not _whole(row.get("hp"), 0, MONSTER_HP):
			return false
		decoded[id] = row.duplicate(true)
		if int(row["hp"]) > 0:
			decoded_living += 1
	var damage: Dictionary = {}
	for id in payload["damage"]:
		if not buildings.has(id):
			return false
		var type_id: String = str(buildings[id].get("type", ""))
		var hp: Variant = payload["damage"][id]
		if not _whole(hp, 1, structure_max(type_id)):
			return false
		damage[id] = int(hp)
	_monsters = decoded
	_living_count = decoded_living
	_damage = damage
	return true

static func _whole(value: Variant, low: int, high: int) -> bool:
	if not (value is int or value is float):
		return false
	var n: float = float(value)
	return is_finite(n) and n == floor(n) and n >= low and n <= high
