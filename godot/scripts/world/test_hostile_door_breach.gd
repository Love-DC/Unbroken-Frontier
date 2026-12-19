extends SceneTree

# Real threat tick, building ledger and resident A* on a deterministic
# corridor. This provider fixes terrain, not hits, destruction or movement.
const Runtime = preload("res://scripts/world/frontier_threat_runtime.gd")
const Colony = preload("res://scripts/world/colony_state.gd")
const Rules = preload("res://scripts/world/frontier_threats.gd")
const Navigation = preload("res://scripts/world/navigation_service.gd")
const Types = preload("res://scripts/world/building_types.gd")

class Resident:
	extends RefCounted
	var stable_id: String = "colonist-0"
	var work_kind: String = "attack"
	var work_tech: String = ""
	var tile: Vector2i
	func world_tile() -> Vector2i:
		return tile

var _colonists: Array = []
var colony := Colony.new()
var navigation := Navigation.new()
var corridor: Dictionary = {}
var real_steps: int = 0
var passed: int = 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	navigation.configure(self)
	var row: Dictionary = {}
	for y in range(10, 20):
		for x in range(10, 20):
			row = Rules.candidate(Vector2i(x, y))
			if not row.is_empty():
				break
		if not row.is_empty():
			break
	if row.is_empty():
		_finish()
		return
	var home := Vector2i(int(row.x), int(row.y))
	var wood := _assault(row, home, Types.TYPE_WOOD_DOOR)
	var iron := _assault(row, home, Types.TYPE_REINFORCED_DOOR)
	if bool(wood.get("struck_instead", false)) and bool(iron.get("struck_instead", false)):
		passed += 1
	if bool(wood.get("breached", false)) and bool(iron.get("breached", false)) \
			and int(iron.get("hits", 0)) > int(wood.get("hits", 0)):
		passed += 1
	if bool(wood.get("resident_path", false)) and bool(iron.get("resident_path", false)):
		passed += 1
	if _diagonal(row, home):
		passed += 1
	_finish()


func _assault(row: Dictionary, home: Vector2i, kind: String) -> Dictionary:
	colony = Colony.new()
	corridor.clear()
	real_steps = 0
	for x in range(4):
		corridor[home + Vector2i(x, 0)] = true
	if not colony.introduce_monster(row):
		return {}
	var id := str(row.id)
	var front := home + Vector2i.RIGHT
	if kind == Types.TYPE_REINFORCED_DOOR:
		colony.add_research_seconds(Types.required_tech(kind), 10000.0)
	var placed: Dictionary = colony.place_building(kind, front)
	if not bool(placed.get("ok", false)):
		return {}
	var door := str(placed.id)
	if kind == Types.TYPE_REINFORCED_DOOR:
		# The wildlife toggle remains separate and does not grant hostile entry.
		if not colony.set_wildlife_door_open(door, true):
			return {}
	var resident := Resident.new()
	resident.tile = home + Vector2i.RIGHT * 3
	resident.work_tech = id
	_colonists = [resident]
	var path: Dictionary = navigation.find_path(home, resident.tile, 50)
	var passable: bool = bool(path.get("ok", false)) and (path.get("path", []) as Array).has(front)
	var runtime := Runtime.new()
	var hp := colony.building_health(door)
	runtime.tick(self, Rules.TICK_SECONDS)
	var struck: bool = _tile(id) == home and real_steps == 0 and colony.building_health(door) == hp - Rules.MONSTER_DAMAGE
	var hits := 1
	while colony.has_building(door) and hits < 25:
		runtime.tick(self, Rules.TICK_SECONDS)
		if _tile(id) != home:
			return {}
		hits += 1
	var removed: bool = not colony.has_building(door) and real_steps == 0
	runtime.tick(self, Rules.TICK_SECONDS)
	return {"struck_instead": struck, "breached": removed and _tile(id) == front and real_steps == 1,
		"resident_path": passable, "hits": hits}


func _diagonal(row: Dictionary, home: Vector2i) -> bool:
	colony = Colony.new()
	_colonists.clear()
	corridor.clear()
	real_steps = 0
	var end := home + Vector2i(1, 1)
	for tile: Vector2i in [home, end, home + Vector2i.RIGHT, home + Vector2i.DOWN]:
		corridor[tile] = true
	if not colony.introduce_monster(row):
		return false
	var id := str(row.id)
	var side := home + Vector2i.RIGHT
	var door := str(colony.place_building(Types.TYPE_WOOD_DOOR, side).get("id", ""))
	if door.is_empty():
		return false
	var runtime := Runtime.new()
	var hp := colony.building_health(door)
	var step: Dictionary = runtime._next_step(self, colony, [], home, end, [Vector2i.ZERO])
	if not bool(step.get("ok", false)) or step.get("tile") != end:
		return false
	runtime._apply_monster_step(self, colony, id, home, step)
	return _tile(id) == home and real_steps == 0 and colony.building_health(door) == hp - Rules.MONSTER_DAMAGE


func _tile(id: String) -> Vector2i:
	var row: Dictionary = colony.monster_record(id)
	return Vector2i(int(row.x), int(row.y))


func colony_object() -> Object:
	return colony


func monster_is_visible(_tile_pos: Vector2i) -> bool:
	return false


func apply_structure_damage(id: String, amount: int) -> void:
	colony.damage_building(id, amount)


func try_civilian_evade(_id: String, _enemy: Vector2i) -> void:
	pass


func on_frontier_threat_step(_from: Vector2i, _to: Vector2i) -> void:
	real_steps += 1


func is_tile_walkable(tile: Vector2i) -> bool:
	return corridor.has(tile) and not colony.blocks_movement_at(tile)


func find_path(start: Vector2i, goal: Vector2i, budget: int) -> Dictionary:
	return navigation.find_path(start, goal, budget)


func check(tile: Vector2i) -> Dictionary:
	return {"available": true, "walkable": is_tile_walkable(tile)}


func begin_query() -> void:
	pass


func end_query() -> void:
	pass


func _finish() -> void:
	print("UF_HOSTILE_DOOR_BREACH passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)
