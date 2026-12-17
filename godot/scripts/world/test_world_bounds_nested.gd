extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")

const Codec := preload("res://scripts/world/world_bounds_save.gd")
const Save := preload("res://scripts/world/world_save.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const Fauna := preload("res://scripts/world/fauna_ecology.gd")
const Threat := preload("res://scripts/world/frontier_threats.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Scene := preload("res://scenes/game/colony_world.tscn")
const MIN := Vector2i(-6, -6)
const STOP := Vector2i.ZERO

var n := 0
var failed := 0


func _initialize() -> void:
	run.call_deferred()


func expect(ok: bool, label: String) -> bool:
	n += 1
	if not ok:
		failed += 1
		printerr("FAIL: ", label)
	return ok


func shape(type_id: String) -> Dictionary:
	if not Buildings.is_placeable(type_id):
		return {}
	return {
		"size": Buildings.footprint(type_id),
		"interact_offset": Buildings.interact_tile(type_id, Vector2i.ZERO)
			if Buildings.has_interaction_marker(type_id) else null,
	}


func deny(doc: Dictionary, label: String) -> void:
	var descriptor := Codec.from_world(doc)
	if not expect(descriptor.ok, "root metadata still valid before " + label):
		return
	var before := JSON.stringify(doc, "", true, true).sha256_text()
	var result := Codec.validate_nested(doc, descriptor.bounds, Callable(self, "shape"))
	expect(not result.ok and str(result.error).contains(label)
		and before == JSON.stringify(doc, "", true, true).sha256_text(), "reject unchanged " + label)


func run() -> void:
	if Guard.exact_home("uf-finite-nested-test.").is_empty() \
			or not Guard.safe_tree(ProjectSettings.globalize_path("user://").trim_suffix("/")) \
			or FileAccess.file_exists("user://saves") or DirAccess.dir_exists_absolute("user://saves") \
			or FileAccess.file_exists("user://mods") or DirAccess.dir_exists_absolute("user://mods"):
		quit(2)
		return
	var colony := Colony.new()
	var store := colony.place_building("wood_storehouse", Vector2i(-2, -8))
	var blueprint := colony.place_blueprint("wood_workshop", Vector2i(-2, -6))
	if not expect(store.ok and blueprint.ok and colony.is_complete(store.id) and not colony.is_complete(blueprint.id),
		"real complete 2x1 storehouse and real 2x1 workshop blueprint"):
		quit(1)
		return
	# The production ledger permits formerly discovered deposits to survive
	# demolition of their scanner: ID 3 was allocated but no longer exists.
	colony.next_building_id = 4
	var ledger: Object = colony.get("_underground")
	var vein: Dictionary = ledger.discover(Coords.SEED, "building:3", Vector2i(-72, -72))
	if not expect(not vein.is_empty() and vein.cells.size() == 4, "real geology generates four composed deposit cells"):
		quit(1)
		return
	var monster: Dictionary = {}
	for x in range(10, 30):
		for y in range(10, 30):
			monster = Threat.candidate(Vector2i(x, y))
			if not monster.is_empty():
				break
		if not monster.is_empty():
			break
	if not expect(not monster.is_empty() and colony.introduce_monster(monster)
			and colony.move_monster(monster.id, Vector2i(-17, -20)), "real frontier record moves independently of its birth-region identity"):
		quit(1)
		return
	var faunal_chunk: Object = null
	var ore_chunk: Object = null
	for y in range(MIN.y, 0):
		for x in range(MIN.x, 0):
			var generated: Object = Generator.generate(Vector2i(x, y), Coords.SEED, {}, false)
			if faunal_chunk == null and Fauna.baseline_animals(generated, Coords.SEED) > 0:
				faunal_chunk = generated
				faunal_chunk.fauna_next_update = 0.0
			if ore_chunk == null and (generated.surface_ore_ids.count(1) + generated.surface_ore_ids.count(2) > 0):
				ore_chunk = generated
			if faunal_chunk != null and ore_chunk != null:
				break
		if faunal_chunk != null and ore_chunk != null:
			break
	if not expect(faunal_chunk != null and ore_chunk != null, "real naturally generated animal and local surface ore"):
		quit(1)
		return
	var settings := Settings.new()
	settings.seed_shared_profile("Founders", ["Colonist0", "Colonist1"], {})
	settings.berry_marks[Vector2i(-6, -7)] = true
	settings.farm_marks[Vector2i(-7, -7)] = true
	var chunks := [faunal_chunk]
	if ore_chunk != faunal_chunk:
		chunks.append(ore_chunk)
	for chunk in chunks:
		chunk.modified = true
	var slot := Save.new("real_unlimited_source")
	if not expect(slot.configure_new_world_mods({"uf.corruption": false}).ok
			and slot.save_world(Vector2i(-1, -1), 1.0, {}, chunks, {}, colony, settings),
			"real WorldSave writes complete nested fixture"):
		quit(1)
		return
	var path: String = slot.save_path()
	var hash := FileAccess.get_sha256(path)
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var restored := Save.new("real_unlimited_source").load_world()
	expect(restored.ok and restored.colony_state.deposit_count() == 1
		and restored.colony_state.get_building(blueprint.id).state == "blueprint" and FileAccess.get_sha256(path) == hash,
		"actual old root reloads persistent structures and deposit; source bytes untouched")
	expect(Codec.from_world(doc).bounds == null and Codec.validate_nested(doc, null, Callable()).ok,
		"infinite old root does not acquire spatial restrictions")
	var legacy_crossing := doc.duplicate(true)
	legacy_crossing.colony_state.buildings[0].x = -1
	var valid_unlimited := Save.new("unlimited_store_crosses_proposed_edge")
	var copied: FileAccess = null
	if DirAccess.make_dir_recursive_absolute(valid_unlimited.save_path().get_base_dir()) == OK:
		copied = FileAccess.open(valid_unlimited.save_path(), FileAccess.WRITE)
	if copied != null:
		copied.store_string(JSON.stringify(legacy_crossing))
		copied.close()
	var crossing_load := valid_unlimited.load_world()
	expect(crossing_load.ok and crossing_load.colony_state.building_origin(store.id).x == -1,
		"the same store spanning x=-1 to x=0 remains valid through real unlimited reader")
	var finite := doc.duplicate(true)
	finite.version = 6
	finite.world_bounds = Codec.encode_finite(MIN, STOP).payload
	var parsed := Codec.from_world(finite)
	if not expect(parsed.ok, "proposed future envelope on actual fixture"):
		quit(1)
		return
	var bounds: Object = parsed.bounds
	var descriptors := Callable(self, "shape")
	var positive := Codec.validate_nested(finite, bounds, descriptors)
	if not expect(positive.ok, "all actual nested records pass negative-coordinate finite contract: " + str(positive.get("error", ""))):
		quit(1)
		return
	expect(not Codec.validate_nested(finite, bounds, Callable()).ok,
		"finite footprint resolution requires explicit target definitions")
	var invalid := finite.duplicate(true)
	invalid.colony_state.buildings[0].x = -1
	deny(invalid, "footprint is outside")
	invalid = finite.duplicate(true)
	invalid.colony_state.buildings[1].x = -1
	deny(invalid, "footprint is outside")
	invalid = finite.duplicate(true)
	invalid.colony_state.buildings[0].y = -1
	deny(invalid, "interaction tile is outside")
	invalid = finite.duplicate(true)
	invalid.colony_state.underground_deposits[0].cells[3].x = 0
	deny(invalid, "outside cell")
	invalid = finite.duplicate(true)
	invalid.colony_state.frontier_threats.monsters[0].x = 0
	deny(invalid, "monster 0 position")
	invalid = finite.duplicate(true)
	invalid.work_settings.berries.farms[0] = [0, -1]
	deny(invalid, "Berry farms tile")
	invalid = finite.duplicate(true)
	invalid.work_settings.berries.marks[0] = [0.5, -1]
	deny(invalid, "Berry marks tile")
	var index := 0
	for row in finite.modified_chunks:
		if row.key == faunal_chunk.key:
			break
		index += 1
	var animal: Array = finite.modified_chunks[index].ecology.fauna.animals[0]
	print("ACTUAL animal=", animal[0], " tile=", [animal[4], animal[5]], " owner=", faunal_chunk.key, " mineral_cells=", vein.cells.size())
	invalid = finite.duplicate(true)
	invalid.modified_chunks[index].ecology.fauna.animals[0][4] = 0
	deny(invalid, "animal position is invalid or outside")
	invalid = finite.duplicate(true)
	var other := Vector2i(-1, -1) if faunal_chunk.coord != Vector2i(-1, -1) else Vector2i(-2, -1)
	var other_tile := Coords.chunk_to_world_origin(other)
	invalid.modified_chunks[index].ecology.fauna.animals[0][4] = other_tile.x
	invalid.modified_chunks[index].ecology.fauna.animals[0][5] = other_tile.y
	deny(invalid, "animal position belongs to a different chunk")
	invalid = finite.duplicate(true)
	invalid.modified_chunks[index].ecology.fauna.origin[0] = 0
	deny(invalid, "fauna origin disagrees")
	# Spawn is a future world-entry policy, not a persistence field. This
	# format-valid negative-only rectangle deliberately cannot host the
	# current scene's fixed founders.
	var scene_state := Scene.get_state()
	var spawn_tiles: Array[Vector2i] = []
	for i in scene_state.get_node_count():
		if scene_state.get_node_name(i) not in ["Colonist0", "Colonist1"]:
			continue
		for property in scene_state.get_node_property_count(i):
			if scene_state.get_node_property_name(i, property) != "position":
				continue
			var position: Vector2 = scene_state.get_node_property_value(i, property)
			spawn_tiles.append(Vector2i(floor(position.x / Coords.TILE_SIZE), floor(position.y / Coords.TILE_SIZE)))
	expect(spawn_tiles == [Vector2i(1, 1), Vector2i(8, 4)]
		and not bounds.contains_tile(spawn_tiles[0]) and not bounds.contains_tile(spawn_tiles[1]),
		"negative rectangle format-valid even though actual scene founders need future launch gating")
	expect(hash == FileAccess.get_sha256(path), "all hostile prototypes leave actual source file unchanged")
	print("Finite nested authority: %d/%d" % [n - failed, n])
	quit(0 if failed == 0 else 1)
