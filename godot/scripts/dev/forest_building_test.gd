extends SceneTree

## Fixed GPU fixture. Set UF_ART_OUTPUT to an existing directory for captures.
const Colony = preload("res://scripts/world/colony_state.gd")
const BENCH := Vector2i(15, 15)
const SECOND := BENCH + Vector2i.RIGHT

class Sight:
	var hidden := false
	func get_state(_tile: Vector2i) -> int:
		return 0 if hidden else 2


func _initialize() -> void:
	_run.call_deferred()


func _capture(label: String) -> Image:
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	var folder := OS.get_environment("UF_ART_OUTPUT")
	if not folder.is_empty():
		var error := image.save_png(folder.path_join(label + ".png"))
		assert(error == OK)
	return image


func _run() -> void:
	var colony := Colony.new()
	var data := preload("res://scripts/world/chunk_data.gd").new()
	var ground := preload("res://scripts/world/chunk_view.gd").new()
	var plants := preload("res://scripts/world/plant_view.gd").new()
	var trees := preload("res://scripts/world/tree_view.gd").new()
	var buildings := preload("res://scripts/world/building_view.gd").new()
	var fog := Sight.new()
	var camera := Camera2D.new()
	camera.position = Vector2(256, 256)
	camera.zoom = Vector2.ONE * 4
	root.add_child(camera)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1412
	for i in 1024:
		var pos := Vector2i(i % 32, i / 32)
		var forest := pos.distance_to(BENCH) > 4.5 + rng.randf() * 2.
		data.tiles[i] = 3 if forest else 2
		if (forest and rng.randf() < .33) or pos == BENCH:
			data.tree_id[i] = i + 1
			data.tree_growth[i] = 100 if pos == BENCH or rng.randf() > .12 else 0
		elif pos == SECOND or rng.randf() < (.30 if forest else .07):
			data.plant_type[i] = 2 if rng.randf() < .3 else 1
			data.plant_biomass[i] = 100.
	ground.painted_ground = true
	plants.painted_plants = true
	trees.painted_trees = true
	for layer in [ground, plants, trees]:
		root.add_child(layer)
		layer.set_fog_state(fog)
		layer.apply_chunk(data)
	root.add_child(buildings)
	buildings.set_colony(colony)
	for layer in [plants, trees]:
		layer.set_occupancy_source(colony)
	for x in range(12,20):
		colony.place_building("wood_wall", Vector2i(x,13))
		if x != 17:
			colony.place_building("wood_door" if x == 14 else "wood_wall", Vector2i(x,18))
	for y in range(14,18):
		colony.place_building("wood_wall", Vector2i(12,y))
		colony.place_building("wood_wall", Vector2i(19,y))
	var before := await _capture("grove")
	assert(trees.rendered_tree_kind(BENCH) == 1 and plants.rendered_plant_atlas(SECOND) >= 0)
	var plan := colony.place_blueprint("research_bench", BENCH)
	assert(plan.ok)
	assert(trees.rendered_tree_kind(BENCH) == -1 and plants.rendered_plant_atlas(SECOND) == -1)
	await _capture("plan")
	assert(buildings.drawn_blueprints == 1)
	var delivery := colony.deliver_material(plan.id, "wood.log", 6)
	assert(delivery.ok)
	var progress := colony.advance_construction(plan.id, 8.)
	assert(progress.completed)
	await _capture("built")
	assert(buildings.drawn_blueprints == 0)
	var removed := colony.remove_building(plan.id)
	assert(removed)
	var after := await _capture("restored")
	assert(before.get_data() == after.get_data())
	var replacement := Colony.new()
	replacement.place_building("wood_wall", BENCH)
	var loaded := colony.deserialize(replacement.serialize())
	assert(loaded and trees.rendered_tree_kind(BENCH) == -1)
	var revision := colony.building_revision()
	loaded = colony.deserialize({})
	assert(not loaded and colony.building_revision() == revision)
	fog.hidden = true
	trees.set_occupancy_source(null)
	assert(trees.rendered_tree_kind(BENCH) == -1)
	fog.hidden = false
	trees.refresh_tile(BENCH)
	colony.remove_building("building:1")
	colony.place_building("wood_wall", BENCH)
	assert(trees.rendered_tree_kind(BENCH) == 1)
	print("[FOREST_RESULT] ok=true")
	quit()
