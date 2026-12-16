extends SceneTree

## Two controlled worlds share installed files, not a live catalog. The runner
## supplies a disposable profile and launches this script in two processes.
const Mods := preload("res://scripts/rules/official_mods.gd")
const Active := preload("res://scripts/rules/active_content.gd")
const Save := preload("res://scripts/world/world_save.gd")
const Snapshots := preload("res://scripts/rules/official_mod_save.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")
const View := preload("res://scripts/world/plant_view.gd")
const Ecology := preload("res://scripts/world/plant_ecology.gd")
const Plants := preload("res://scripts/world/plant_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const GREEN := "marsh.green"
const BLUE := "marsh.blue"
const FOG := "uf.fog_of_war"
const CROPS := {15: "crop.green", 3: "crop.blue"}
var checks := 0
var failures := 0


func _check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("[MOD_FAILED] " + label)
	return ok


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var read := "--creator-identity-read" in OS.get_cmdline_user_args()
	var missing := "--creator-identity-missing" in OS.get_cmdline_user_args()
	var phase := "identity-read" if read else "identity-write"
	if missing:
		phase = "identity-missing"
	if not ("--creator-" + phase) in OS.get_cmdline_user_args() or not FileAccess.file_exists("user://profile.json"):
		quit(2)
		return
	var a := Save.new("identity_a")
	var b := Save.new("identity_b")
	if not _check(a.has_save_file() == (read or missing) and b.has_save_file() == (read or missing), "isolated slots"):
		quit(1)
		return
	if missing:
		for session in [a, b]:
			var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(session.save_path()))
			var blocked := Snapshots.from_world(raw)
			_check(not blocked.ok and blocked.error.contains(GREEN) and blocked.error.contains("v1"),
				"name missing module and pinned version")
			print("[MOD_MISSING] ", blocked.error)
	elif read:
		_restore(b, [15, 3])
		_restore(a, [15])
	else:
		_write(a, {GREEN: true}, [15])
		_write(b, {GREEN: true, BLUE: true}, [15, 3])
	if not missing:
		_validate_order_and_limits(read)
	Active.swap({})
	if failures == 0:
		print("[MOD_PASS] %s checks=%d" % [phase, checks])
	quit(0 if failures == 0 else 1)


func _validate_order_and_limits(reverse: bool) -> void:
	var manifests := {}
	for id in ([BLUE, GREEN, FOG] if reverse else [FOG, GREEN, BLUE]):
		manifests[id] = Mods.Catalog.read(id, id == FOG).data
	var choice := {GREEN: true, BLUE: true}
	var original := Mods._resolve(manifests, choice)
	_check(original.ok and original.order == [BLUE, GREEN, FOG], "stable order across discovery permutations")
	var crowded: Dictionary = manifests[GREEN].plants[0]
	for id in range(4, 15):
		manifests[GREEN].plants.append(crowded.merged({"id": id, "harvest": "crop.f%d" % id}, true))
	_check(Mods._resolve(manifests, choice).ok, "all thirteen available IDs")
	for id in [15, 16, 17]:
		manifests[BLUE].plants[0].id = id
		var bad := Mods._resolve(manifests, choice)
		_check(not bad.ok and bad.error.contains(BLUE) and bad.error.contains("id"), "reject ID %d" % id)
	_check(Items.is_valid_id("crop.green") and Items.is_valid_id("crop.blue") == (not reverse),
		"rejected combinations leave active items alone")


func _cell(chunk: Object, species: int, start := 0) -> Vector2i:
	var index: int = chunk.plant_type.find(species, start)
	if not _check(index >= 0, "expected generated species %d" % species):
		return Vector2i.ZERO
	@warning_ignore("integer_division")
	return Vector2i(index % Ecology.CHUNK_SIZE, index / Ecology.CHUNK_SIZE)


func _harvest(chunk: Object, tile: Vector2i, time: float) -> Dictionary:
	var deposit := func(at: Vector2i, count: int, item: String) -> Dictionary:
		return chunk.add_ground_items(at, item, count)
	return Ecology.harvest(chunk, tile, 1.0, time, deposit)


func _write(session: Object, choice: Dictionary, species: Array) -> void:
	var rules: Dictionary = session.configure_new_world_mods(choice)
	if not _check(rules.ok, "configure " + str(choice)):
		return
	Active.swap(rules.content)
	var memory := Memory.new()
	var chunk := Generator.generate(Vector2i.ZERO)
	var colony := Colony.new()
	var store := colony.place_building("wood_storage", Vector2i(2, 2))
	if not _check(store.ok, "storage fixture"):
		return
	for id in species:
		var cut := _cell(chunk, id)
		var uncut := _cell(chunk, id, cut.x + cut.y * Ecology.CHUNK_SIZE + 1)
		var result := _harvest(chunk, cut, 1.0)
		var crop: String = CROPS[id]
		_check(result.ok and result.item_type_id == crop and chunk.remove_ground_items(cut, crop, 1).ok
			and colony.add_storage(store.id, crop, 1).ok, "transfer " + crop)
		var mature: bool = chunk.get_plant_biomass(uncut) >= Plants.mature_biomass(id)
		memory.mark_visible(uncut, chunk.get_tile(uncut), null,
			Memory.encode_plant(chunk.get_plant_type(uncut), mature, false))
	memory.clear_visible()
	_check(session.save_world(Vector2i.ZERO, 2.0, {}, [chunk], memory.serialize(), colony), "write " + session.slot)


func _restore(session: Object, species: Array) -> void:
	var before := Active.plants
	var loaded: Dictionary = session.load_world()
	if not _check(loaded.ok and is_same(before, Active.plants), "isolated decode " + session.slot):
		return
	Active.swap(loaded.official_mod_rules.content)
	var memory := Memory.new()
	_check(memory.deserialize(loaded.exploration), "restore memory")
	var chunk: Object = session.load_modified_chunk("0,0")
	var view := View.new()
	root.add_child(view)
	view.set_fog_state(memory)
	view.apply_chunk(chunk)
	for id in species:
		var crop: String = CROPS[id]
		var first := _cell(chunk, id)
		var uncut := _cell(chunk, id, first.x + first.y * Ecology.CHUNK_SIZE + 1)
		var observation := memory.get_remembered_plant(uncut)
		_check(observation.species == id and observation.mature and memory.get_state(uncut) == Memory.EXPLORED,
			"explored species " + crop)
		_check(view.plant_kind(view.rendered_plant_atlas(uncut)) == "dim_plant_%d_mature" % id,
			"dimmed atlas " + crop)
		_check(chunk.get_plant_type(uncut) == id and loaded.colony_state.storage_total_all(crop) == 1,
			"plant and warehouse identity " + crop)
		var next := _harvest(chunk, uncut, 3.0)
		_check(next.ok and next.item_type_id == crop and chunk.get_ground_item_count(uncut, crop) == 1,
			"new harvest " + crop)
		print("[MOD_IDENTITY] ", session.slot, " id=", id, " remembered=", observation.species,
			" stock=", loaded.colony_state.storage_total_all(crop), " harvested=", next.item_type_id)
	view.free()
