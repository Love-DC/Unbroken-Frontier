extends SceneTree

## Real threat tick, colony ledger and navigation, on controlled walkable ground.
const Runtime = preload("res://scripts/world/frontier_threat_runtime.gd")
const Rules = preload("res://scripts/world/frontier_threats.gd")
const Colony = preload("res://scripts/world/colony_state.gd")
const Navigation = preload("res://scripts/world/navigation_service.gd")

var _colonists: Array = []
var colony := Colony.new()
var navigation := Navigation.new()
var blocked: Dictionary = {}
var searches: int = 0
var checks: int = 0
var failures: int = 0

func _initialize() -> void:
	navigation.configure(self)
	var runtime := Runtime.new()
	var row: Dictionary = {}
	for y in range(10, 20):
		for x in range(10, 20):
			row = Rules.candidate(Vector2i(x, y))
			if not row.is_empty():
				break
		if not row.is_empty():
			break
	if not colony.introduce_monster(row):
		push_error("No deterministic frontier candidate")
		quit(1)
		return
	var id: String = row["id"]
	var home := Vector2i(int(row["x"]), int(row["y"]))
	var near := home + Vector2i.UP
	colony.move_monster(id, near)
	runtime.tick(self, Rules.TICK_SECONDS)
	_check("returns to exact spawn", _tile(id) == home)
	var on_arrival := searches
	colony.modified = false
	for i in range(4):
		runtime.tick(self, Rules.TICK_SECONDS)
	_check("idle stays put without dirtying colony", _tile(id) == home and not colony.modified)
	_check("idle does not repath", searches == on_arrival)

	blocked[home] = true
	colony.move_monster(id, near + Vector2i.UP)
	runtime.tick(self, Rules.TICK_SECONDS)
	_check("approaches blocked spawn", _tile(id) == near)
	colony.modified = false
	on_arrival = searches
	for i in range(4):
		runtime.tick(self, Rules.TICK_SECONDS)
	_check("waits beside blocked spawn", _tile(id) == near and not colony.modified and searches == on_arrival)
	blocked.clear()
	runtime.tick(self, Rules.TICK_SECONDS)
	_check("returns when unblocked", _tile(id) == home)

	# An isolated monster and a walkable spawn must not allow a jump through blocked cells.
	colony.move_monster(id, home + Vector2i.UP * 3)
	var start := _tile(id)
	for offset in Navigation.DIRECTIONS:
		blocked[start + offset] = true
	runtime.tick(self, Rules.TICK_SECONDS)
	_check("cannot jump through obstacles", _tile(id) == start)
	blocked.clear()

	blocked[home] = true
	var approach: Dictionary = runtime._next_step(self, colony, [], home + Vector2i.UP * 2, home)
	_check("pursuit still approaches an adjacent tile", approach.get("tile") == near)
	blocked.clear()
	# A second monster occupies the first one's home. Its id sorts after the
	# subject, so the first monster must wait even if the second moves later.
	var other := Vector2i(99, 99)
	var occupant := {"id": Rules.region_id(other), "rx": other.x, "ry": other.y,
		"x": home.x, "y": home.y, "hp": Rules.MONSTER_HP}
	_check("occupant fixture", colony.introduce_monster(occupant))
	colony.move_monster(id, near)
	runtime.tick(self, Rules.TICK_SECONDS)
	_check("does not enter occupied spawn or pace", _tile(id) == near)
	# A real visible asset introduced after a quiet tick must wake pursuit.
	colony = Colony.new()
	var seeded := colony.introduce_monster(row)
	runtime.tick(self, Rules.TICK_SECONDS)
	var settled := _tile(id)
	var new_target := home + Vector2i.RIGHT * 3
	var wall: Dictionary = colony.place_building("wood_wall", new_target)
	runtime.tick(self, Rules.TICK_SECONDS)
	_check("settled monster pursues a new exposed wall on the next tick",
		seeded and settled == home and wall.get("ok", false) and _tile(id) == home + Vector2i.RIGHT)
	print("[FRONTIER_RETURN_RESULT] checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)

func _tile(id: String) -> Vector2i:
	var row: Dictionary = colony.monster_record(id)
	return Vector2i(int(row["x"]), int(row["y"]))

func _check(label: String, ok: bool) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("[FRONTIER_RETURN_CHECK] %s=%s" % [label, str(ok)])

func colony_object() -> Object:
	return colony

func monster_is_visible(_tile_pos: Vector2i) -> bool:
	return false

func apply_structure_damage(id: String, amount: int) -> void:
	colony.damage_building(id, amount)

func is_tile_walkable(tile: Vector2i) -> bool:
	return not blocked.has(tile)

func find_path(start: Vector2i, goal: Vector2i, budget: int) -> Dictionary:
	searches += 1
	return navigation.find_path(start, goal, budget)

func begin_query() -> void:
	pass

func end_query() -> void:
	pass

func check(tile: Vector2i) -> Dictionary:
	return {"available": true, "walkable": is_tile_walkable(tile)}
