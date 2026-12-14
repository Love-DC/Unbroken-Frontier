extends SceneTree

const Colony = preload("res://scripts/world/colony_state.gd")
const Rules = preload("res://scripts/world/frontier_threats.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const Ecology = preload("res://scripts/world/plant_ecology.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
var checks: int = 0
var failures: int = 0
var corruption_calls: int = 0
var chunk: Object

func _initialize() -> void:
	var colony := Colony.new()
	var wall: Dictionary = colony.place_building("wood_wall", Vector2i(200, 200))
	var id: String = wall.get("id", "")
	_check("new wall has durability", colony.building_health(id) == Rules.WALL_HP)
	var hit: Dictionary = colony.damage_building(id, 8)
	_check("attack damages wall", int(hit.get("hp", -1)) == Rules.WALL_HP - 8 and not hit.get("destroyed", true))
	var restored := Colony.new()
	_check("damage survives JSON roundtrip", restored.deserialize(JSON.parse_string(JSON.stringify(colony.serialize()))) and restored.building_health(id) == Rules.WALL_HP - 8)
	var destroyed: Dictionary = restored.damage_building(id, 999)
	_check("destroyed wall releases footprint", destroyed.get("destroyed", false) and not restored.has_building(id) and restored.can_place("wood_wall", Vector2i(200, 200)).get("ok", false))
	var row: Dictionary = {}
	for y in range(10, 20):
		for x in range(10, 20):
			row = Rules.candidate(Vector2i(x, y))
			if not row.is_empty():
				break
		if not row.is_empty():
			break
	_check("corrupt regions generate threats", not row.is_empty())
	if not row.is_empty():
		var region := Vector2i(int(row["rx"]), int(row["ry"]))
		_check("region candidate deterministic", row == Rules.candidate(region))
		_check("one stable monster per region", colony.introduce_monster(row) and not colony.introduce_monster(row))
		var monster_id: String = row["id"]
		var death_tile := Vector2i(int(row["x"]), int(row["y"]))
		# Pick a tile near the centre of the same chunk to exercise vegetation
		# clearing with the existing production corruption function.
		var coord: Vector2i = Coords.world_to_chunk(death_tile)
		chunk = Generator.generate(coord)
		var inside: Vector2i = Coords.chunk_to_world_origin(coord) + Vector2i(16, 16)
		colony.move_monster(monster_id, inside)
		_check("nonlethal attack", int(colony.damage_monster(monster_id, 12, _corrupt).get("damage", 0)) == 12 and corruption_calls == 0)
		_check("refused corruption leaves monster alive", colony.damage_monster(monster_id, 999, _refuse).is_empty() and int(colony.monster_record(monster_id)["hp"]) == Rules.MONSTER_HP - 12)
		_check("lethal attack commits corruption once", colony.damage_monster(monster_id, 999, _corrupt).get("dead", false) and corruption_calls == 1)
		_check("death clears vegetation", chunk.is_corrupted(Vector2i(16, 16)) and int(chunk.plant_type[16 * 32 + 16]) == 0 and int(chunk.tree_id[16 * 32 + 16]) == 0)
		_check("dead monster cannot die twice", colony.damage_monster(monster_id, 999, _corrupt).is_empty() and corruption_calls == 1)
		var reloaded := Colony.new()
		_check("death survives restart", reloaded.deserialize(JSON.parse_string(JSON.stringify(colony.serialize()))) and reloaded.living_monsters().is_empty() and reloaded.monster_region_known(region) and not reloaded.introduce_monster(row))
	var legacy: Dictionary = colony.serialize()
	legacy["schema_version"] = 9
	legacy.erase("frontier_threats")
	var migrated := Colony.new()
	_check("previous industrial save migrates", migrated.deserialize(legacy) and migrated.living_monsters().is_empty())
	print("[FRONTIER_RESULT] checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)

func _corrupt(tile: Vector2i, radius: int) -> bool:
	corruption_calls += 1
	return bool(Ecology.apply_corruption(chunk, Coords.world_to_local_tile(tile), radius, 0.0).get("ok", false))

func _refuse(_tile: Vector2i, _radius: int) -> bool:
	return false

func _check(label: String, ok: bool) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("[FRONTIER_CHECK] %s=%s" % [label, str(ok)])
