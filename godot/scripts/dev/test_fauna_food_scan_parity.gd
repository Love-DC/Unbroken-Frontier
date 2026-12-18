extends SceneTree

const SOURCE := "res://scripts/world/fauna_ecology.gd"
const Fauna := preload(SOURCE)
const Animals := preload("res://scripts/world/fauna_types.gd")
const Plants := preload("res://scripts/world/plant_types.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const ChunkModel := preload("res://scripts/world/chunk_data.gd")
const History := preload("res://scripts/world/plant_history_view.gd")
const PlantRules := preload("res://scripts/world/plant_ecology.gd")

## The exact previous search, used in the same real controller/slice source.
const OLD_SCAN := """static func _find_food(data: Object, pos: Vector2i, species: int, ctx: Dictionary,
		slice_time: float = -1.0) -> Dictionary:
	var radius: int = TypesScript.activity_radius(species)
	var bite: float = TypesScript.bite_biomass(species)
	var best: Dictionary = {}
	var best_distance: int = 0
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var tile := Vector2i(pos.x + dx, pos.y + dy)
			var info: Dictionary = _plant_at(data, ctx, tile, slice_time)
			if info.is_empty():
				continue
			if bool(info.get("corrupted", false)):
				continue
			if int(info.get("species", PlantTypesScript.NONE)) == PlantTypesScript.NONE:
				continue
			if float(info.get("biomass", 0.0)) < bite:
				continue
			var distance: int = maxi(absi(dx), absi(dy))
			if best.is_empty() or distance < best_distance or (distance == best_distance and _world_before(tile, best["world"] as Vector2i)):
				best = {"world": tile, "distance": distance}
				best_distance = distance
	return best


## (y, x) world order: the tie-break the design document names ("stable world
## coordinate"), and the reason a scan order cannot leak into the result.
static func _world_before(a: Vector2i, b: Vector2i) -> bool:
	if a.y != b.y:
		return a.y < b.y
	return a.x < b.x


"""

class FoodState extends RefCounted:
	var rows: Dictionary = {}
	var default_full := false
	var history: Object
	var reads := 0
	var times: Dictionary = {}

	func at(tile: Vector2i, at_time: float) -> Dictionary:
		reads += 1
		times[at_time] = true
		if history != null:
			return history.call("cell_at", tile, at_time)
		var fallback := {"species": Plants.BERRY_BUSH, "corrupted": false, "biomass": 1.0} if default_full else {}
		return rows.get(tile, fallback)


var passed := 0
var total := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	total += 1
	passed += int(ok)
	print("UF_FAUNA_FOOD_PARITY %s %s" % ["PASS" if ok else "FAIL", label])


func _reference(force_unsafe := false) -> Object:
	var source := FileAccess.get_file_as_string(SOURCE)
	var start := source.find("static func _find_food(")
	var end := source.find("## Total biomass available", start)
	if start < 0 or end <= start or not source.begins_with("class_name FaunaEcology\n"):
		return null
	# Compile the same pinned source with only the search exchanged. No network
	# input, configuration override or externally supplied code is evaluated.
	var code := (source.substr(0, start) + OLD_SCAN + source.substr(end)).trim_prefix("class_name FaunaEcology\n")
	if force_unsafe:
		const PURE_GUARD := 'var can_prune := not ctx.has("plant_at_at_time") and not ctx.has("plant_at")'
		if not source.contains(PURE_GUARD):
			return null
		code = source.trim_prefix("class_name FaunaEcology\n").replace(PURE_GUARD, "var can_prune := true")
	var script := GDScript.new()
	script.source_code = code
	if script.reload() != OK:
		return null
	return script.new()


func _food(biomass: float, corrupt := false) -> Dictionary:
	return {"species": Plants.BERRY_BUSH, "biomass": biomass, "corrupted": corrupt}


func _test_targets(reference: Object) -> void:
	var coord := Vector2i(-1, 0)
	var chunk := ChunkModel.new(coord)
	var origin := Vector2i(-1, 9)
	var old_state := FoodState.new()
	var new_state := FoodState.new()
	var old_ctx := {"plant_at_at_time": old_state.at}
	var new_ctx := {"plant_at_at_time": new_state.at}
	var radius := Animals.activity_radius(Animals.HERBIVORE)
	var count := (2 * radius + 1) * (2 * radius + 1)
	old_state.default_full = true
	new_state.default_full = true
	var eager: Dictionary = reference.call("_find_food", chunk, origin, Animals.HERBIVORE, old_ctx, 10.0)
	var pruned: Dictionary = Fauna._find_food(chunk, origin, Animals.HERBIVORE, new_ctx, 10.0)
	_check(eager == pruned and pruned == {"world": origin, "distance": 0}
		and old_state.reads == count and new_state.reads == count, "dense present-cell food preserves every chronological lookup")
	old_state.default_full = false
	new_state.default_full = false
	var earliest := Vector2i(-1, 8)
	var same_distance := Vector2i(-2, 9)
	var further_first := Vector2i(-4, 6)
	var shared: Dictionary = {}
	shared[earliest] = _food(1.0)
	shared[same_distance] = _food(1.0)
	shared[further_first] = _food(1.0)
	shared[origin] = _food(0.0)
	shared[Vector2i(-2, 8)] = _food(1.0, true)
	old_state.rows = shared
	new_state.rows = shared
	old_state.reads = 0
	new_state.reads = 0
	var a: Dictionary = reference.call("_find_food", chunk, origin, Animals.HERBIVORE, old_ctx, 10.0)
	var b: Dictionary = Fauna._find_food(chunk, origin, Animals.HERBIVORE, new_ctx, 10.0)
	_check(a == b and b == {"world": earliest, "distance": 1} and new_state.reads == old_state.reads,
		"same historical distance and y-x tie after rejecting corrupted or insufficient food across a signed boundary")
	old_state.rows = {}
	new_state.rows = {}
	old_state.reads = 0
	new_state.reads = 0
	var nothing: Dictionary = reference.call("_find_food", chunk, origin, Animals.HERBIVORE, old_ctx, 20.0)
	_check(nothing.is_empty() and Fauna._find_food(chunk, origin, Animals.HERBIVORE, new_ctx, 20.0).is_empty()
		and old_state.reads == count and new_state.reads == count, "no food still checks the original complete radius")
	_check(old_state.times == new_state.times and new_state.times.has(10.0) and new_state.times.has(20.0),
		"every actual provider lookup retains the supplied slice time")


func _staged(coord: Vector2i, biomass: float) -> Object:
	var data := ChunkModel.new(coord)
	var tile := Coords.chunk_to_world_origin(coord) + Vector2i(16, 16)
	for i in range(Coords.CHUNK_SIZE * Coords.CHUNK_SIZE):
		data.tiles[i] = Animals.TERRAIN_GRASS
		data.plant_type[i] = Plants.BERRY_BUSH
		data.plant_biomass[i] = biomass
	data.fauna_next_update = 0.0
	data.fauna_animals.append({"id": "test:a", "species": Animals.HERBIVORE,
		"pos": [tile.x, tile.y], "age": 0.0, "updated": 0.0, "sex": Animals.SEX_FEMALE,
		"condition": 1.0, "hunger": 40.0, "phase": Animals.PHASE_IDLE})
	return data


func _historical(reference: Object, biomass: float, label: String, require_two: bool) -> Vector2i:
	var coord := Vector2i(-2, 1)
	var a := _staged(coord, biomass)
	var b := _staged(coord, biomass)
	var old_state := FoodState.new()
	var new_state := FoodState.new()
	old_state.history = History.new(Coords.SEED, false)
	new_state.history = History.new(Coords.SEED, false)
	old_state.history.call("add_chunk", a)
	new_state.history.call("add_chunk", b)
	old_state.history.call("begin_tick", 3)
	new_state.history.call("begin_tick", 3)
	var time := Fauna.SLICE_SECONDS * 2.0
	var old_result: Dictionary = reference.call("advance", a, time, Coords.SEED, {"plant_at_at_time": old_state.at}, 2)
	var new_result := Fauna.advance(b, time, Coords.SEED, {"plant_at_at_time": new_state.at}, 2)
	var old_shadow: Object = old_state.history.call("snapshot", coord)
	var new_shadow: Object = new_state.history.call("snapshot", coord)
	var same_result: bool = old_result == new_result
	var completed := int(old_result.slices) == 2 and int(new_result.slices) == 2
	var old_fed := int(old_result.fed)
	var new_fed := int(new_result.fed)
	var valid_feeds := old_fed == new_fed and (old_fed == 2 if require_two else old_fed >= 1)
	var same_fields := JSON.stringify(a.serialize(), "", true) == JSON.stringify(b.serialize(), "", true)
	var same_shadow := JSON.stringify(old_shadow.serialize(), "", true) == JSON.stringify(new_shadow.serialize(), "", true)
	var same_clock := float(old_state.history.call("clock")) == float(new_state.history.call("clock"))
	var same_times := old_state.times == new_state.times
	var same_reads := new_state.reads == old_state.reads
	print("UF_FAUNA_FOOD_HISTORY case=%s ref_fed=%d candidate_fed=%d gates=%d%d%d%d%d%d%d%d" %
		[label, old_fed, new_fed, int(same_result), int(completed), int(valid_feeds), int(same_fields),
			int(same_shadow), int(same_clock), int(same_times), int(same_reads)])
	_check(same_result and completed and valid_feeds and same_fields and same_shadow and same_clock and same_times and same_reads,
		"same historical fauna slices, feed results, payloads, journal and clock under " + label)
	return Vector2i(old_state.reads, new_state.reads)


func _edge_inputs() -> Dictionary:
	var coord := Vector2i(-2, 1)
	var east := coord + Vector2i.RIGHT
	var origin := Coords.chunk_to_world_origin(coord) + Vector2i(27, 16)
	var owner := _staged(coord, 4.0)
	var neighbour := _staged(east, 4.0)
	(owner.fauna_animals[0] as Dictionary)["pos"] = [origin.x, origin.y]
	# Both columns fall inside the eager search rectangle. A row-major dense
	# scan that prunes equal distances never asks about the east chunk.
	var owner_index := 16 * Coords.CHUNK_SIZE + 27
	var east_index := 16 * Coords.CHUNK_SIZE
	var recorded := true
	for time in [5.0, 10.0]:
		var a: Dictionary = owner.call("record_plant_history_event", time, owner_index, PlantRules.HISTORY_GRAZE, 0.25, false)
		var b: Dictionary = neighbour.call("record_plant_history_event", time, east_index, PlantRules.HISTORY_GRAZE, 0.25, false)
		recorded = recorded and bool(a.get("ok", false)) and bool(b.get("ok", false))
	var state := FoodState.new()
	state.history = History.new(Coords.SEED, false)
	state.history.call("add_chunk", owner)
	state.history.call("add_chunk", neighbour)
	state.history.call("begin_tick", 2)
	return {"owner": owner, "neighbour": neighbour, "state": state, "origin": origin,
		"east": east, "east_index": east_index, "recorded": recorded}


func _edge_projection(lane: Dictionary) -> Dictionary:
	var state: FoodState = lane.state
	var east: Vector2i = lane.east
	var owner: Object = lane.owner
	var neighbour: Object = lane.neighbour
	var a: Object = state.history.call("snapshot", owner.coord)
	var b: Object = state.history.call("snapshot", east)
	var cursors: Dictionary = state.history.get("_event_cursor_by_chunk")
	return {"owner": a.serialize(), "east": b.serialize(),
		"clock": state.history.call("clock"), "slices": state.history.call("last_tick_slices"),
		"remaining": state.history.call("remaining_tick_budget"),
		"owner_cursor": cursors.get(Coords.chunk_key(owner.coord)),
		"east_cursor": cursors.get(Coords.chunk_key(east)),
		"east_updated": b.plant_updated[int(lane.east_index)],
		"owner_live": owner.serialize(), "east_live": neighbour.serialize()}


func _test_edge(reference: Object, candidate: Object, require_difference := false) -> void:
	var a := _edge_inputs()
	var b := _edge_inputs()
	var old_state: FoodState = a.state
	var new_state: FoodState = b.state
	var old_ctx := {"plant_at_at_time": old_state.at}
	var new_ctx := {"plant_at_at_time": new_state.at}
	var first_a: Dictionary = reference.call("_find_food", a.owner, a.origin, Animals.HERBIVORE, old_ctx, 10.0)
	var first_b: Dictionary = candidate.call("_find_food", b.owner, b.origin, Animals.HERBIVORE, new_ctx, 10.0)
	var after_a := _edge_projection(a)
	var after_b := _edge_projection(b)
	var setup := bool(a.recorded) and bool(b.recorded) and int(after_a.owner_cursor) == 2 \
		and int(after_a.east_cursor) == 2 and is_equal_approx(float(after_a.east_updated), 10.0)
	var same_first: bool = first_a == first_b and first_a.get("world") == a.origin
	var same_pending := after_a == after_b
	# Advance real fauna through its first and second chronological slices;
	# then check both shadow projections, all journals, clock and real result.
	var old_result: Dictionary = reference.call("advance", a.owner, 20.0, Coords.SEED, old_ctx, 2)
	var new_result: Dictionary = candidate.call("advance", b.owner, 20.0, Coords.SEED, new_ctx, 2)
	var same_next: bool = old_result == new_result and int(old_result.slices) == 2 \
		and _edge_projection(a) == _edge_projection(b)
	var old_cell := old_state.at(Coords.chunk_to_world_origin(a.east) + Vector2i(0, 16), 20.0)
	var new_cell := new_state.at(Coords.chunk_to_world_origin(b.east) + Vector2i(0, 16), 20.0)
	var visible_same: bool = old_cell == new_cell and int(old_cell.get("species", Plants.NONE)) == Plants.BERRY_BUSH
	print("UF_FAUNA_FOOD_EDGE lane=%s setup=%d choice=%d pending=%d next=%d visible=%d" %
		["unsafe" if require_difference else "guarded", int(setup), int(same_first), int(same_pending), int(same_next), int(visible_same)])
	if require_difference:
		_check(setup and same_first and not same_pending and int(after_b.east_cursor) == 0,
			"blind pruning selects the same food but misses both pending east-chunk events")
		return
	_check(setup and same_first and same_pending and same_next and visible_same,
		"two replay chunks apply both pending journals during the first scan and agree in the next real slice")


func _test_direct(reference: Object) -> void:
	var coord := Vector2i(-2, 1)
	var chunk := _staged(coord, 4.0)
	var pos := Coords.chunk_to_world_origin(coord) + Vector2i(27, 16)
	var old_target: Dictionary = reference.call("_find_food", chunk, pos, Animals.HERBIVORE, {}, 10.0)
	var new_target := Fauna._find_food(chunk, pos, Animals.HERBIVORE, {}, 10.0)
	_check(old_target == new_target and new_target == {"world": pos, "distance": 0},
		"the pure direct-array path still selects the same food")


func _run() -> void:
	var reference := _reference()
	var unsafe := _reference(true)
	if reference == null or unsafe == null:
		quit(2)
		return
	_test_targets(reference)
	_test_edge(reference, Fauna.new())
	_test_edge(reference, unsafe, true)
	_test_direct(reference)
	var depleted := _historical(reference, 1.0, "near_empty", false)
	var plentiful := _historical(reference, 4.0, "plentiful", true)
	var reads := depleted + plentiful
	print("UF_FAUNA_FOOD_READS reference=%d candidate=%d" % [reads.x, reads.y])
	print("UF_FAUNA_FOOD_PARITY passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 9 else 1)
