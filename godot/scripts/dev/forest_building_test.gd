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
	if not folder.is_empty() and not label.is_empty():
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
	if not await _homestead(colony, buildings, trees, plants, before):
		quit(1)
		return
	if not await _facilities(colony, buildings, camera):
		quit(1)
		return
	var replacement := Colony.new()
	replacement.place_building("wood_wall", BENCH)
	var loaded := colony.deserialize(replacement.serialize())
	assert(loaded and trees.rendered_tree_kind(BENCH) == -1)
	await process_frame
	await process_frame
	var calls := buildings.draw_calls
	loaded = colony.deserialize({})
	await process_frame
	await process_frame
	assert(not loaded and buildings.draw_calls == calls)
	fog.hidden = true
	trees.set_occupancy_source(null)
	assert(trees.rendered_tree_kind(BENCH) == -1)
	fog.hidden = false
	trees.refresh_tile(BENCH)
	colony.remove_building("building:1")
	colony.place_building("wood_wall", BENCH)
	assert(trees.rendered_tree_kind(BENCH) == 1)
	ground.hide()
	plants.hide()
	trees.hide()
	camera.position = Vector2.ZERO
	if not await _check_seams(buildings):
		quit(1)
		return
	if not await _check_streaming(buildings, camera):
		quit(1)
		return
	print("[FOREST_RESULT] ok=true")
	quit()


## Compare retained batches to a full rebuild after every boundary edit.
func _check_seams(view: Node2D) -> bool:
	var site := Colony.new()
	view.set_colony(site)
	for tile in [Vector2i(-2,-1), Vector2i(0,-1), Vector2i(-1,-2), Vector2i(-1,0), Vector2i(8,0)]:
		site.place_building("wood_wall", tile)
	var initial := await _capture("")
	var calls: int = view.draw_calls
	var plan := site.place_blueprint("wood_door", Vector2i(-1,-1))
	var planned := await _capture("")
	assert(view.draw_calls - calls == 1)
	assert(planned.get_data() != initial.get_data())
	calls = view.draw_calls
	site.deliver_material(plan.id, "wood.log", 3)
	site.advance_construction(plan.id, 5.)
	var joined := await _capture("")
	assert(view.draw_calls - calls == 3)
	assert(joined.get_data() != planned.get_data())
	view.set_colony(null)
	view.set_colony(site)
	var fresh := await _capture("")
	assert(fresh.get_data() == joined.get_data())
	site.remove_building(plan.id)
	var reopened := await _capture("")
	assert(reopened.get_data() == initial.get_data())
	# Both sprite and station cross a seam. The station covers an existing wall.
	var bench := site.place_building("research_bench", Vector2i(7,-1))
	assert(bench.ok)
	site.place_building("wood_wall", Vector2i(7,0))
	var station := await _capture("")
	var marker := station.get_pixelv(station.get_size() / 2 + Vector2i(464, 10))
	assert(marker.g > .7 and marker.b > .8)
	site.remove_building(bench.id)
	var erased := await _capture("")
	view.set_colony(null)
	view.set_colony(site)
	fresh = await _capture("")
	assert(fresh.get_data() == erased.get_data())
	view.set_colony(null)
	site.place_building("wood_wall", Vector2i.ZERO)
	await _capture("")
	assert(view.get_child_count() == 0)
	return true


func _check_streaming(view: Node2D, camera: Camera2D) -> bool:
	var site := Colony.new()
	var far_tile := Vector2i(-4097, 4095)
	for x in 12:
		site.place_building("wood_wall", Vector2i(x - 6, 0))
	var canonical := site.serialize()
	var unordered := canonical.duplicate(true)
	unordered.buildings.reverse()
	var loaded := site.deserialize(unordered)
	assert(loaded and site.serialize() == canonical)
	var snapshot := site.occupied_tiles()
	snapshot.clear()
	assert(site.occupied_tiles().size() == 12)
	view.set_colony(site)
	var home := await _capture("")
	var calls: int = view.draw_calls
	var door := site.place_blueprint("wood_door", far_tile)
	site.deliver_material(door.id, "wood.log", 3)
	site.advance_construction(door.id, 5.)
	site.place_building("wood_wall", far_tile + Vector2i.RIGHT)
	var pending := site.place_blueprint("wood_wall", far_tile + Vector2i.DOWN)
	site.remove_building(pending.id)
	await _capture("")
	assert(view.draw_calls == calls and view.drawn_buildings == 12)
	camera.position = Vector2(far_tile) * 16.
	var away := await _capture("")
	assert(view.drawn_buildings == 2 and view.drawn_blueprints == 0)
	assert(view.get_child_count() == 2)
	view.set_colony(null)
	view.set_colony(site)
	var fresh := await _capture("")
	assert(away.get_data() == fresh.get_data())
	camera.position = Vector2.ZERO
	var again := await _capture("")
	assert(again.get_data() == home.get_data())
	site.remove_building(door.id)
	camera.zoom = Vector2.ONE * .5
	camera.position = Vector2(far_tile) * 16.
	await _capture("")
	assert(view.drawn_buildings == 1 and view.get_child_count() == 1)
	loaded = site.deserialize(unordered)
	await _capture("")
	assert(loaded and view.get_child_count() == 0)
	camera.position = Vector2.ZERO
	camera.zoom = Vector2.ONE * 4.
	again = await _capture("")
	assert(again.get_data() == home.get_data())
	return true


