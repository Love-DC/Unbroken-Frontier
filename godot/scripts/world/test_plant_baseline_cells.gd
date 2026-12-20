extends SceneTree

## Compare one-cell historical reads to the complete generation pipeline.
## No saves. Run with --headless --path godot --script res://scripts/world/test_plant_baseline_cells.gd
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")
const History := preload("res://scripts/world/plant_history_view.gd")
const Ecology := preload("res://scripts/world/plant_ecology.gd")
const Types := preload("res://scripts/world/plant_types.gd")
const Content := preload("res://scripts/rules/active_content.gd")

func _initialize() -> void:
	var checks := 0
	var species := {}
	var corrupt := 0
	var original := Content.plants
	for seed in [Coords.SEED, 741239]:
		if seed != Coords.SEED:
			Content.plants = [{"id": 7, "name": "test", "color": "#889944", "weight": 2.0, "max_biomass": 17.3}]
		for enabled in [false, true]:
			var view := History.new(seed, enabled)
			var origins := {}
			var cached := History.new(seed, enabled, null, origins)
			for coord in [Vector2i.ZERO, Vector2i(-1, -2), Vector2i(27, -33), Vector2i(-48, 41)]:
				var chunk: Object = Generator.generate(coord, seed, {}, enabled)
				var origin := Coords.chunk_to_world_origin(coord)
				origins[Coords.chunk_key(coord)] = Generator.generate_ecology_baseline(coord, seed, {}, enabled)
				for i in Ecology.CELL_COUNT:
					var tile := origin + Vector2i(i % Coords.CHUNK_SIZE, i / Coords.CHUNK_SIZE)
					var observed := view.cell_at(tile, 20.0)
					var expected := {"species": int(chunk.plant_type[i]), "biomass": float(chunk.plant_biomass[i]),
						"corrupted": int(chunk.corruption[i]) != 0}
					if observed != expected or cached._spread_cell(tile, 20.0) != expected:
						printerr("Origin mismatch ", seed, " ", tile, " ", observed, " ", expected)
						quit(1)
						return
					observed.biomass = -1.0
					if view.cell_at(tile, 40.0) != expected:
						printerr("Historical baseline leaked mutable state")
						quit(1)
						return
					checks += 1
					species[expected.species] = true
					corrupt += int(expected.corrupted)
	Content.plants = original
	if corrupt == 0 or not species.has(7) or not species.has(Types.WILD) or not species.has(Types.BERRY_BUSH):
		printerr("Insufficient origin coverage ", species, " ", corrupt)
		quit(1)
		return
	print("Plant origin parity: ", checks, " cells, corrupted=", corrupt, " species=", species.keys())
	quit()
