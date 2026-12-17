extends SceneTree
const Fog = preload("res://scripts/world/fog_controller.gd")
const Streamer = preload("res://scripts/world/chunk_streamer.gd")
const Data = preload("res://scripts/world/chunk_data.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Tile = Vector2i(-2, -4)
const Cross = Vector2i(1, -4)
var checks := 0
var same := true

func _initialize() -> void:
	probe.call_deferred()

func expect(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		same = false
		printerr("FAIL ", msg)

func match_step(old: FogController, sampled: FogController, tag: String) -> void:
	var a: Array = old.refresh_visible()
	var b: Array = sampled.refresh_visible()
	expect(a == b and old.stats() == sampled.stats() and old.state.serialize() == sampled.state.serialize() \
		and old.state.visible_keys() == sampled.state.visible_keys(), tag)

func probe() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_cmdline_user_args() != PackedStringArray(["--uf-fog-sample-eq"]):
		quit(2)
		return
	var world := Streamer.new()
	var old := Fog.new()
	var sampled := Fog.new()
	old.configure(null, world)
	old.set("_reads_fog_cell", false)
	sampled.configure(null, world)
	expect(bool(sampled.get("_reads_fog_cell")), "actual active streamer available")
	var pawn := Node2D.new()
	for f: FogController in [old, sampled]:
		f.set_circle_radius(3)
		f.set_colonists([pawn])
	pawn.global_position = Memory.tile_center_world(Tile)
	var first := Data.new(Coords.world_to_chunk(Tile))
	first.tiles.fill(2)
	var pt := Coords.world_to_local_tile(Tile)
	first.set_surface_ore(pt, 1, 2)
	var i := pt.y * Coords.CHUNK_SIZE + pt.x
	first.plant_type[i] = 2
	first.plant_biomass[i] = 100.0
	first.fauna_animals.append({"id": "test", "species": 1, "pos": [Tile.x, Tile.y]})
	var live := {first.key: first}
	world.set("_active", live)
	match_step(old, sampled, "negative coordinate and boundary with one active chunk")
	expect(sampled.state.get_remembered_ore(Tile).ore_remaining == 2 and sampled.state.get_remembered_plant(Tile).mature \
		and sampled.state.get_remembered_fauna(Tile).species == 1, "actually observed plant, ore, animal")
	first.mine_one_unit(pt)
	first.plant_type[i] = 0
	first.fauna_animals.clear()
	match_step(old, sampled, "same position re-observes all changed values")
	expect(sampled.state.get_remembered_ore(Tile).ore_remaining == 1 and sampled.state.get_remembered_plant(Tile).species == 0 \
		and sampled.state.get_remembered_fauna(Tile).species == 0, "new sample not stale")
	var saved_a: Dictionary = sampled.state.serialize()
	var second := Data.new(Coords.world_to_chunk(Cross))
	second.tiles.fill(1)
	live[second.key] = second
	pawn.global_position = Memory.tile_center_world(Cross)
	match_step(old, sampled, "moved across boundary after second resident chunk appears")
	expect(sampled.state.is_visible(Cross) and sampled.state.get_remembered_terrain(Cross) == 1, "new area genuinely explored")
	live.erase(first.key)
	match_step(old, sampled, "unloaded data does not overwrite former observations")
	expect(sampled.state.get_remembered_ore(Tile).ore_remaining == 1, "not loaded keeps memory")
	var saved_b: Dictionary = sampled.state.serialize()
	expect(saved_a != saved_b, "distinct snapshots")
	var same_dirty := true
	for snapshot: Dictionary in [saved_a, saved_b, saved_a]:
		for f: FogController in [old, sampled]:
			if not f.state.deserialize(JSON.parse_string(JSON.stringify(snapshot))):
				same_dirty = false
		var a: Array = old.refresh_after_exploration_restore()
		var b: Array = sampled.refresh_after_exploration_restore()
		same_dirty = same_dirty and a == b and old.state.serialize() == sampled.state.serialize()
	expect(same_dirty, "A/B/A rebinding and repaint with distinct serialized memories")
	world.free()
	pawn.free()
	print("Fog sample equivalence: ", checks if same else -1, "/", checks)
	quit(0 if same else 1)
