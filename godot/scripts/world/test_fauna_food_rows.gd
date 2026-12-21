extends SceneTree

## Compare every eligibility bit with independent per-cell timed queries.
const Fauna := preload("res://scripts/world/fauna_ecology.gd")
const Animals := preload("res://scripts/world/fauna_types.gd")
const Stream := preload("res://scripts/world/chunk_streamer.gd")
const Chunk := preload("res://scripts/world/chunk_data.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const History := preload("res://scripts/world/plant_history_view.gd")
const Plants := preload("res://scripts/world/plant_types.gd")
const Rules := preload("res://scripts/world/plant_ecology.gd")
const OWNER := Vector2i(-1, -1)


class ReferenceHistory extends History:
	func _spread_cell(tile: Vector2i, time: float) -> Dictionary:
		return cell_at(tile, time)


func fixture(reference := false) -> Stream:
	var stream := Stream.new()
	var view: History = ReferenceHistory.new(Coords.SEED, false) if reference else History.new(Coords.SEED, false)
	for y in range(-2, 1):
		for x in range(-2, 1):
			var data := Chunk.new(Vector2i(x, y))
			data.tiles.fill(Plants.TERRAIN_GRASS)
			data.plant_next_slice = 0.0
			for idx in 1024:
				if idx % 5 == 0:
					continue
				data.plant_type[idx] = Plants.BERRY_BUSH
				data.plant_flags[idx] = Plants.FLAG_ROOTS
				data.plant_biomass[idx] = float(idx % 8) / 2.0
				data.corruption[idx] = int(idx % 23 == 0)
			if x == -2:
				data.record_plant_history_event(5.0, 31, Rules.HISTORY_GRAZE, 1.0, false)
			data.record_plant_history_event(45.0, 5, Rules.HISTORY_GRAZE, 1.0, false)
			view.add_chunk(data)
			# Mix live, future-stamped and fully historical cells within a row.
			if x == 0:
				data.plant_history_checkpoint_time = 11.0
			for idx in range(0, 1024, 3):
				data.plant_updated[idx] = 12.0
				data.plant_biomass[idx] = 0.0
			stream._active[data.key] = data
	view.begin_tick(2)
	stream._fauna_history_by_chunk[Coords.chunk_key(OWNER)] = {"view": view}
	return stream


class ChangingArchive extends RefCounted:
	var reads := 0

	func event_count(_key: String) -> int:
		return 1

	func has_unapplied_events(_key: String, _checkpoint: float) -> bool:
		reads += 1
		return reads % 2 == 0

	func has_applied_event_after(_key: String, _time: float, _checkpoint: float) -> bool:
		return false


# The first scan must see a change in archive eligibility mid-row. The
# next scan, at the same timestamp, must see a bite from the prior animal.
func check_new_scan() -> bool:
	var stream := Stream.new()
	var live := Chunk.new(OWNER)
	var archive := ChangingArchive.new()
	var start := Coords.chunk_to_world_origin(OWNER)
	live.plant_next_slice = 0.0
	live.plant_type.fill(Plants.WILD)
	live.plant_biomass.fill(1.0)
	live.set_plant_history_archive_source(archive, live.key)
	stream._active[live.key] = live
	var row := stream._prepare_fauna_food_scan(live, live.key, OWNER)
	var first: PackedByteArray = row.call(start, 4, 10.0, 1.0)
	live.plant_biomass[0] = 0.0
	row = stream._prepare_fauna_food_scan(live, live.key, OWNER)
	var second: PackedByteArray = row.call(start, 4, 10.0, 1.0)
	stream.free()
	return archive.reads == 8 and first == PackedByteArray([1, 0, 1, 0]) and second == PackedByteArray([0, 0, 1, 0])


# The packed scan must preserve the row-major tie break and must still
# observe every row, even when a meal at the origin already won.
var observed := 0
var pattern := 0


func _row(start: Vector2i, width: int, _at: float, _bite: float) -> PackedByteArray:
	var out := PackedByteArray()
	for x in width:
		out.append(int(not _cell(start + Vector2i(x, 0), _at).is_empty()))
	observed += 1
	return out


func _cell(tile: Vector2i, _at: float) -> Dictionary:
	if pattern == 0 or posmod(tile.x * 13 + tile.y * 17 + pattern, pattern + 1) != 0:
		return {}
	return {"species": Plants.WILD, "biomass": 999.0}


func check_winners() -> bool:
	var species := Animals.HERBIVORE
	var width := 2 * Animals.activity_radius(species) + 1
	var ctx := {"_prepare_fixed_timed_food_scan": func(): return _row}
	for n in 96:
		observed = 0
		pattern = n
		var start := Vector2i(n - 32, -n)
		var expected := Fauna._find_food(null, start, species, {"plant_at_at_time": _cell}, 20.0)
		if Fauna._find_food(null, start, species, ctx, 20.0) != expected or observed != width:
			return false
	return true


func _initialize() -> void:
	var fast := fixture()
	var reference := fixture(true)
	var key := Coords.chunk_key(OWNER)
	var checked := 0
	var different := int(not check_new_scan()) + int(not check_winners())
	for at in [10.0, 20.0, 30.0]:
		for bite in [1.0, 4.0, 6.25]:
			var row := fast._prepare_fauna_food_scan(fast._active[key], key, OWNER)
			for y in range(-35, 4):
				var start := Vector2i(-38, y)
				var mask: PackedByteArray = row.call(start, 45, at, bite)
				for x in 45:
					var cell := reference._fauna_plant_at_at_time(start + Vector2i(x, 0), at, reference._active[key], key, OWNER)
					var expected := int(not cell.is_empty() and not cell.corrupted and cell.species != Plants.NONE and cell.biomass >= bite)
					different += int(mask[x] != expected)
					checked += 1
		var original := {"plant_at_at_time": reference._fauna_plant_at_at_time.bind(reference._active[key], key, OWNER)}
		var survey := {"_timed_food_total": fast._fauna_food_total.bind(fast._active[key], key, OWNER)}
		for y in range(-34, 3):
			for x in range(-35, 4, 3):
				var tile := Vector2i(x, y)
				var expected := Fauna._local_food(null, tile, Animals.HERBIVORE, original, at)
				var observed_total := Fauna._local_food(null, tile, Animals.HERBIVORE, survey, at)
				different += int(expected != observed_total)
	for data: Chunk in fast._active.values():
		var actual: Chunk = fast._fauna_history_by_chunk[key].view.snapshot(data.coord)
		var expected: Chunk = reference._fauna_history_by_chunk[key].view.snapshot(data.coord)
		different += int(actual.serialize() != expected.serialize())
	fast.free()
	reference.free()
	print("Food scan cells=", checked, " differences=", different)
	quit(int(different != 0))
