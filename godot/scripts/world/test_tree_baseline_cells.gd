extends SceneTree

## Compare historical reads outside a tree view to fully generated chunks.
## Run with --headless --path godot --script res://scripts/world/test_tree_baseline_cells.gd
const Stream := preload("res://scripts/world/chunk_streamer.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")
const History := preload("res://scripts/world/tree_history_view.gd")
const Ecology := preload("res://scripts/world/tree_ecology.gd")
const Types := preload("res://scripts/world/tree_types.gd")


func _initialize() -> void:
	var checks := 0
	var growing := 0
	var corrupt := 0
	var empty := 0
	for seed in [Coords.SEED, 741239]:
		for enabled in [false, true]:
			var view := History.new(seed, enabled)
			for coord in [Vector2i.ZERO, Vector2i(-1, -2), Vector2i(27, -33), Vector2i(-48, 41)]:
				var chunk: Object = Generator.generate(coord, seed, {}, enabled)
				var origin := Coords.chunk_to_world_origin(coord)
				var stream := Stream.new()
				stream._active[chunk.key] = chunk
				var candidates := []
				for i in Ecology.CELL_COUNT:
					if chunk.tree_id[i] != Types.TREE_NONE and chunk.tree_growth[i] >= Types.GROWTH_MATURE and not chunk.corruption[i]:
						candidates.append(origin + Vector2i(i % Coords.CHUNK_SIZE, i / Coords.CHUNK_SIZE))
				var valid := stream.active_tree_tiles() == candidates and stream.active_tree_tiles(3) == candidates.slice(0, 3)
				stream.free()
				if not valid:
					printerr("Tree dispatch order changed ", coord)
					quit(1)
					return
				for i in Ecology.CELL_COUNT:
					var tile := origin + Vector2i(i % Coords.CHUNK_SIZE, i / Coords.CHUNK_SIZE)
					var id: int = chunk.tree_id[i]
					var initial: int = chunk.tree_growth[i]
					var corrupted := int(chunk.corruption[i]) != 0
					growing += int(id != Types.TREE_NONE and initial < Types.GROWTH_MAX)
					corrupt += int(corrupted)
					empty += int(not corrupted and id == Types.TREE_NONE)
					# Read out of order, at saturation and around a growth step.
					for at_time: float in [20.0, 1000.0, 4.999, 5.0, 0.0]:
						var growth := 0
						if id != Types.TREE_NONE:
							growth = mini(Types.GROWTH_MAX, initial + floori(at_time * Types.GROWTH_PER_SECOND))
						var expected := {"available": true, "tree_id": id, "growth": growth,
							"mature": growth >= Types.GROWTH_MATURE, "corrupted": corrupted}
						var observed := view.cell_at(tile, at_time)
						if observed != expected:
							printerr("Tree baseline mismatch ", seed, " ", enabled, " ", tile,
								" at ", at_time, " ", expected, " ", observed)
							quit(1)
							return
						observed.clear()
						checks += 1
				if view._baseline_cache.size() > Ecology.CELL_COUNT or view.clock() != 0.0:
					printerr("External tree reads exceeded cache bound or advanced replay")
					quit(1)
					return
				# A newly registered shadow must supersede the sampled origin.
				chunk.tree_id[0] = 123
				chunk.tree_growth[0] = Types.GROWTH_SEEDLING
				chunk.corruption[0] = 0
				view.add_chunk(chunk)
				if view.cell_at(origin, 0.0) != {"available": true, "tree_id": 123,
						"growth": Types.GROWTH_SEEDLING, "mature": false, "corrupted": false}:
					printerr("Registered tree chunk lost precedence")
					quit(1)
					return
	if growing == 0 or corrupt == 0 or empty == 0:
		printerr("Insufficient tree origin coverage ", growing, " ", corrupt, " ", empty)
		quit(1)
		return
	print("Tree origin parity: ", checks, " reads, growing=", growing, " corrupted=", corrupt, " empty=", empty)
	quit()
