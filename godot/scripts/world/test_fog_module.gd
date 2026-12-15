extends SceneTree

## godot --headless --path godot --script res://scripts/world/test_fog_module.gd
const Fog = preload("res://scripts/world/fog_controller.gd")
const FogRule = preload("res://scripts/mods/fog_of_war.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const View = preload("res://scripts/world/chunk_view.gd")
const World = preload("res://scripts/world/chunk_streamer.gd")
const Data = preload("res://scripts/world/chunk_data.gd")
const Walk = preload("res://scripts/world/walkability.gd")
const Routes = preload("res://scripts/world/navigation_service.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const OPEN := {"uf.fog_of_war": false}
const TILE := Vector2i(-2, -3)
const OTHER := Vector2i(-8, -9)
var checks := 0
var failures := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _init() -> void:
	_run()
	print("Fog module: %d/%d" % [checks - failures, checks])
	quit(0 if failures == 0 and checks == 39 else 1)


func _run() -> void:
	var world := World.new()
	var layer := View.new()
	layer._build_tileset()
	world.set_view(layer)
	var fog := Fog.new()
	fog.configure(layer, world, FogRule.create_visibility_provider(world, OPEN))
	var state := fog.state
	layer.set_fog_state(state)
	var default_fog := Fog.new()
	default_fog.configure(null, world, FogRule.create_visibility_provider(world, {}))
	var data := Data.new(Coords.world_to_chunk(TILE))
	data.tiles.fill(2)
	var local := Coords.world_to_local_tile(TILE)
	data.set_surface_ore(local, 1, 1)
	var i := local.y * Coords.CHUNK_SIZE + local.x
	data.plant_type[i] = 2
	data.plant_biomass[i] = 100.0
	data.fauna_animals.append({"id": "test", "species": 1, "pos": [TILE.x, TILE.y]})
	data.add_ground_items(local, "wood.log", 2)
	check(state.get_state(TILE) == Memory.UNEXPLORED, "No fabricated visibility before apply")
	world._apply_chunk(data, data.coord, data.key)
	check(layer.rendered_atlas(TILE) == 2, "First terrain paint uses live grass, not black")
	var stats := world.get_tile_ops_stats()
	check(stats.last_frame_ops == 1024 and stats.budget_exceeded == 0, "One apply, no extra pass")
	check(default_fog.state.get_state(TILE) == Memory.UNEXPLORED, "Default world stays fogged")
	check(default_fog.state.get_remembered_terrain(TILE) == -1, "No default terrain leak")
	check(default_fog.state.get_remembered_ore(TILE).ore_id == 0, "No default resource leak")
	check(not default_fog.state.get_remembered_plant(TILE).known, "No default plant leak")
	for selection in [{"uf.fog_of_war": true}, {"uf.fog_of_war": 0}, {"other": false}]:
		var gated := Fog.new()
		gated.configure(null, world, FogRule.create_visibility_provider(world, selection))
		check(not gated.state.is_visible(TILE), "Only an explicit false opens resident cells")
	check(state.get_state(TILE) == Memory.VISIBLE and state.is_explored(TILE), "Open negative tile")
	check(state.has_visible_key("-2,-3") and state.visible_keys().has("-2,-3"), "Area order keys")
	check(state.visible_count() == 1024 and state.explored_keys().size() == 1024, "Finite projection")
	check(not state.is_visible(Vector2i.ZERO), "Adjacent unloaded chunk stays hidden")
	check(state.get_remembered_terrain(TILE) == 2, "Live terrain for map")
	check(state.get_remembered_plant(TILE).mature, "Live mature berry bush")
	check(state.get_remembered_fauna(TILE).species == 1, "Live herd")
	data.fauna_animals.clear()
	check(not state.get_remembered_fauna(TILE).known, "Moving herd is not cached")
	check(state.get_remembered_ore(TILE).ore_remaining == 1, "Live surface ore")
	check(state.remembered_ore_tiles() == [TILE], "Negative mining target")
	check(state.is_visible(TILE) and world.get_ground_items_at(TILE).items.size() == 1, "Item gate")
	data.mine_one_unit(local)
	check(state.remembered_ore_tiles().is_empty(), "Exhausted cell not a mining target")
	check(state.get_remembered_ore(TILE).ground_count == 1, "Newly mined pile seen")
	check(state.serialize().cells.is_empty(), "Remote inspection writes no observations")
	var walk := Walk.new()
	walk.configure(world, null, null)
	var routes := Routes.new()
	routes.configure(walk)
	check(routes.find_path(OTHER, TILE).ok, "Revealed grass reachable")
	walk.set_dynamic_blocked(TILE, true)
	check(routes.find_path(OTHER, TILE).status == Routes.STATUS_TARGET_BLOCKED,
			"Visibility does not override navigation")
	var pawn := Node2D.new()
	pawn.global_position = Memory.tile_center_world(OTHER)
	fog.set_colonists([pawn])
	fog.set_circle_radius(1)
	fog.refresh_visible()
	var save := state.serialize()
	check(save.cells.size() == 5, "Only physical sight persists")
	var restored := Fog.new()
	restored.configure(null, world)
	check(restored.state.deserialize(save), "Open-mode save loads under standard fog")
	check(restored.state.get_state(OTHER) == Memory.EXPLORED, "Real observation remembered")
	check(restored.state.get_state(TILE) == Memory.UNEXPLORED, "No camera-scouted memory")
	check(state.deserialize(save) and state.is_visible(TILE), "World binding survives restore")
	world._queue_erase(data.key)
	check(state.get_state(TILE) == Memory.UNEXPLORED, "Queued erase removes live access")
	check(state.get_state(OTHER) == Memory.EXPLORED, "Unloaded actual observation retained")
	check(state.visible_keys().is_empty() and state.visible_count() == 0, "No stale area orders")
	check(not state.get_remembered_plant(TILE).known, "No unloaded live plant leak")
	pawn.global_position = Memory.tile_center_world(Vector2i.ZERO)
	fog.refresh_visible()
	check(state.serialize() == save, "Unloaded sight creates no empty records")
	pawn.free()
	layer.free()
	world.free()

	# The same registration order must NOT reveal a tile under legacy fog.
	var standard := World.new()
	var normal := View.new()
	normal._build_tileset()
	standard.set_view(normal)
	var legacy := Fog.new()
	legacy.configure(normal, standard)
	normal.set_fog_state(legacy.state)
	standard._apply_chunk(data, data.coord, data.key)
	check(normal.rendered_atlas(TILE) == View.UNEXPLORED_ROW, "Legacy first paint remains dark")
	check(legacy.state.deserialize(save), "Standard fog restores old observation memory")
	legacy.refresh_all_visible_cells()
	check(normal.rendered_atlas(OTHER) == View.DIM_ROW_OFFSET + 2, "Remembered terrain remains dim")
	normal.free()
	standard.free()