func _facilities(colony: Colony, buildings: Node2D, camera: Camera2D) -> bool:
	var saved := colony.serialize()
	var live := colony.place_building("wood_storage", Vector2i(13, 15))
	var workshop := colony.place_blueprint("wood_workshop", Vector2i(15, 15))
	assert(live.ok and workshop.ok)
	var planned := await _capture("timber_plan")
	assert(buildings.drawn_blueprints == 1 and buildings.drawn_buildings == buildings.drawn_sprite_buildings)
	colony.deliver_material(workshop.id, "wood.log", 8)
	colony.advance_construction(workshop.id, 10.)
	var completed := await _capture("timber_live")
	assert(buildings.drawn_blueprints == 0 and planned.get_data() != completed.get_data())
	var storehouse := colony.place_building("wood_storehouse", Vector2i(17, 15))
	assert(storehouse.ok)
	await _capture("timber_gallery")
	assert(buildings.drawn_sprite_buildings == buildings.drawn_buildings)
	camera.zoom = Vector2.ONE
	await _capture("timber_normal")
	camera.zoom = Vector2.ONE * 4
	var pair := Colony.new()
	for x in range(8,24):
		pair.place_building("wood_door" if x in [15,16] else "wood_wall", Vector2i(x,16))
	for y in range(12,21):
		if y != 16:
			pair.place_building("wood_door" if y == 15 else "wood_wall", Vector2i(12,y))
	var reloaded := colony.deserialize(pair.serialize())
	assert(reloaded)
	camera.position = Vector2(256,264)
	camera.zoom = Vector2.ONE * 8
	var closed := await _capture("door_closed")
	var first := Node2D.new()
	var second := Node2D.new()
	root.add_child(first)
	root.add_child(second)
	first.position = Vector2(248,248)
	second.position = Vector2(0,0)
	buildings.animate_doors([first,second], .055)
	var half := await _capture("door_half")
	buildings.animate_doors([first,second], .1)
	var opened := await _capture("door_open")
	assert(closed.get_data() != half.get_data() and half.get_data() != opened.get_data())
	var centre := opened.get_size() / 2
	for x in range(-92,93):
		assert(opened.get_pixelv(centre + Vector2i(x,0)) != closed.get_pixelv(centre + Vector2i(x,0)))
	for i in range(-175,176):
		var horizontal := closed.get_pixelv(centre + Vector2i(320+i,0))
		var vertical := closed.get_pixelv(centre + Vector2i(-448,i))
		assert(horizontal.r > horizontal.g and vertical.r > vertical.g)
	first.position = Vector2.ZERO
	second.position = Vector2(264,264)
	buildings.animate_doors([first,second], .6)
	second.position = Vector2.ZERO
	buildings.animate_doors([first,second], 0.)
	var held := await _capture("")
	assert(held.get_data() == opened.get_data())
	buildings.animate_doors([first,second], .5)
	var shut := await _capture("")
	assert(shut.get_data() == closed.get_data())
	first.position = Vector2(200,248)
	buildings.animate_doors([first], .2)
	var rotated := await _capture("")
	assert(rotated.get_pixelv(centre + Vector2i(-448,-128)) != closed.get_pixelv(centre + Vector2i(-448,-128)))
	first.queue_free()
	second.queue_free()
	camera.position = Vector2(256,256)
	camera.zoom = Vector2.ONE * 4
	return colony.deserialize(saved)


## A worktop crosses the region boundary at x=16. Removing furniture should
## uncover the floor, and only removing the last layer should reveal foliage.
func _homestead(colony: Object, view: Node2D, trees: Node, plants: Node, before: Image) -> bool:
	colony.add_research_seconds("deep_drilling", 100.0)
	colony.add_research_seconds("ground_penetrating_scanner", 100.0)
	var fixtures := []
	var floors := []
	for y in range(14, 18):
		for x in range(13, 19):
			var floor_tile: Dictionary = colony.place_building("wood_floor", Vector2i(x,y))
			assert(floor_tile.ok)
			floors.append(floor_tile.id)
	var bare := await _capture("")
	for spec in [["wood_bed", 13, 14], ["wood_cookstove", 15, 15], ["wood_food_bin", 18, 14],
			["wood_table", 15, 17], ["wood_chair", 14, 17], ["wood_chair", 16, 17],
			["basic_generator", 8, 14], ["power_conduit", 10, 15], ["power_conduit", 11, 15],
			["underground_scanner", 21, 14], ["deep_driller", 21, 17]]:
		var placed: Dictionary = colony.place_building(spec[0], Vector2i(spec[1], spec[2]))
		assert(placed.ok, str(spec))
		fixtures.append(placed.id)
	var room := await _capture("homestead")
	assert(room.get_data() != bare.get_data())
	view.set_colony(null)
	view.set_colony(colony)
	var rebuilt := await _capture("")
	assert(room.get_data() == rebuilt.get_data())
	for id in fixtures:
		colony.remove_building(id)
	var cleared := await _capture("")
	assert(cleared.get_data() == bare.get_data())
	assert(trees.rendered_tree_kind(BENCH) == -1 and plants.rendered_plant_atlas(SECOND) == -1)
	for id in floors:
		colony.remove_building(id)
	var restored := await _capture("")
	return restored.get_data() == before.get_data()
