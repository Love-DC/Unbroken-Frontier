extends SceneTree

## In-memory comparison against exhaustive row-major search and scalar growth.
## --headless --path godot --script res://scripts/world/test_plant_seed_sources.gd
const Chunk := preload("res://scripts/world/chunk_data.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Ecology := preload("res://scripts/world/plant_ecology.gd")
const Types := preload("res://scripts/world/plant_types.gd")
const Content := preload("res://scripts/rules/active_content.gd")
const TIME := 40.125
const CROP := 16

var calls: Array = []
var queries := 0
var callbacks := 0
var distances := {}
var species_seen := {}


func _initialize() -> void:
	var original := Content.plants
	Content.plants = [{"id": CROP, "name": "Test", "color": "#518733", "weight": 0.45,
		"max_biomass": 17.3, "regrow_rate": 0.123456789}]
	var ok := _check_sources(Vector2i(-5, -7)) and _check_sources(Vector2i(2, 0)) and _check_growth()
	Content.plants = original
	if not ok or callbacks == 0 or not distances.has_all([1, 2, 3]) or not species_seen.has(CROP):
		printerr("Plant parity failed ", queries, " ", callbacks, " ", distances, " ", species_seen)
		quit(1)
		return
	print("Plant parity passed: ", queries, " source searches, ", callbacks, " ordered callbacks and growth")
	quit()


func _provider(tile: Vector2i, time: float) -> Dictionary:
	calls.append([tile, time])
	# Make each answer depend on earlier calls, as in a stateful history view.
	var step := calls.size() % 5
	return {"species": CROP if step < 2 else Types.WILD, "biomass": 8.0 if step == 3 else 18.0,
		"corrupted": step == 4}


func _reference(chunk: Chunk, target: Vector2i, terrain: int) -> Dictionary:
	var best := {}
	var origin := Coords.chunk_to_world_origin(chunk.coord)
	for y in range(-3, 4):
		for x in range(-3, 4):
			if x == 0 and y == 0:
				continue
			var tile := target + Vector2i(x, y)
			var id := Ecology.cell_index(tile)
			var species: int
			var amount: float
			var corrupted: bool
			if id < 0:
				var entry := _provider(origin + tile, TIME)
				species = entry.species
				amount = entry.biomass
				corrupted = entry.corrupted
				id = Ecology.hash4(tile.x, tile.y, chunk.coord.x, chunk.coord.y) & 0x7fffffff
			else:
				species = chunk.plant_type[id]
				amount = chunk.plant_biomass[id]
				corrupted = chunk.corruption[id] != 0
			var distance := maxi(absi(x), absi(y))
			if species == Types.NONE or corrupted or Types.suitability(species, terrain) <= 0.0 \
					or distance > Types.seed_range(species) or amount < Types.mature_biomass(species):
				continue
			if best.is_empty() or distance < best.distance or (distance == best.distance and id < best.idx):
				best = {"idx": id, "species": species, "distance": distance}
	return best


func _check_sources(coord: Vector2i) -> bool:
	var chunk := Chunk.new(coord)
	for i in Ecology.CELL_COUNT:
		if i % 23 == 0:
			chunk.plant_type[i] = CROP if i % 2 == 0 else Types.WILD
			chunk.plant_biomass[i] = 15.0 if i % 7 else 1.0
			chunk.corruption[i] = int(i % 11 == 0)
	for i in Ecology.CELL_COUNT:
		var target := Vector2i(i % Ecology.CHUNK_SIZE, i / Ecology.CHUNK_SIZE)
		var terrain := Types.TERRAIN_GRASS if i % 9 else Types.TERRAIN_STONE
		calls = []
		var expected := _reference(chunk, target, terrain)
		var trace := calls
		calls = []
		var actual := Ecology._nearest_mature_source(chunk, target, terrain, _provider, TIME)
		if actual != expected or calls != trace:
			printerr("Source mismatch ", coord, " ", target, " ", expected, " ", actual)
			return false
		queries += 1
		callbacks += calls.size()
		if not actual.is_empty():
			distances[actual.distance] = true
			species_seen[actual.species] = true
	return true


func _check_growth() -> bool:
	var chunk := Chunk.new(Vector2i.ZERO)
	for i in Ecology.CELL_COUNT:
		chunk.plant_type[i] = [Types.WILD, Types.BERRY_BUSH, CROP][i % 3]
		chunk.plant_biomass[i] = float(i % 31) * 0.73
		chunk.plant_flags[i] = Types.FLAG_ROOTS if i % 13 else 0
		chunk.plant_updated[i] = [0.0, TIME, TIME - 0.001, TIME + 0.25][i % 4]
		chunk.corruption[i] = int(i % 17 == 0)
	var types := chunk.plant_type.duplicate()
	var amounts := chunk.plant_biomass.duplicate()
	var updated := chunk.plant_updated.duplicate()
	var flags := chunk.plant_flags.duplicate()
	var grown := 0
	var matured := []
	for i in Ecology.CELL_COUNT:
		if chunk.corruption[i] != 0:
			types[i] = Types.NONE
			amounts[i] = 0.0
			updated[i] = 0.0
			flags[i] = 0
			continue
		if flags[i] == 0 or updated[i] >= TIME:
			continue
		var before: float = amounts[i]
		var after := minf(Types.max_biomass(types[i]), before + Types.regrow_rate(types[i]) * (TIME - updated[i]))
		if after - before < 0.001:
			continue
		if before < Types.mature_biomass(types[i]) and after >= Types.mature_biomass(types[i]):
			matured.append(i)
		amounts[i] = after
		updated[i] = TIME
		grown += 1
	var result := Ecology.catch_up(chunk, TIME)
	return grown > 0 and not matured.is_empty() and chunk.ecology_dirty and chunk.plant_type == types \
		and chunk.plant_flags == flags and chunk.plant_biomass.to_byte_array() == amounts.to_byte_array() \
		and chunk.plant_updated.to_byte_array() == updated.to_byte_array() \
		and result == {"grown": grown, "matured": matured, "changed": true}
