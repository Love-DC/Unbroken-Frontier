extends SceneTree
const Generator := preload("res://scripts/world/chunk_generator.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Fog := preload("res://scripts/world/exploration_state.gd")
const Ore := preload("res://scripts/world/ore_view.gd")
const Plant := preload("res://scripts/world/plant_view.gd")
const Trees := preload("res://scripts/world/tree_view.gd")

func _initialize() -> void:
	run.call_deferred()

func percentile(values: Array[int], fraction: float) -> int:
	values.sort()
	return values[mini(values.size() - 1, ceili(values.size() * fraction) - 1)]

func fingerprint(layers: Array) -> String:
	var result := []
	for layer: TileMapLayer in layers:
		var cells := layer.get_used_cells()
		cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
		var row := []
		for at: Vector2i in cells:
			row.append([at, layer.get_cell_source_id(at), layer.get_cell_atlas_coords(at), layer.get_cell_alternative_tile(at)])
		result.append(row)
	return JSON.stringify(result).sha256_text()

func run() -> void:
	var layers := [Ore.new(), Plant.new(), Trees.new()]
	var fog := Fog.new()
	var chunks := []
	for layer: TileMapLayer in layers:
		root.add_child(layer)
		layer.call("set_fog_state", fog)
	for y in range(-1, 2):
		for x in range(-3, 4):
			var data: Object = Generator.generate(Vector2i(x, y))
			chunks.append(data)
			var origin: Vector2i = Coords.chunk_to_world_origin(data.coord)
			# A fixed mixture of remembered and visible cells, with the majority
			# of chunks still off-screen/fogged. Uses actual generator data.
			if absi(x) > 1:
				continue
			for ly in Coords.CHUNK_SIZE:
				for lx in Coords.CHUNK_SIZE:
					if (lx + ly) % 3 != 0:
						continue
					var at := Vector2i(lx, ly)
					fog.mark_visible(origin + at, data.get_tile(at),
						{"ore_id": data.get_surface_ore_id(at), "remaining": data.get_surface_ore_remaining(at)},
						Fog.encode_plant(data.get_plant_type(at), data.is_plant_mature(at), data.is_corrupted(at)))
	fog.clear_visible()
	for data: Object in chunks:
		var origin: Vector2i = Coords.chunk_to_world_origin(data.coord)
		if absi(data.coord.x) > 1:
			continue
		for ly in Coords.CHUNK_SIZE:
			for lx in Coords.CHUNK_SIZE:
				if (lx + ly) % 5 == 0:
					fog.mark_visible(origin + Vector2i(lx, ly), -1)
	var initial := []
	for data: Object in chunks:
		initial.append(data.serialize_for_save())
	var t: Array[int] = []
	for round_no in 15:
		for data: Object in chunks:
			var start := Time.get_ticks_usec()
			for layer: TileMapLayer in layers:
				layer.call("apply_chunk", data)
			if round_no > 1:
				t.append(Time.get_ticks_usec() - start)
		if round_no == 2:
			print("VISUAL ",fingerprint(layers))
			print("DRAWN ", layers.map(func(layer: TileMapLayer) -> int: return layer.get_used_cells().size()))
		for data: Object in chunks:
			for layer: TileMapLayer in layers:
				layer.call("erase_chunk", data)
		if layers.any(func(layer: TileMapLayer) -> bool: return not layer.get_used_cells().is_empty()):
			quit(1)
			return
	for data: Object in chunks:
		for layer: TileMapLayer in layers:
			layer.call("apply_chunk", data)
	for layer: TileMapLayer in layers:
		layer.call("reset_view")
		if not layer.get_used_cells().is_empty():
			quit(1)
			return
	var final := []
	for data: Object in chunks:
		final.append(data.serialize_for_save())
	var ok := JSON.stringify(final).sha256_text() == JSON.stringify(initial).sha256_text()
	print("PACKED ", JSON.stringify(final).sha256_text(), " unchanged=", ok)
	print("LAYER_APPLY n=", t.size(), " p50=", percentile(t, 0.50), " p95=", percentile(t, 0.95), " p99=", percentile(t, 0.99))
	quit(0 if ok else 1)
