class_name WorldSave
extends RefCounted

## Slot-scoped world save session (MVP-02A).
##
## Persistence is deliberately split into two phases:
##   1. stage  -- ChunkStreamer hands a modified ChunkData into the in-memory
##                `_modified` dictionary via save_modified_chunk(). No I/O, no
##                dirty-flag change. This is what keeps edits alive while a
##                chunk is queued, cached or evicted.
##   2. commit -- save_world() serialises `_modified` into world.json.
##
## A dirty flag is cleared ONLY after world.json has been written, read back and
## parsed with the expected chunk count. Any failure (directory, open, write,
## rename, verification) keeps `_modified` and every `modified` flag untouched,
## so a later retry writes the same batch again.
##
## One instance == one save slot. Switching slots means switching instances; a
## ChunkStreamer must never keep staging slot A data into a slot B session.

const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const ChunkGeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const PlantEcologyScript = preload("res://scripts/world/plant_ecology.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const TreeTypesScript = preload("res://scripts/world/tree_types.gd")
const TreeEcologyScript = preload("res://scripts/world/tree_ecology.gd")
const FaunaEcologyScript = preload("res://scripts/world/fauna_ecology.gd")
const FaunaTypesScript = preload("res://scripts/world/fauna_types.gd")
const PlantHistoryArchiveSourceScript = preload("res://scripts/world/plant_history_archive_source.gd")
const OfficialModSaveScript = preload("res://scripts/rules/official_mod_save.gd")
const ActiveContent = preload("res://scripts/rules/active_content.gd")
const BoundsSave = preload("res://scripts/world/world_bounds_save.gd")
const BuildingTypes = preload("res://scripts/world/building_types.gd")

const ActorLocations = preload("res://scripts/world/actor_location_adoption.gd")
const ACTOR_LOCATION_FIELD := "actor_locations"

const SAVE_ROOT: String = "user://saves/"
const INCOMPLETE_BUNDLE := "incomplete_bundle"
const FORMAT: String = "uf_world"
## Root save version 4 replaces the dedicated ground-ore channels with the
## unified item stacks of SDD-02 Phase 1. Versions 1/2/3 stay readable and are
## migrated in memory; implicit (unmodded) saves keep writing version 4.
const VERSION: int = 4
## Same chunk/colony shape as v4, with a mandatory official MOD snapshot.
const MOD_WORLD_VERSION: int = OfficialModSaveScript.MOD_WORLD_VERSION
const FINITE_WORLD_VERSION: int = OfficialModSaveScript.FINITE_WORLD_VERSION
const FINITE_FIRST := Vector2i(-4, -4)
const FINITE_STOP := Vector2i(5, 5)
const LEGACY_VERSION: int = 1
## Version 2 introduced the surface resource channels; still loadable and
## migrated in memory.
const V2_VERSION: int = 2
## Version 3 added the colony state and the plant layer. Its ground ore lives
## in the v2-style dedicated pair of channels, migrated into item stacks.
const V3_VERSION: int = 3
## Schema of the `item_stacks` payload, independent of the root version so a
## future stack-format change does not need to change the terrain generator.
const ITEM_VERSION: int = 1
## Temporal plant mutations live in chronological compressed pages. The save
## slot owns one bounded decoded-page cache shared by all replay views.
const PLANT_HISTORY_ARCHIVE_VERSION: int = PlantHistoryArchiveSourceScript.VERSION
const PLANT_HISTORY_ARCHIVE_V2_VERSION: int = 2
const PLANT_HISTORY_ARCHIVE_LEGACY_VERSION: int = 1
const PLANT_HISTORY_PAGE_EVENTS: int = 8192
const PLANT_HISTORY_ARCHIVE_PREFIX: String = "plant_history_"
## Issue #21 adds the plant layer as an optional channel inside version 3, the
## same way work settings were added: the root marker says whether this file
## knows about ecology at all. Absent marker = a file written before the plant
## layer existed, whose baseline is rebuilt deterministically; present marker =
## every modified chunk record must carry a decodable ecology payload.
const ECOLOGY_VERSION: int = 1
## Must track PlantEcology.GENERATOR_VERSION: the distribution algorithm decides
## what the plant channel means, so a file written by a different algorithm
## cannot be reinterpreted cell by cell.
const ECOLOGY_GENERATOR_VERSION: int = 2
## Issue #82 adds the wild-herbivore sub-channel inside the ecology payload. Same
## contract as the tree marker: absent root marker = a file written before the
## animal layer existed, whose population baseline is derived deterministically
## once; present marker = every chunk record owes a decodable fauna block, and a
## chunk with zero animals is a *fact* that must survive the reload.
const FAUNA_VERSION: int = 1
## Terrain version is intentionally unchanged by MVP-02B and MVP-02C-A.
const GENERATOR_VERSION: int = 1
const SURFACE_RESOURCE_GENERATOR_VERSION: int = 1

var slot: String = "default"
var _modified: Dictionary = {}
var _last_save_ok: bool = false
var _last_save_error: String = ""
var _last_save_path: String = ""
var _last_saved_chunks: int = 0
var _plant_history_archive_source: Object = null
var _replay_checkpoints := preload("res://scripts/world/plant_replay_checkpoints.gd").new()
var _format_bound: bool = false
var _disk_authorized: bool = false
# Exact bytes last read or committed by this session; empty means absent.
var _disk_world_sha: String = ""
var _official_mod_payload: Dictionary = {}
var _bound_rules: Dictionary = {}
var _finite_payload: Dictionary = {}
var _finite_policy: Object = null
var _last_load_error: String = ""
var _actor_locations: Variant = null

func _init(slot_: String = "default") -> void:
	slot = slot_
	_plant_history_archive_source = PlantHistoryArchiveSourceScript.new(slot_dir())

func slot_dir() -> String:
	return "%s%s" % [SAVE_ROOT, slot]

func save_path() -> String:
	return "%s/world.json" % slot_dir()

func has_save_file() -> bool:
	return FileAccess.file_exists(save_path())

## Location snapshots are optional, slot-local hints, independent of the root
## terrain format and of work/cargo/needs ledgers. Capture only the live slot.
func set_actor_locations(locations: Dictionary) -> void:
	_actor_locations = ActorLocations.encode(slot, locations) if not locations.is_empty() else null


func actor_location_section() -> Variant:
	return _actor_locations.duplicate(true) if _actor_locations is Dictionary else null


## Only a fresh session with an empty slot may choose its rules. No disk
## write occurs here, and a failed load is never an implicit new world.
func configure_new_world_mods(selection: Variant, confirmed_snapshot: Variant = null) -> Dictionary:
	if _format_bound or not _last_load_error.is_empty() or not _modified.is_empty():
		return {"ok": false, "error": "official mods can only be selected for a fresh world"}
	if has_save_file():
		return {"ok": false, "error": "slot is occupied; choose a new empty slot"}
	var resolved: Dictionary = OfficialModSaveScript.for_new_world(selection)
	if bool(resolved.get("ok", false)) and confirmed_snapshot != null \
			and (not confirmed_snapshot is Dictionary or resolved.payload != confirmed_snapshot):
		return {"ok": false, "error": "Enabled MOD content changed after confirmation; confirm the new colony again."}
	if bool(resolved.get("ok", false)):
		if resolved.enabled.get(OfficialModSaveScript.Mods.FINITE_WORLD, false):
			var extent := BoundsSave.encode_finite(FINITE_FIRST, FINITE_STOP)
			if not extent.ok:
				return extent
			_finite_payload = extent.payload
			_finite_policy = extent.bounds
		_official_mod_payload = (resolved.get("payload") as Dictionary).duplicate(true)
		_bound_rules = resolved.duplicate(true)
		_format_bound = true
	return resolved


## The same validated session-local object is supplied to all bounded
## providers. Null is the original unbounded runtime.
func world_extent_policy() -> Object:
	return _finite_policy


static func _uses_mod_snapshot(version: int) -> bool:
	return version == MOD_WORLD_VERSION or version == FINITE_WORLD_VERSION


func _target_building_shape(type_id: String) -> Dictionary:
	if not BuildingTypes.is_placeable(type_id):
		return {}
	return {
		"size": BuildingTypes.footprint(type_id),
		"interact_offset": BuildingTypes.interact_tile(type_id, Vector2i.ZERO)
			if BuildingTypes.has_interaction_marker(type_id) else null,
	}


func _verify_finite_current_channels(data: Dictionary) -> bool:
	return data.get("ecology_version") == ECOLOGY_VERSION \
		and data.get("ecology_generator_version") == ECOLOGY_GENERATOR_VERSION \
		and data.get("tree_version") == TreeTypesScript.SCHEMA_VERSION \
		and data.get("fauna_version") == FAUNA_VERSION \
		and data.get("plant_history_archive_version") == PLANT_HISTORY_ARCHIVE_VERSION \
		and not data.has("plant_history_archive_file") \
		and data.get("ecs_snapshot") == {}


## Detached result: prepare the target in a fresh WorldSave, check load_world,
## and bind its rule before attaching the streamer or painting that world.
func get_bound_rules() -> Dictionary:
	return _bound_rules.duplicate(true) if not _bound_rules.is_empty() else get_official_mod_rules()


func get_official_mod_rules() -> Dictionary:
	if _official_mod_payload.is_empty():
		return OfficialModSaveScript.from_world({"version": VERSION})
	return OfficialModSaveScript.from_world({
		"version": FINITE_WORLD_VERSION if _finite_policy != null else MOD_WORLD_VERSION,
		OfficialModSaveScript.FIELD: _official_mod_payload,
	})


## --- Phase 1: staging (memory only) --------------------------------------

func register_history_view(key: String, view: Object, target: float) -> void:
	_replay_checkpoints.register_view(key, view, target)


## Hand a modified chunk to this session's in-memory dictionary. Returns false
## for a null/keyless object or one outside a finite world. Staging never
## touches the disk and never clears the dirty flag.
func save_modified_chunk(data: Object) -> bool:
	if not _can_stage(data):
		return false
	_stage_chunk(data)
	return true


func _can_stage(data: Variant) -> bool:
	return data is ChunkDataScript and data.key == ChunkCoordsScript.chunk_key(data.coord) \
		and (_finite_policy == null or _finite_policy.contains_chunk(data.coord))


func _stage_chunk(data: ChunkDataScript) -> void:
	data.set_plant_history_archive_source(_plant_history_archive_source, data.key)
	_modified[data.key] = data


## Validate before changing the session. Two different records for one
## coordinate must not silently overwrite each other in the staging map.
func _batch_error(chunks: Array) -> String:
	var seen := {}
	for item in chunks:
		if not _can_stage(item):
			return "Cannot stage chunk with invalid identity or outside world bounds"
		if seen.has(item.key):
			return "Duplicate chunk in save batch: " + item.key
		seen[item.key] = true
	return ""


func stage_chunks(chunks: Array) -> int:
	if not _batch_error(chunks).is_empty():
		return 0
	for item in chunks:
		_stage_chunk(item)
	return chunks.size()

func has_modified_chunk(key: String) -> bool:
	return _modified.has(key)

func load_modified_chunk(key: String) -> Object:
	var data: Object = _modified.get(key, null) as Object
	if data != null:
		attach_plant_history_source(data)
	return data


func attach_plant_history_source(data: Object) -> void:
	if data != null and data.has_method("set_plant_history_archive_source"):
		data.call("set_plant_history_archive_source",
			_plant_history_archive_source, str(data.key))

func modified_chunk_count() -> int:
	return _modified.size()

func modified_keys() -> Array:
	var keys: Array = _modified.keys()
	keys.sort()
	return keys

## --- Phase 2: commit to disk ---------------------------------------------

## merge_modified_chunks is optional and only used for callers that already
## hold the objects; staging through save_modified_chunk() before calling is the
## normal path. Returns true only after the file was verified on disk.
##
## `colony_state` is a ColonyState instance (buildings + research). Passing null
## writes a legal empty state, so a caller that has no colony yet still produces
## a version 3 file that its own verifier accepts.
##
## `work_settings` is a WorkSettings instance (per-colonist mining/research
## priority). It is an optional field inside version 3: an older version 3 file
## without it loads as "every job off". Passing null writes that legal all-off
## object. A settings object that still holds an un-migrated version 1 index list
## refuses to save: writing it now would replace the player's settings with an
## empty current-version object.
func _disk_base_matches(expected: String) -> bool:
	var path := save_path()
	if expected.is_empty():
		return not FileAccess.file_exists(path)
	return FileAccess.get_sha256(path) == expected


func save_world(camera_chunk: Vector2i, world_time: float, ecs_snapshot: Dictionary, merge_modified_chunks: Array = [], exploration_data: Dictionary = {}, colony_state: Object = null, work_settings: Object = null) -> bool:
	_last_save_ok = false
	_last_save_error = ""
	_last_saved_chunks = 0
	# Reject before staging chunks or replacing a good save with an unreadable one.
	if not is_finite(world_time) or world_time < 0.0:
		return _fail("world_time is not a finite non-negative number")
	if not _last_load_error.is_empty():
		return _fail("cannot replace a world after a failed load: " + _last_load_error)
	var expected_world_sha := _disk_world_sha
	if not _disk_authorized and has_save_file():
		if _format_bound:
			return _fail("slot was occupied before the new world could be saved")
		# Compatibility with existing implicit save callers: an unbound session
		# may only replace a readable legacy-format file. This probe is not on the
		# autosave path after a successful load, configuration, or commit.
		var probe: WorldSave = WorldSave.new(slot)
		var existing: Dictionary = probe.load_world()
		if not bool(existing.get("ok", false)):
			return _fail("cannot replace an unreadable world: " + str(existing.get("error", "")))
		if _uses_mod_snapshot(int(existing.get("version", -1))):
			return _fail("load the existing MOD world before saving it")
		expected_world_sha = probe._disk_world_sha
	if not _disk_base_matches(expected_world_sha):
		return _fail("the save changed on disk; reload this colony before saving again")
	var mods: Dictionary = get_official_mod_rules()
	if not bool(mods.get("ok", false)):
		return _fail(str(mods.get("error", "invalid official mod rules")))
	var write_version: int = VERSION if _official_mod_payload.is_empty() else MOD_WORLD_VERSION
	if _finite_policy != null:
		if not ecs_snapshot.is_empty():
			return _fail("opaque ECS snapshots are not supported by the finite world")
		write_version = FINITE_WORLD_VERSION
	var batch_error := _batch_error(merge_modified_chunks)
	if not batch_error.is_empty():
		return _fail(batch_error)
	# Previously staged chunks are live references until commit.
	for key in _modified:
		if not _can_stage(_modified[key]) or _modified[key].key != key:
			return _fail("Staged chunk identity changed: " + str(key))

	var exploration_payload: Dictionary
	if write_version == FINITE_WORLD_VERSION:
		var previous := ActiveContent.swap(mods.content)
		exploration_payload = _normalize_exploration_for_save(exploration_data)
		ActiveContent.swap(previous)
	else:
		exploration_payload = _normalize_exploration_for_save(exploration_data)
	if exploration_payload.is_empty():
		return _fail("exploration payload is not a valid %d-version payload" % ExplorationScript.STATE_VERSION)

	var colony: Object = colony_state if colony_state != null else ColonyStateScript.new()
	if colony_state != null and not colony.has_method("serialize"):
		return _fail("colony_state is not a ColonyState instance")
	var colony_payload: Variant = colony.call("serialize")
	if not (colony_payload is Dictionary):
		return _fail("colony_state did not serialize into an object")

	# No settings object means "nothing recorded yet", which is the same statement
	# as an absent field: the loader turns an empty payload into one all-off
	# identity per colonist. Serializing a fresh WorkSettings here instead would
	# write a payload that describes nobody and that the strict v5 loader refuses.
	var settings_payload: Dictionary = {}
	if work_settings != null:
		if not work_settings.has_method("serialize"):
			return _fail("work_settings is not a WorkSettings instance")
		if bool(work_settings.call("migration_pending")):
			return _fail("work_settings still holds an un-migrated version 1 payload; refusing to overwrite it")
		var serialized: Variant = work_settings.call("serialize")
		if not (serialized is Dictionary):
			return _fail("work_settings did not serialize into an object")
		settings_payload = serialized as Dictionary

	var chunk_records: Array
	if write_version == FINITE_WORLD_VERSION:
		# Do not mutate staged state, allocate the slot, or read/write archive
		# pages until every pending record and position has passed validation.
		var prospective := _modified.duplicate()
		for item in merge_modified_chunks:
			prospective[item.key] = item
		chunk_records = _serialize_chunk_records(prospective)
		var keys := {}
		for row in chunk_records:
			keys[row.key] = {}
		var preview := {
			"format": FORMAT, "version": FINITE_WORLD_VERSION,
			BoundsSave.FIELD: _finite_payload, "camera_chunk": [camera_chunk.x, camera_chunk.y],
			"plant_history_archive_manifest": {"chunks": keys},
			"modified_chunks": chunk_records, "exploration": exploration_payload,
			"colony_state": colony_payload, "work_settings": settings_payload,
		}
		var descriptor := BoundsSave.from_world(preview)
		if not descriptor.ok:
			return _fail(descriptor.error)
		var previous := ActiveContent.swap(mods.content)
		var nested := BoundsSave.validate_nested(preview, descriptor.bounds, _target_building_shape)
		ActiveContent.swap(previous)
		if not nested.ok:
			return _fail(nested.error)
	for item in merge_modified_chunks:
		_stage_chunk(item)

	if DirAccess.make_dir_recursive_absolute(slot_dir()) != OK:
		return _fail("cannot create save directory: " + slot_dir())
	if write_version != FINITE_WORLD_VERSION:
		chunk_records = _serialize_modified()

	# Keep the main JSON save independent of the number of past plant
	# mutations; preserve the complete journal in compressed pages.

	var history_split: Dictionary = _split_plant_history_records(chunk_records)
	if not bool(history_split.get("ok", false)):
		return _fail(str(history_split.get("error", "cannot stage plant history")))
	var history_archive_write: Dictionary = _write_plant_history_archive(
		history_split.get("records", {}) as Dictionary)
	if not bool(history_archive_write.get("ok", false)):
		return _fail(str(history_archive_write.get("error", "cannot write plant history archive")))
	var history_archive_manifest: Dictionary = history_archive_write.get("manifest", {}) as Dictionary
	var history_archive_files: Array = history_archive_write.get("files", []) as Array

	var data: Dictionary = {
		"format": FORMAT,
		"version": write_version,
		"generator_version": GENERATOR_VERSION,
		"surface_resource_generator_version": SURFACE_RESOURCE_GENERATOR_VERSION,
		"seed": ChunkCoordsScript.SEED,
		"chunk_size": ChunkCoordsScript.CHUNK_SIZE,
		"tile_size": ChunkCoordsScript.TILE_SIZE,
		"ecs_backend": str(ProjectSettings.get_setting("uf/ecs/backend", "vecs")),
		"camera_chunk": [camera_chunk.x, camera_chunk.y],
		"world_time": world_time,
		"ecs_snapshot": ecs_snapshot,
		"modified_chunks": chunk_records,
		"exploration": exploration_payload,
		"colony_state": colony_payload,
		"work_settings": settings_payload,
		"ecology_version": ECOLOGY_VERSION,
		"ecology_generator_version": ECOLOGY_GENERATOR_VERSION,
		## Issue #34-A: an absent marker on load means "pre-tree save"; the
		## deterministic tree baseline is rebuilt and the next save writes it.
		"tree_version": TreeTypesScript.SCHEMA_VERSION,
		## Issue #82: the fauna sub-channel rides inside every chunk's ecology
		## payload, so its root marker is written here for the same reason the
		## tree marker is -- a file that declares animals must prove the writer
		## knew about them.
		"fauna_version": FAUNA_VERSION,
		"item_version": ITEM_VERSION,
		"plant_history_archive_version": PLANT_HISTORY_ARCHIVE_VERSION,
		"plant_history_archive_manifest": history_archive_manifest,
		"ecology_checkpoints": _replay_checkpoints.collect(history_archive_manifest.chunks),
	}
	if _uses_mod_snapshot(write_version):
		data[OfficialModSaveScript.FIELD] = mods.get("payload")
	if write_version == FINITE_WORLD_VERSION:
		data[BoundsSave.FIELD] = _finite_payload
	if _actor_locations != null:
		data[ACTOR_LOCATION_FIELD] = _actor_locations
	var expected_chunks: int = (data["modified_chunks"] as Array).size()
	var expected_buildings: int = int(colony.call("building_count"))
	var expected_settings: Dictionary = settings_payload
	var text: String = JSON.stringify(data, "  ")
	var final_path: String = save_path()
	var tmp_path: String = "%s.tmp.%d.%d.%d" % [
		final_path, OS.get_process_id(), get_instance_id(), Time.get_ticks_usec()]

	var f: FileAccess = FileAccess.open(tmp_path, FileAccess.WRITE)
	if f == null:
		_remove_plant_history_pages(history_archive_files)
		return _fail("cannot open temp save file (%s), error=%d" % [tmp_path, FileAccess.get_open_error()])
	f.store_string(text)
	f.flush()
	var write_error: int = f.get_error()
	f.close()
	if write_error != OK:
		DirAccess.remove_absolute(tmp_path)
		_remove_plant_history_pages(history_archive_files)
		return _fail("write error %d for %s" % [write_error, tmp_path])

	# Verify the complete temporary JSON and every referenced history page
	# BEFORE replacing the prior save. A failed read-back must never leave a new
	# world.json pointing at an unverified manifest or discard the old save.
	var verified: Dictionary
	if write_version == FINITE_WORLD_VERSION:
		var previous := ActiveContent.swap(mods.content)
		verified = _verify_written(tmp_path, expected_chunks, expected_buildings,
			expected_settings, history_archive_manifest, write_version, _official_mod_payload)
		ActiveContent.swap(previous)
	else:
		verified = _verify_written(tmp_path, expected_chunks, expected_buildings,
			expected_settings, history_archive_manifest, write_version, _official_mod_payload)
	if not bool(verified.get("ok", false)):
		DirAccess.remove_absolute(tmp_path)
		_remove_plant_history_pages(history_archive_files)
		return _fail(str(verified.get("error", "write verification failed")))

	var written_sha := FileAccess.get_sha256(tmp_path)
	if written_sha.is_empty() or not _disk_base_matches(expected_world_sha):
		DirAccess.remove_absolute(tmp_path)
		_remove_plant_history_pages(history_archive_files)
		return _fail("the save changed on disk or its staged file cannot be read; reload before saving again")
	# This check narrows races; it is not a cross-process compare-and-swap.
	var rename_error: int = DirAccess.rename_absolute(tmp_path, final_path)
	if rename_error != OK:
		DirAccess.remove_absolute(tmp_path)
		_remove_plant_history_pages(history_archive_files)
		return _fail("cannot replace %s (rename error %d)" % [final_path, rename_error])

	_disk_world_sha = written_sha
	# Disk state confirmed. Swap the shared page source before clearing pending
	# arrays so existing views can remap their cursors without losing events.
	if not _plant_history_archive_source.call("replace_manifest", history_archive_manifest):
		return _fail("committed plant history manifest could not replace the in-memory source")
	_replay_checkpoints.commit(data.ecology_checkpoints)
	for key_v in _modified.keys():
		var chunk_key: String = str(key_v)
		var chunk: Object = _modified[key_v] as Object
		if chunk.has_method("commit_plant_history_archive"):
			chunk.call("commit_plant_history_archive", _plant_history_archive_source, chunk_key)
		chunk.call("mark_persisted")
	if colony_state != null:
		colony_state.set("modified", false)
	# Other sessions may have staged pages or still reference an earlier
	# manifest. Keep prior generations until a mutually exclusive maintenance
	# path can decide which files are safe to reclaim.

	_format_bound = true
	_disk_authorized = true
	_last_save_ok = true
	_last_save_path = final_path
	_last_saved_chunks = expected_chunks
	return true

func last_save_ok() -> bool:
	return _last_save_ok

func last_save_error() -> String:
	return _last_save_error

func last_save_path() -> String:
	return _last_save_path

func last_saved_chunks() -> int:
	return _last_saved_chunks

func _fail(message: String) -> bool:
	_last_save_ok = false
	_last_save_error = message
	push_error("[WorldSave:" + slot + "] " + message)
	return false

## Re-open the file we just wrote and check it parses with the expected shape.
## "save_world() was called" is not treated as "the save succeeded".
##
## The colony state is decoded with a throwaway ColonyState rather than merely
## checked for presence: a building id or research value that the loader would
## reject must fail the save too, while the file is still the caller's problem
## and not yet a save the player trusts.
func _verify_written(path: String, expected_chunks: int, expected_buildings: int,
		expected_settings: Dictionary, expected_history_manifest: Dictionary,
		write_version: int, expected_mods: Dictionary) -> Dictionary:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"ok": false, "error": "saved file cannot be reopened (%s), error=%d" % [path, FileAccess.get_open_error()]}
	var text: String = f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {"ok": false, "error": "saved file is not valid JSON: " + path}
	var d: Dictionary = parsed as Dictionary
	if str(d.get("format", "")) != FORMAT:
		return {"ok": false, "error": "saved file lost its format marker"}
	if not _is_version_number(d.get("version")) or int(d.get("version")) != write_version:
		return {"ok": false, "error": "saved file has an unexpected version"}
	if ActorLocations.normalize(slot, d.get(ACTOR_LOCATION_FIELD)) != _actor_locations:
		return {"ok": false, "error": "actor location snapshot changed on disk"}
	var mods := OfficialModSaveScript.from_world(d)
	if not bool(mods.get("ok", false)):
		return mods
	if _uses_mod_snapshot(write_version) and mods.get("payload") != expected_mods:
		return {"ok": false, "error": "official mod rules changed on disk"}
	if write_version == FINITE_WORLD_VERSION:
		var descriptor := BoundsSave.from_world(d)
		if not descriptor.ok:
			return descriptor
		if descriptor.payload != _finite_payload or not _verify_finite_current_channels(d):
			return {"ok": false, "error": "finite world rules or channels changed on disk"}
		var previous := ActiveContent.swap(mods.content)
		var nested := BoundsSave.validate_nested(d, descriptor.bounds, _target_building_shape)
		ActiveContent.swap(previous)
		if not nested.ok:
			return nested
	if int(d.get("item_version", -1)) != ITEM_VERSION:
		return {"ok": false, "error": "saved file lost its item schema version"}
	if int(d.get("surface_resource_generator_version", -1)) != SURFACE_RESOURCE_GENERATOR_VERSION:
		return {"ok": false, "error": "saved file lost its surface resource generator version"}
	if int(d.get("plant_history_archive_version", -1)) != PLANT_HISTORY_ARCHIVE_VERSION:
		return {"ok": false, "error": "saved file lost its plant history archive version"}
	var stored_manifest: Variant = d.get("plant_history_archive_manifest", null)
	if not _history_archive_manifests_match(stored_manifest, expected_history_manifest):
		return {"ok": false, "error": "saved file has an invalid plant history archive manifest"}
	# Verify the archive one page at a time; load_world() is the only caller
	# that materializes legacy event arrays.
	var archive_check: Dictionary = _read_plant_history_archive_manifest_v4(
		stored_manifest as Dictionary, float(d.get("world_time", -1.0)))
	if not bool(archive_check.get("ok", false)):
		return {"ok": false, "error": "saved plant history archive does not verify: " + str(archive_check.get("error", ""))}
	var archive_chunk_count: int = int(archive_check.get("chunk_count", -1))
	if archive_chunk_count != expected_chunks:
		return {"ok": false, "error": "saved plant history archive chunk count mismatch"}
	var chunks: Array = d.get("modified_chunks", [])
	if chunks.size() != expected_chunks:
		return {"ok": false, "error": "saved chunk count %d != expected %d" % [chunks.size(), expected_chunks]}
	for record_v in chunks:
		if not (record_v is Dictionary):
			return {"ok": false, "error": "saved chunk record is not an object"}
		var record: Dictionary = record_v as Dictionary
		var sparse: bool = bool(record.get("ecology_only", false))
		# Exactly one shape per record: full terrain, or terrain-free ecology.
		if sparse == record.has("tiles_b64"):
			return {"ok": false, "error": "saved chunk record has an ambiguous shape (ecology_only=%s)" % str(sparse)}
		if sparse and not record.has("ecology"):
			return {"ok": false, "error": "saved ecology-only chunk record lost its ecology payload"}
		if sparse:
			if record.has("item_stacks") or record.has("item_schema_version"):
				return {"ok": false, "error": "saved ecology-only chunk record carries item stacks"}
		else:
			if not record.has("item_stacks"):
				return {"ok": false, "error": "saved full chunk record has no item stacks"}
			if record.has("ground_ore_ids_b64") or record.has("ground_ore_counts_b64"):
				return {"ok": false, "error": "saved chunk record has two ground authorities"}
			if int(record.get("item_schema_version", -1)) != ItemTypesScript.SCHEMA_VERSION:
				return {"ok": false, "error": "saved chunk record has a wrong item schema version"}
	if not d.has("colony_state"):
		return {"ok": false, "error": "saved file lost its colony state"}
	var colony_probe: Object = ColonyStateScript.new()
	if not bool(colony_probe.call("deserialize", d.get("colony_state"))):
		return {"ok": false, "error": "saved colony state does not decode: " + str(colony_probe.get("last_error"))}
	if int(colony_probe.call("building_count")) != expected_buildings:
		return {"ok": false, "error": "saved building count %d != expected %d" % [int(colony_probe.call("building_count")), expected_buildings]}
	if not d.has("work_settings"):
		return {"ok": false, "error": "saved file lost its work settings"}
	var settings_probe: Object = WorkSettingsScript.new()
	if not bool(settings_probe.call("deserialize", d.get("work_settings"))):
		return {"ok": false, "error": "saved work settings do not decode: " + str(settings_probe.get("last_error"))}
	var settings_check: Dictionary = _settings_match(settings_probe, expected_settings)
	if not bool(settings_check.get("ok", false)):
		return {"ok": false, "error": str(settings_check.get("error", "work settings changed on disk"))}
	if int(d.get("ecology_version", -1)) != ECOLOGY_VERSION:
		return {"ok": false, "error": "saved file lost its ecology version"}
	if int(d.get("ecology_generator_version", -1)) != ECOLOGY_GENERATOR_VERSION:
		return {"ok": false, "error": "saved file lost its ecology generator version"}
	return {"ok": true}


## Compares a decoded WorkSettings instance against the payload that was written.
## Compares per (colonist, job) priority values instead of raw JSON text, because
## JSON turns every number into a float on the way back.
func _settings_match(probe: Object, expected: Dictionary) -> Dictionary:
	if expected.is_empty():
		return {"ok": true}
	# Issue #52: a v5 payload stores shared identities, not per-colonist rows, so
	# the comparison asks the decoded object what each colonist's effective policy
	# is instead of reading a field that no longer exists.
	if int(expected.get("version", 0)) >= WorkSettingsScript.SCHEMA_VERSION:
		return _settings_match_identities(probe, expected)
	var raw: Variant = expected.get("priorities", {})
	if not (raw is Dictionary):
		return {"ok": false, "error": "work settings payload has no priorities object"}
	var rows: Dictionary = raw as Dictionary
	var seen: int = 0
	for id in rows.keys():
		var row: Dictionary = rows[id] as Dictionary
		for job in row.keys():
			seen += 1
			var want: int = int(row[job])
			var got: int = int(probe.call("job_priority", str(id), str(job)))
			if got != want:
				return {"ok": false, "error": "work settings '%s/%s' wrote %d but read back %d" % [str(id), str(job), want, got]}
	var actual: int = 0
	for id in (probe.get("priorities") as Dictionary).keys():
		var row: Dictionary = (probe.get("priorities") as Dictionary)[id] as Dictionary
		for job in row.keys():
			if int(row[job]) > 0:
				actual += 1
	if actual != seen:
		return {"ok": false, "error": "saved work settings hold %d priorities, expected %d" % [actual, seen]}
	return {"ok": true}

## Verifies a written v5 payload against the object that produced it: every
## colonist still points at the identity that was written, every job still
## resolves to the same level, and no identity name or id was lost.
func _settings_match_identities(probe: Object, expected: Dictionary) -> Dictionary:
	var profiles: Dictionary = expected.get("profiles", {}) as Dictionary
	var links: Dictionary = expected.get("assignments", {}) as Dictionary
	if (probe.call("profile_ids") as Array).size() != profiles.size():
		return {"ok": false, "error": "saved file holds %d work identities, expected %d" % [
			(probe.call("profile_ids") as Array).size(), profiles.size()]}
	for profile_v in profiles.keys():
		var profile_id: String = str(profile_v)
		var entry: Dictionary = profiles[profile_v] as Dictionary
		if str(probe.call("profile_name", profile_id)) != str(entry.get("name", "")):
			return {"ok": false, "error": "work identity '%s' lost its name" % profile_id}
		var policy: Dictionary = entry.get("priorities", {}) as Dictionary
		for job_v in WorkSettingsScript.KNOWN_JOBS:
			var job: String = str(job_v)
			var want: int = int(policy.get(job, 0))
			if int(probe.call("profile_priority", profile_id, job)) != want:
				return {"ok": false, "error": "work identity '%s/%s' wrote %d but read back %d" % [
					profile_id, job, want, int(probe.call("profile_priority", profile_id, job))]}
	for id_v in links.keys():
		var id: String = str(id_v)
		var target: String = str(links[id_v])
		if str(probe.call("profile_of", id)) != target:
			return {"ok": false, "error": "colonist '%s' was written with identity '%s' but read back '%s'" % [
				id, target, str(probe.call("profile_of", id))]}
		var policy: Dictionary = (profiles.get(target, {}) as Dictionary).get("priorities", {}) as Dictionary
		for job_v in WorkSettingsScript.KNOWN_JOBS:
			var job: String = str(job_v)
			var want: int = int(policy.get(job, 0))
			if int(probe.call("job_priority", id, job)) != want:
				return {"ok": false, "error": "work policy for '%s/%s' wrote %d but read back %d" % [
					id, job, want, int(probe.call("job_priority", id, job))]}
	return {"ok": true}


## Move each chunk's event journal into independently compressed pages. The
## records themselves retain an event count, while the sidecar retains the
## complete ordered-by-sequence journal for reconstruction and historical replay.
## Extract only events created since the last committed archive. Older events stay
## in the slot-level page source and are never rebuilt into a ChunkData array.
func _split_plant_history_records(records: Array) -> Dictionary:
	var archive: Dictionary = {}
	for record_index in records.size():
		if not (records[record_index] is Dictionary):
			return {"ok": false, "error": "modified chunk record is not an object"}
		var record: Dictionary = records[record_index] as Dictionary
		var key: String = str(record.get("key", ""))
		var ecology_v: Variant = record.get("ecology", null)
		if key == "" or not (ecology_v is Dictionary):
			return {"ok": false, "error": "modified chunk has no key or ecology payload"}
		var ecology: Dictionary = ecology_v as Dictionary
		var events_v: Variant = ecology.get("plant_history_events", null)
		if not (events_v is Array):
			return {"ok": false, "error": "modified chunk has no plant history event array: " + key}
		var pending: Array = (events_v as Array).duplicate(true)
		for event_v in pending:
			if not (event_v is Dictionary):
				return {"ok": false, "error": "pending plant history contains an invalid event: " + key}
		pending.sort_custom(_history_event_before)
		var archived_count: int = int(_plant_history_archive_source.call("event_count", key))
		var total_count: int = archived_count + pending.size()
		var next_sequence: int = int(ecology.get("plant_history_next_sequence", -1))
		if next_sequence != total_count:
			var first_pending_sequence: int = int((pending[0] as Dictionary).get("sequence", -1)) if not pending.is_empty() else -1
			var last_pending_sequence: int = int((pending[pending.size() - 1] as Dictionary).get("sequence", -1)) if not pending.is_empty() else -1
			return {"ok": false, "error": "plant history sequence/count mismatch for %s (archived=%d pending=%d next=%d first=%d last=%d)" % [key, archived_count, pending.size(), next_sequence, first_pending_sequence, last_pending_sequence]}
		archive[key] = {
			"count": total_count,
			"pending": pending,
			"checkpoint_time": float(ecology.get("plant_history_checkpoint_time", -1.0)),
		}
		ecology.erase("plant_history_events")
		ecology["plant_history_event_count"] = total_count
		record["ecology"] = ecology
		records[record_index] = record
	return {"ok": true, "records": archive}


func _history_event_before(a: Dictionary, b: Dictionary) -> bool:
	var at: float = float(a.get("time", 0.0))
	var bt: float = float(b.get("time", 0.0))
	if not is_equal_approx(at, bt):
		return at < bt
	return int(a.get("sequence", 0)) < int(b.get("sequence", 0))

func _valid_history_archive_filename(file_name: String) -> bool:
	return file_name.begins_with(PLANT_HISTORY_ARCHIVE_PREFIX) \
		and file_name.ends_with(".bin") \
		and file_name.find("/") < 0 and file_name.find("\\") < 0


## Each page is an independent ZSTD stream and FileAccess operation. The save
## writer never has to serialize one unbounded history blob.
func _write_plant_history_page(file_name: String, page: Array) -> Dictionary:
	if not _valid_history_archive_filename(file_name) or page.is_empty() \
			or page.size() > PLANT_HISTORY_PAGE_EVENTS:
		return {"ok": false, "error": "invalid history page metadata"}
	var path: String = "%s/%s" % [slot_dir(), file_name]
	var file: FileAccess = FileAccess.open_compressed(
		path, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if file == null:
		return {"ok": false, "error": "cannot open history page for write (error=%d)" % FileAccess.get_open_error()}
	file.store_var(PlantHistoryArchiveSourceScript.pack_page(page), false)
	file.flush()
	var write_error: int = file.get_error()
	file.close()
	if write_error != OK:
		DirAccess.remove_absolute(path)
		return {"ok": false, "error": "history page write failed (error=%d)" % write_error}
	var check: Dictionary = _read_plant_history_page(file_name)
	if not bool(check.get("ok", false)) or (check.get("events", []) as Array).size() != page.size():
		DirAccess.remove_absolute(path)
		return {"ok": false, "error": "history page read-back failed: " + str(check.get("error", ""))}
	return {"ok": true}


func _read_plant_history_page(file_name: String) -> Dictionary:
	if not _valid_history_archive_filename(file_name):
		return {"ok": false, "error": "invalid history page filename"}
	var path: String = "%s/%s" % [slot_dir(), file_name]
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "history page file is missing: " + file_name,
			"category": INCOMPLETE_BUNDLE}
	var file: FileAccess = FileAccess.open_compressed(
		path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if file == null:
		return {"ok": false, "error": "cannot open history page (error=%d)" % FileAccess.get_open_error()}
	var raw: Variant = file.get_var(false)
	var read_error: int = file.get_error()
	file.close()
	if read_error != OK or not (raw is Array):
		return {"ok": false, "error": "history page is not a readable event array"}
	var events := PlantHistoryArchiveSourceScript.unpack_page(raw)
	if events.is_empty() or events.size() > PLANT_HISTORY_PAGE_EVENTS:
		return {"ok": false, "error": "history page exceeds its event bound"}
	for event_v in events:
		if not (event_v is Dictionary):
			return {"ok": false, "error": "history page contains a non-object event"}
	return {"ok": true, "events": events}


## Compare a JSON round-trip manifest by meaning rather than Variant
## numeric type: JSON decodes integer counters as floats, while the in-memory
## writer created them as ints. File names and page order remain exact.
func _history_archive_number_matches(a: Variant, b: Variant) -> bool:
	if not (a is int or a is float) or not (b is int or b is float):
		return false
	return is_equal_approx(float(a), float(b))


func _history_archive_manifests_match(stored_v: Variant, expected: Dictionary) -> bool:
	if not (stored_v is Dictionary):
		return false
	var stored: Dictionary = stored_v as Dictionary
	var version_v: Variant = stored.get("version", null)
	if not _is_version_number(version_v) or int(version_v) != PLANT_HISTORY_ARCHIVE_VERSION:
		return false
	var stored_chunks_v: Variant = stored.get("chunks", null)
	var expected_chunks_v: Variant = expected.get("chunks", null)
	if not (stored_chunks_v is Dictionary) or not (expected_chunks_v is Dictionary):
		return false
	var stored_chunks: Dictionary = stored_chunks_v as Dictionary
	var expected_chunks: Dictionary = expected_chunks_v as Dictionary
	if stored_chunks.size() != expected_chunks.size():
		return false
	for key_v in expected_chunks.keys():
		var key: String = str(key_v)
		if not stored_chunks.has(key):
			return false
		var stored_entry_v: Variant = stored_chunks.get(key, null)
		var expected_entry_v: Variant = expected_chunks.get(key_v, null)
		if not (stored_entry_v is Dictionary) or not (expected_entry_v is Dictionary):
			return false
		var stored_entry: Dictionary = stored_entry_v as Dictionary
		var expected_entry: Dictionary = expected_entry_v as Dictionary
		if int(stored_entry.get("count", -1)) != int(expected_entry.get("count", -2)):
			return false
		var stored_pages_v: Variant = stored_entry.get("pages", null)
		var expected_pages_v: Variant = expected_entry.get("pages", null)
		if not (stored_pages_v is Array) or not (expected_pages_v is Array):
			return false
		var stored_pages: Array = stored_pages_v as Array
		var expected_pages: Array = expected_pages_v as Array
		if stored_pages.size() != expected_pages.size():
			return false
		for page_index in expected_pages.size():
			var stored_page_v: Variant = stored_pages[page_index]
			var expected_page_v: Variant = expected_pages[page_index]
			if not (stored_page_v is Dictionary) or not (expected_page_v is Dictionary):
				return false
			var stored_page: Dictionary = stored_page_v as Dictionary
			var expected_page: Dictionary = expected_page_v as Dictionary
			if str(stored_page.get("file", "")) != str(expected_page.get("file", "")):
				return false
			if int(stored_page.get("count", -1)) != int(expected_page.get("count", -2)):
				return false
			for field in ["first_time", "last_time", "max_applied_time", "max_unapplied_time"]:
				if not _history_archive_number_matches(stored_page.get(field, null), expected_page.get(field, null)):
					return false
			for field in ["first_sequence", "last_sequence"]:
				if int(stored_page.get(field, -1)) != int(expected_page.get(field, -2)):
					return false
	return true

func _write_plant_history_archive(archive: Dictionary) -> Dictionary:
	var generation := "%d_%d_%d" % [OS.get_process_id(), get_instance_id(), Time.get_ticks_usec()]
	var manifest: Dictionary = {"version": PLANT_HISTORY_ARCHIVE_VERSION, "chunks": {}}
	var chunk_manifest: Dictionary = {}
	var written_files: Array = []
	var page_ordinal: int = 0
	for key_v in archive.keys():
		var key: String = str(key_v)
		var entry: Dictionary = archive[key_v] as Dictionary
		var expected_count: int = int(entry.get("count", -1))
		var pending: Array = entry.get("pending", []) as Array
		var checkpoint_time: float = float(entry.get("checkpoint_time", -1.0))
		var archived_count: int = int(_plant_history_archive_source.call("event_count", key))
		if expected_count < 0 or archived_count + pending.size() != expected_count:
			_remove_plant_history_pages(written_files)
			return {"ok": false, "error": "plant history source count changed while saving: " + key}
		var pages: Array = []
		var page: Array = []
		var old_index: int = 0
		var pending_index: int = 0
		while old_index < archived_count or pending_index < pending.size():
			var old_event: Dictionary = {}
			if old_index < archived_count:
				old_event = _plant_history_archive_source.call(
					"event_at", key, old_index, checkpoint_time) as Dictionary
				if old_event.is_empty():
					_remove_plant_history_pages(written_files)
					return {"ok": false, "error": "cannot read archived event %d for %s" % [old_index, key]}
			var pending_event: Dictionary = {}
			if pending_index < pending.size():
				pending_event = pending[pending_index] as Dictionary
			var take_old: bool = not old_event.is_empty() and (
				pending_event.is_empty() or _history_event_before(old_event, pending_event))
			if take_old:
				page.append(old_event.duplicate(true))
				old_index += 1
			else:
				page.append(pending_event.duplicate(true))
				pending_index += 1
			if page.size() >= PLANT_HISTORY_PAGE_EVENTS:
				var file_name: String = "%s%s_%d.bin" % [
					PLANT_HISTORY_ARCHIVE_PREFIX, generation, page_ordinal]
				while FileAccess.file_exists("%s/%s" % [slot_dir(), file_name]):
					page_ordinal += 1
					file_name = "%s%s_%d.bin" % [
						PLANT_HISTORY_ARCHIVE_PREFIX, generation, page_ordinal]
				page_ordinal += 1
				var written: Dictionary = _write_plant_history_page(file_name, page)
				if not bool(written.get("ok", false)):
					_remove_plant_history_pages(written_files)
					return {"ok": false, "error": str(written.get("error", "page write failed"))}
				pages.append(_history_page_descriptor(file_name, page))
				written_files.append(file_name)
				page = []
		if not page.is_empty():
			var final_name: String = "%s%s_%d.bin" % [
				PLANT_HISTORY_ARCHIVE_PREFIX, generation, page_ordinal]
			while FileAccess.file_exists("%s/%s" % [slot_dir(), final_name]):
				page_ordinal += 1
				final_name = "%s%s_%d.bin" % [
					PLANT_HISTORY_ARCHIVE_PREFIX, generation, page_ordinal]
			page_ordinal += 1
			var final_write: Dictionary = _write_plant_history_page(final_name, page)
			if not bool(final_write.get("ok", false)):
				_remove_plant_history_pages(written_files)
				return {"ok": false, "error": str(final_write.get("error", "page write failed"))}
			pages.append(_history_page_descriptor(final_name, page))
			written_files.append(final_name)
		chunk_manifest[key] = {"count": expected_count, "pages": pages}
	manifest["chunks"] = chunk_manifest
	var check: Dictionary = _read_plant_history_archive_manifest_v4(manifest)
	if not bool(check.get("ok", false)):
		_remove_plant_history_pages(written_files)
		return {"ok": false, "error": "history archive manifest read-back failed: " + str(check.get("error", ""))}
	return {"ok": true, "manifest": manifest, "files": written_files}


func _history_page_descriptor(file_name: String, page: Array) -> Dictionary:
	var first: Dictionary = page[0] as Dictionary
	var last: Dictionary = page[page.size() - 1] as Dictionary
	var max_applied_time: float = -1.0
	var max_unapplied_time: float = -1.0
	for event_v in page:
		var event: Dictionary = event_v as Dictionary
		var event_time: float = float(event.get("time", -1.0))
		if bool(event.get("projection_applied", true)):
			max_applied_time = maxf(max_applied_time, event_time)
		else:
			max_unapplied_time = maxf(max_unapplied_time, event_time)
	return {
		"file": file_name,
		"count": page.size(),
		"first_time": float(first.get("time", -1.0)),
		"first_sequence": int(first.get("sequence", -1)),
		"last_time": float(last.get("time", -1.0)),
		"last_sequence": int(last.get("sequence", -1)),
		"max_applied_time": max_applied_time,
		"max_unapplied_time": max_unapplied_time,
	}

func _read_plant_history_archive_manifest_v4(
		manifest: Dictionary, saved_world_time: float = -1.0) -> Dictionary:
	var version_v: Variant = manifest.get("version", null)
	if not _is_version_number(version_v) or int(version_v) != PLANT_HISTORY_ARCHIVE_VERSION:
		return {"ok": false, "error": "unsupported plant history archive v4 manifest version"}
	var raw_chunks: Variant = manifest.get("chunks", null)
	if not (raw_chunks is Dictionary):
		return {"ok": false, "error": "plant history v4 manifest chunks is not an object"}
	var files_seen: Dictionary = {}
	var chunk_count: int = 0
	for key_v in (raw_chunks as Dictionary).keys():
		if not (key_v is String) or str(key_v) == "":
			return {"ok": false, "error": "manifest contains an invalid chunk key"}
		chunk_count += 1
		var entry_v: Variant = (raw_chunks as Dictionary).get(key_v, null)
		if not (entry_v is Dictionary):
			return {"ok": false, "error": "manifest chunk entry is not an object"}
		var entry: Dictionary = entry_v as Dictionary
		var count_v: Variant = entry.get("count", null)
		var pages_v: Variant = entry.get("pages", null)
		if not _is_version_number(count_v) or not (pages_v is Array):
			return {"ok": false, "error": "manifest chunk page metadata is invalid"}
		var expected_count: int = int(count_v)
		var pages: Array = pages_v as Array
		if expected_count == 0 and not pages.is_empty():
			return {"ok": false, "error": "empty event journal has non-empty page list"}
		if expected_count > 0 and pages.is_empty():
			return {"ok": false, "error": "non-empty event journal has no pages"}
		var decoded_count: int = 0
		var previous_last: Dictionary = {}
		for page_index in pages.size():
			var descriptor_v: Variant = pages[page_index]
			if not (descriptor_v is Dictionary):
				return {"ok": false, "error": "history page descriptor is not an object"}
			var descriptor: Dictionary = descriptor_v as Dictionary
			var file_v: Variant = descriptor.get("file", null)
			var page_count_v: Variant = descriptor.get("count", null)
			if not (file_v is String) or not _valid_history_archive_filename(str(file_v)):
				return {"ok": false, "error": "manifest contains an invalid page filename"}
			if not _is_version_number(page_count_v):
				return {"ok": false, "error": "history page count is invalid"}
			var file_name: String = str(file_v)
			var page_count: int = int(page_count_v)
			if files_seen.has(file_name):
				return {"ok": false, "error": "manifest references a page more than once"}
			if page_count <= 0 or page_count > PLANT_HISTORY_PAGE_EVENTS:
				return {"ok": false, "error": "history page exceeds its event bound"}
			if page_index < pages.size() - 1 and page_count != PLANT_HISTORY_PAGE_EVENTS:
				return {"ok": false, "error": "non-final history page is not full"}
			files_seen[file_name] = true
			var page_result: Dictionary = _read_plant_history_page(file_name)
			if not bool(page_result.get("ok", false)):
				return page_result
			var page_events: Array = page_result.get("events", []) as Array
			if page_events.size() != page_count:
				return {"ok": false, "error": "history page count does not match its descriptor"}
			var previous_event: Dictionary = {}
			for event_v in page_events:
				if not (event_v is Dictionary):
					return {"ok": false, "error": "history page contains a non-object event"}
				var event: Dictionary = event_v as Dictionary
				var event_time_v: Variant = event.get("time", null)
				var sequence_v: Variant = event.get("sequence", null)
				var cell_v: Variant = event.get("cell", null)
				var kind_v: Variant = event.get("kind", null)
				var amount_v: Variant = event.get("amount", null)
				var projection_applied_v: Variant = event.get("projection_applied", null)
				if not (event_time_v is int or event_time_v is float) \
						or not _is_version_number(sequence_v) or not _is_version_number(cell_v) \
						or not _is_version_number(kind_v) or not (amount_v is int or amount_v is float) \
						or not (projection_applied_v is bool):
					return {"ok": false, "error": "history page contains an invalid event payload"}
				var event_time: float = float(event_time_v)
				var amount: float = float(amount_v)
				if not is_finite(event_time) or event_time < 0.0 \
						or int(sequence_v) <= 0 or int(cell_v) < 0 \
						or int(cell_v) >= ChunkCoordsScript.CHUNK_SIZE * ChunkCoordsScript.CHUNK_SIZE \
						or not PlantEcologyScript.is_history_kind(int(kind_v)) or not is_finite(amount) \
						or (saved_world_time >= 0.0 and event_time > saved_world_time + 0.0001):
					return {"ok": false, "error": "history page contains an out-of-range event"}
				if int(kind_v) <= 2 and amount <= 0.0:
					return {"ok": false, "error": "plant removal history event has no positive amount"}
				if int(kind_v) > 2 and not is_equal_approx(amount, 0.0):
					return {"ok": false, "error": "non-removal history event has an amount"}
				if not previous_event.is_empty() and not _history_event_before(previous_event, event):
					return {"ok": false, "error": "history page events are not strictly chronological"}
				previous_event = event
			var page_summary: Dictionary = _history_page_descriptor(file_name, page_events)
			var first_event: Dictionary = page_events[0] as Dictionary
			var last_event: Dictionary = page_events[page_events.size() - 1] as Dictionary
			if not previous_last.is_empty() and not _history_event_before(previous_last, first_event):
				return {"ok": false, "error": "history pages are not globally chronological"}
			for field in ["first_time", "last_time", "max_applied_time", "max_unapplied_time"]:
				if not _history_archive_number_matches(
						descriptor.get(field, null), page_summary.get(field, null)):
					return {"ok": false, "error": "history page summary mismatch: " + field}
			for field in ["first_sequence", "last_sequence"]:
				if int(descriptor.get(field, -1)) != int(page_summary.get(field, -2)):
					return {"ok": false, "error": "history page sequence summary mismatch"}
			decoded_count += page_count
			previous_last = last_event
		if decoded_count != expected_count:
			return {"ok": false, "error": "history page count does not match event total"}
	return {"ok": true, "chunk_count": chunk_count, "files": files_seen.keys()}


func _read_plant_history_archive_manifest_v2(
		manifest: Dictionary, materialize_events: bool = true) -> Dictionary:
	var version_v: Variant = manifest.get("version", null)
	if not _is_version_number(version_v) or int(version_v) != PLANT_HISTORY_ARCHIVE_V2_VERSION:
		return {"ok": false, "error": "unsupported plant history archive v2 manifest version"}
	var raw_chunks: Variant = manifest.get("chunks", null)
	if not (raw_chunks is Dictionary):
		return {"ok": false, "error": "plant history manifest chunks is not an object"}
	var flattened: Dictionary = {}
	var files_seen: Dictionary = {}
	var chunk_count: int = 0
	for key_v in (raw_chunks as Dictionary).keys():
		chunk_count += 1
		if not (key_v is String) or str(key_v) == "":
			return {"ok": false, "error": "manifest contains an invalid chunk key"}
		var entry_v: Variant = (raw_chunks as Dictionary).get(key_v, null)
		if not (entry_v is Dictionary):
			return {"ok": false, "error": "manifest chunk entry is not an object"}
		var entry: Dictionary = entry_v as Dictionary
		var count_v: Variant = entry.get("count", null)
		var pages_v: Variant = entry.get("pages", null)
		if not _is_version_number(count_v) or not (pages_v is Array):
			return {"ok": false, "error": "manifest chunk page metadata is invalid"}
		var expected_count: int = int(count_v)
		var pages: Array = pages_v as Array
		var events: Array = []
		var decoded_event_count: int = 0
		if expected_count == 0 and not pages.is_empty():
			return {"ok": false, "error": "empty event journal has non-empty page list"}
		if expected_count > 0 and pages.is_empty():
			return {"ok": false, "error": "non-empty event journal has no pages"}
		for page_index in pages.size():
			var file_v: Variant = pages[page_index]
			if not (file_v is String) or not _valid_history_archive_filename(str(file_v)):
				return {"ok": false, "error": "manifest contains an invalid page filename"}
			var file_name: String = str(file_v)
			if files_seen.has(file_name):
				return {"ok": false, "error": "manifest references a page more than once"}
			files_seen[file_name] = true
			var page_result: Dictionary = _read_plant_history_page(file_name)
			if not bool(page_result.get("ok", false)):
				return page_result
			var page_events: Array = page_result.get("events", []) as Array
			if page_index < pages.size() - 1 and page_events.size() != PLANT_HISTORY_PAGE_EVENTS:
				return {"ok": false, "error": "non-final history page is not full"}
			decoded_event_count += page_events.size()
			if materialize_events:
				for event_v in page_events:
					events.append(event_v)
		if decoded_event_count != expected_count:
			return {"ok": false, "error": "history page count does not match event total"}
		if materialize_events:
			flattened[str(key_v)] = events
	return {
		"ok": true,
		"records": flattened,
		"chunk_count": chunk_count,
		"files": files_seen.keys(),
	}


## Compatibility reader for the one-file v1 sidecar created by the first archive
## iteration. Version 2 manifests remain readable and migrate on the next save.
func _read_plant_history_archive(file_name: String) -> Dictionary:
	if not _valid_history_archive_filename(file_name):
		return {"ok": false, "error": "invalid legacy archive filename"}
	var path: String = "%s/%s" % [slot_dir(), file_name]
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "legacy archive file is missing"}
	var file: FileAccess = FileAccess.open_compressed(
		path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if file == null:
		return {"ok": false, "error": "cannot open legacy archive (error=%d)" % FileAccess.get_open_error()}
	var raw: Variant = file.get_var(false)
	var read_error: int = file.get_error()
	file.close()
	if read_error != OK or not (raw is Dictionary):
		return {"ok": false, "error": "legacy archive payload is not a readable object"}
	var flattened: Dictionary = {}
	for key_v in (raw as Dictionary).keys():
		var entry_v: Variant = (raw as Dictionary).get(key_v, null)
		if not (entry_v is Dictionary):
			return {"ok": false, "error": "legacy archive chunk entry is not an object"}
		var entry: Dictionary = entry_v as Dictionary
		var count_v: Variant = entry.get("count", null)
		var pages_v: Variant = entry.get("pages", null)
		if not _is_version_number(count_v) or not (pages_v is Array):
			return {"ok": false, "error": "legacy archive page metadata is invalid"}
		var events: Array = []
		for page_v in (pages_v as Array):
			if not (page_v is Array) or (page_v as Array).size() > PLANT_HISTORY_PAGE_EVENTS:
				return {"ok": false, "error": "legacy archive page exceeds event bound"}
			for event_v in page_v as Array:
				if not (event_v is Dictionary):
					return {"ok": false, "error": "legacy archive contains an invalid event"}
				events.append(event_v)
		if events.size() != int(count_v):
			return {"ok": false, "error": "legacy archive event count mismatch"}
		flattened[str(key_v)] = events
	return {"ok": true, "records": flattened}


func _remove_plant_history_pages(file_names: Array) -> void:
	for file_v in file_names:
		var file_name: String = str(file_v)
		if _valid_history_archive_filename(file_name):
			DirAccess.remove_absolute("%s/%s" % [slot_dir(), file_name])


## --- Load -----------------------------------------------------------------

## Shared failure shape for load_world(). Load failures are loud on purpose: a
## caller that ignores `ok` is exactly how a broken save gets overwritten.
func _load_fail(message: String) -> Dictionary:
	_last_load_error = message
	push_error("[WorldSave:%s] load failed: %s" % [slot, message])
	return {"ok": false, "error": message}


## JSON has one number type, so a version read back from disk is a float even
## when it was written as `2`. Accept an int or an exactly integral float and
## reject everything else: `2.5` must not be truncated into version 2, and a
## string "2" must not sneak past the version gate.
static func _is_version_number(v: Variant) -> bool:
	var t: int = typeof(v)
	if t == TYPE_INT:
		return int(v) >= 0
	if t == TYPE_FLOAT:
		var f: float = float(v)
		return is_finite(f) and f == floor(f) and f >= 0.0 and f <= 4294967296.0
	return false

## Version 3 is the current format. Versions 1 (MVP-01/02A) and 2 (MVP-02B) are
## migrated once, in memory: terrain tiles and their edits are preserved, the
## four resource channels are rebuilt from the deterministic generator only when
## a version 1 record really lacks them, and a legal empty colony state is added.
## Any other version is rejected outright -- no guessing, no downgrade, and no
## "missing array" heuristics.
##
## The colony state and the exploration payload are validated with throwaway
## instances BEFORE `_modified` is replaced, so a bad payload fails the whole
## load while the session still holds its previous data.
func load_world() -> Dictionary:
	if not FileAccess.file_exists(save_path()):
		return _load_fail("save file missing: " + save_path())
	var f: FileAccess = FileAccess.open(save_path(), FileAccess.READ)
	if f == null:
		return _load_fail("cannot open save file, error=%d" % FileAccess.get_open_error())
	var byte_count := f.get_length()
	var bytes := f.get_buffer(byte_count)
	f.close()
	if bytes.size() != byte_count:
		return _load_fail("save file could not be read completely")
	var digest := HashingContext.new()
	if digest.start(HashingContext.HASH_SHA256) != OK or digest.update(bytes) != OK:
		return _load_fail("cannot record the save file revision")
	var loaded_sha := digest.finish().hex_encode()
	var parsed: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	if not (parsed is Dictionary):
		return _load_fail("save file is not valid JSON")
	var data: Dictionary = parsed as Dictionary
	if str(data.get("format", "")) != FORMAT:
		return _load_fail("unknown save format")
	if not data.has("version"):
		return _load_fail("missing save version")
	if not _is_version_number(data.get("version")):
		return _load_fail("save version is not an integer")
	var version: int = int(data.get("version"))
	var max_version := FINITE_WORLD_VERSION
	if version < LEGACY_VERSION or version > max_version:
		return _load_fail("unsupported save version: %d (supported: %d through %d)" % [
			version, LEGACY_VERSION, max_version])
	var descriptor: Dictionary = {}
	if version == FINITE_WORLD_VERSION or data.has(BoundsSave.FIELD):
		descriptor = BoundsSave.from_world(data)
		if not descriptor.ok:
			return _load_fail(descriptor.error)
		if descriptor.payload != BoundsSave.encode_finite(FINITE_FIRST, FINITE_STOP).payload:
			return _load_fail("unknown finite world preset")
		if not _verify_finite_current_channels(data):
			return _load_fail("finite snapshot requires current ecology and archive channels")
	var mods := OfficialModSaveScript.from_world(data)
	if not bool(mods.get("ok", false)):
		var failure := _load_fail(str(mods.get("error", "invalid official mod rules")))
		failure.module_error = failure.error
		return failure
	# Probing a second slot cannot alter the running colony. Resolve footprints
	# under the target's definitions before pages are opened or data adopted.
	var previous := ActiveContent.swap(mods.content)
	if version == FINITE_WORLD_VERSION:
		var nested := BoundsSave.validate_nested(data, descriptor.bounds, _target_building_shape)
		if not nested.ok:
			ActiveContent.swap(previous)
			return _load_fail(nested.error)
	var result := _decode_world(data, version, mods, descriptor)
	ActiveContent.swap(previous)
	if bool(result.get("ok", false)):
		_disk_world_sha = loaded_sha
	return result


## Reconstruct against the target save's rules, not the current scene.
func _generate_target_chunk(coord: Vector2i, mods: Dictionary) -> Object:
	return ChunkGeneratorScript.generate(coord, ChunkCoordsScript.SEED, {}, bool(mods.get("enabled", {}).get("uf.corruption", true)))


func _decode_world(data: Dictionary, version: int, mods: Dictionary, extent: Dictionary = {}) -> Dictionary:

	# The item marker separates v4 stack records from the v1-v3 dedicated
	# ground-ore channels. It must not be smuggled into an old file, and a v4
	# file must not claim an item schema this build cannot decode.
	if version >= VERSION:
		if not data.has("item_version"):
			return _load_fail("missing item_version in a version %d save" % version)
		if not _is_version_number(data.get("item_version")) or int(data.get("item_version")) != ITEM_VERSION:
			return _load_fail("item_version mismatch: expected %d" % ITEM_VERSION)
	elif data.has("item_version"):
		return _load_fail("version %d save must not carry an item_version marker" % version)

	if not data.has("generator_version"):
		var missing: Dictionary = _load_fail("missing generator_version: cannot verify terrain compatibility")
		missing["generator_compatible"] = false
		return missing
	if not _is_version_number(data.get("generator_version")):
		var bad_generator: Dictionary = _load_fail("generator_version is not an integer: cannot verify terrain compatibility")
		bad_generator["generator_compatible"] = false
		return bad_generator
	var generator_version: int = int(data.get("generator_version", -1))
	if generator_version != GENERATOR_VERSION:
		var stale: Dictionary = _load_fail("generator version mismatch: %d (expected %d)" % [generator_version, GENERATOR_VERSION])
		stale["generator_compatible"] = false
		return stale

	# Version 2 and 3 both carry the mandatory surface-resource version, separate
	# from the terrain version. A file without it is corruption, never a legacy
	# file: silently rebuilding would resurrect depleted veins.
	if version >= V2_VERSION:
		if not data.has("surface_resource_generator_version"):
			return _load_fail("missing surface_resource_generator_version in a version %d save" % version)
		if not _is_version_number(data.get("surface_resource_generator_version")):
			return _load_fail("surface_resource_generator_version is not an integer")
		var surface_version: int = int(data.get("surface_resource_generator_version"))
		if surface_version != SURFACE_RESOURCE_GENERATOR_VERSION:
			return _load_fail("surface resource generator version mismatch: %d (expected %d)" % [surface_version, SURFACE_RESOURCE_GENERATOR_VERSION])

	# world_time was written as a constant 0.0 before the clock existed. Saves
	# without the field (v1/v2 or early v3) are legal and load as zero; a present
	# but malformed value is corruption and must fail the whole file rather than
	# silently restarting the world at zero.
	var raw_world_time: Variant = data.get("world_time", 0.0)
	var time_type: int = typeof(raw_world_time)
	if time_type != TYPE_INT and time_type != TYPE_FLOAT:
		return _load_fail("world_time is not a number")
	var saved_world_time: float = float(raw_world_time)
	if not is_finite(saved_world_time) or saved_world_time < 0.0:
		return _load_fail("world_time is not a finite non-negative number")
	data["world_time"] = saved_world_time

	# Issue #21: the root marker decides whether the chunk records owe an ecology
	# payload. Read before the chunks so a v3 file that lacks the marker is
	# treated as pre-ecology instead of corrupt.
	var ecology_check: Dictionary = _validate_ecology_marker(data, version)
	if not bool(ecology_check.get("ok", false)):
		return _load_fail(str(ecology_check.get("error", "invalid ecology marker")))
	var legacy_ecology: bool = bool(ecology_check.get("legacy", true))
	# Issue #34-A: a root without a tree marker predates trees and is rebuilt
	# from the deterministic baseline. A root WITH one declares the tree format
	# for every chunk record in the file; the payload version must equal it, so a
	# file can never mix a cursor-carrying chunk into a cursor-less root (or the
	# other way round) and be silently reinterpreted.
	var legacy_trees: bool = true
	var root_tree_version: int = 0
	if version < VERSION and data.has("tree_version"):
		return _load_fail("version %d save must not carry a tree marker" % version)
	if data.has("tree_version"):
		var tree_version_v: Variant = data.get("tree_version")
		if not _is_version_number(tree_version_v):
			return _load_fail("tree_version is not an integer")
		root_tree_version = int(tree_version_v)
		if root_tree_version != TreeTypesScript.SCHEMA_VERSION \
				and root_tree_version != TreeTypesScript.LEGACY_SCHEMA_VERSION:
			return _load_fail("tree version mismatch: %d (expected %d or %d)" % [
				root_tree_version, TreeTypesScript.LEGACY_SCHEMA_VERSION,
				TreeTypesScript.SCHEMA_VERSION])
		legacy_trees = false
	# A current tree marker inside an ecology-blind v4 root would let a chunk
	# record without `ecology` reset the tree channels while the root still
	# claims a forest. Refuse that combination instead of silently clearing it.
	if version >= VERSION and not legacy_trees and legacy_ecology:
		return _load_fail("tree_version in a save without an ecology marker")

	# Issue #82: the fauna marker follows the same three-state rule as the tree
	# marker. Absent -> pre-fauna file, whose population is derived from seed +
	# absolute coordinate exactly once. Present -> every chunk record must carry
	# a decodable fauna block. Present in a save that has no ecology marker at
	# all is refused: the block lives inside the ecology payload, so a root that
	# claims animals while denying ecology cannot describe them.
	var fauna_check: Dictionary = _validate_fauna_marker(data, version, legacy_ecology)
	if not bool(fauna_check.get("ok", false)):
		return _load_fail(str(fauna_check.get("error", "invalid fauna marker")))
	var legacy_fauna: bool = bool(fauna_check.get("legacy", true))

	# Current saves store plant event history in a compressed sidecar. Older
	# saves carry the same event array inside each ecology JSON payload.
	var has_history_archive_version: bool = data.has("plant_history_archive_version")
	var has_history_archive_file: bool = data.has("plant_history_archive_file")
	var has_history_archive_manifest: bool = data.has("plant_history_archive_manifest")
	if has_history_archive_version != (has_history_archive_file or has_history_archive_manifest) \
			or (has_history_archive_file and has_history_archive_manifest):
		return _load_fail("plant history archive marker is incomplete or ambiguous")
	var history_archive_records: Dictionary = {}
	var page_backed_history: bool = false
	var page_backed_manifest: Dictionary = {}
	var staged_history_source: Object = PlantHistoryArchiveSourceScript.new(slot_dir())
	if has_history_archive_version:
		if version < VERSION or not _is_version_number(data.get("plant_history_archive_version")):
			return _load_fail("plant history archive version marker is invalid")
		var archive_version: int = int(data.get("plant_history_archive_version"))
		var archive_result: Dictionary
		if archive_version == PLANT_HISTORY_ARCHIVE_VERSION:
			var manifest_v: Variant = data.get("plant_history_archive_manifest", null)
			if not (manifest_v is Dictionary) or has_history_archive_file:
				return _load_fail("plant history archive v4 manifest is missing or ambiguous")
			page_backed_manifest = manifest_v as Dictionary
			archive_result = _read_plant_history_archive_manifest_v4(page_backed_manifest, saved_world_time)
			page_backed_history = true
		elif archive_version == PLANT_HISTORY_ARCHIVE_V2_VERSION:
			var v2_manifest_v: Variant = data.get("plant_history_archive_manifest", null)
			if not (v2_manifest_v is Dictionary) or has_history_archive_file:
				return _load_fail("plant history archive v2 manifest is missing or ambiguous")
			archive_result = _read_plant_history_archive_manifest_v2(v2_manifest_v as Dictionary)
		elif archive_version == PLANT_HISTORY_ARCHIVE_LEGACY_VERSION:
			if not has_history_archive_file or has_history_archive_manifest:
				return _load_fail("legacy plant history archive file is missing or ambiguous")
			archive_result = _read_plant_history_archive(str(data.get("plant_history_archive_file", "")))
		else:
			return _load_fail("plant history archive version mismatch")
		if not bool(archive_result.get("ok", false)):
			var failure := _load_fail("plant history archive cannot be read: " + str(archive_result.get("error", "")))
			if archive_result.get("category") == INCOMPLETE_BUNDLE:
				failure.category = INCOMPLETE_BUNDLE
			return failure
		if page_backed_history:
			if not staged_history_source.call("configure", slot_dir(), page_backed_manifest):
				return _load_fail("plant history v4 page source could not be configured")
		else:
			history_archive_records = archive_result.get("records", {}) as Dictionary
	var colony_check: Dictionary = _validate_colony_state(data, version)
	if not bool(colony_check.get("ok", false)):
		return _load_fail(str(colony_check.get("error", "invalid colony state")))
	var colony_instance: Object = colony_check.get("colony")

	var settings_check: Dictionary = _validate_work_settings(data, version)
	if not bool(settings_check.get("ok", false)):
		return _load_fail(str(settings_check.get("error", "invalid work settings")))
	var settings_instance: Object = settings_check.get("settings")

	var exploration_check: Dictionary = _validate_exploration_payload(data, version)
	if not bool(exploration_check.get("ok", false)):
		return _load_fail(str(exploration_check.get("error", "invalid exploration payload")))
	var exploration_payload: Dictionary = exploration_check.get("payload", {})

	# Every chunk record has to decode. A record that is merely skipped would be
	# regenerated procedurally by the streamer and then dropped from the next
	# save's payload -- the player's edit would disappear without a single error.
	var raw_chunks: Variant = data.get("modified_chunks", null)
	if not (raw_chunks is Array):
		return _load_fail("modified_chunks is not an array (type %d)" % typeof(raw_chunks))
	var decoded: Dictionary = {}
	var entries: Array = raw_chunks as Array
	if has_history_archive_version:
		if page_backed_history:
			var manifest_chunks: Dictionary = page_backed_manifest.get("chunks", {}) as Dictionary
			if manifest_chunks.size() != entries.size():
				return _load_fail("plant history archive chunk count does not match modified_chunks")
		elif history_archive_records.size() != entries.size():
			return _load_fail("plant history archive chunk count does not match modified_chunks")
	var migrating: bool = version == LEGACY_VERSION
	for i in entries.size():
		var item: Variant = entries[i]
		if not (item is Dictionary):
			return _load_fail("modified_chunks[%d] is not an object (type %d)" % [i, typeof(item)])
		if has_history_archive_version:
			var record_copy: Dictionary = (item as Dictionary).duplicate(true)
			var record_key: String = str(record_copy.get("key", ""))
			var ecology_v: Variant = record_copy.get("ecology", null)
			if record_key == "" or not (ecology_v is Dictionary):
				return _load_fail("modified_chunks[%d] has no matching plant history archive entry" % i)
			var ecology_copy: Dictionary = (ecology_v as Dictionary).duplicate(true)
			var archived_count_v: Variant = ecology_copy.get("plant_history_event_count", null)
			if page_backed_history:
				var manifest_chunks: Dictionary = page_backed_manifest.get("chunks", {}) as Dictionary
				var manifest_entry_v: Variant = manifest_chunks.get(record_key, null)
				if not (manifest_entry_v is Dictionary):
					return _load_fail("modified_chunks[%d] has no matching page-backed history entry" % i)
				var archived_count: int = int((manifest_entry_v as Dictionary).get("count", -1))
				var saved_sequence: int = int(ecology_copy.get("plant_history_next_sequence", -1))
				if not _is_version_number(archived_count_v) \
						or int(archived_count_v) != archived_count or saved_sequence != archived_count:
					return _load_fail("modified_chunks[%d] plant history page count/sequence mismatch" % i)
				if ecology_copy.has("plant_history_events"):
					return _load_fail("modified_chunks[%d] duplicates inline and page-backed history" % i)
				ecology_copy.erase("plant_history_event_count")
				ecology_copy["plant_history_events"] = []
			else:
				var archived_events_v: Variant = history_archive_records.get(record_key, null)
				if not (archived_events_v is Array):
					return _load_fail("modified_chunks[%d] has no matching legacy history archive entry" % i)
				var archived_events: Array = archived_events_v as Array
				if not _is_version_number(archived_count_v) or int(archived_count_v) != archived_events.size():
					return _load_fail("modified_chunks[%d] plant history archive event count mismatch" % i)
				ecology_copy.erase("plant_history_event_count")
				ecology_copy["plant_history_events"] = archived_events
			record_copy["ecology"] = ecology_copy
			item = record_copy
		# Sparse ecology record: "the terrain is exactly what the generator
		# produces, only the plant channel differs". Rebuilding the terrain here
		# is what keeps the record small AND what proves the claim -- a record
		# that also shipped tiles would be an ambiguous duplicate shape.
		if bool((item as Dictionary).get("ecology_only", false)):
			if legacy_ecology:
				return _load_fail("modified_chunks[%d] is an ecology-only record in a pre-ecology save" % i)
			if (item as Dictionary).has("tiles_b64"):
				return _load_fail("modified_chunks[%d] is marked ecology-only but also carries terrain" % i)
			if version >= VERSION and ((item as Dictionary).has("item_stacks") or (item as Dictionary).has("ground_ore_ids_b64")):
				return _load_fail("modified_chunks[%d] ecology-only record carries ground items" % i)
			var record_coord: Variant = ChunkDataScript.coord_from_record(item)
			if record_coord == null:
				return _load_fail("modified_chunks[%d] is an ecology-only record with an invalid coord" % i)
			var rebuilt: Object = _generate_target_chunk(record_coord, mods)
			if not bool(rebuilt.call("deserialize_ecology", (item as Dictionary).get("ecology"),
					legacy_trees, saved_world_time, root_tree_version, legacy_fauna,
					record_coord)):
				return _load_fail("modified_chunks[%d] ecology payload is missing or invalid" % i)
			rebuilt.set("ecology_only_persisted", true)
			var rebuilt_key: String = str(rebuilt.key)
			if decoded.has(rebuilt_key):
				return _load_fail("duplicate chunk record: " + rebuilt_key)
			decoded[rebuilt_key] = rebuilt
			continue
		if version >= VERSION:
			if not (item as Dictionary).has("item_stacks"):
				return _load_fail("modified_chunks[%d] is a version %d record without item stacks" % [i, version])
			if (item as Dictionary).has("ground_ore_ids_b64") or (item as Dictionary).has("ground_ore_counts_b64"):
				return _load_fail("modified_chunks[%d] has two ground item authorities" % i)
		var chunk: Object = ChunkDataScript.new()
		if not bool(chunk.call("deserialize", item, not migrating, not legacy_ecology,
				legacy_trees, saved_world_time, root_tree_version, legacy_fauna)):
			if migrating:
				return _load_fail("modified_chunks[%d] does not decode as a version %d record" % [i, LEGACY_VERSION])
			# Name the channel that actually failed. A save that declares an
			# ecology version and then ships a record without a decodable payload
			# is a different bug from a broken terrain/ore channel, and the reader
			# needs to know which one to fix.
			var record: Dictionary = item as Dictionary
			if not legacy_ecology and not record.has("ecology"):
				return _load_fail("modified_chunks[%d] is missing its ecology payload" % i)
			if not legacy_ecology and not bool(chunk.call("deserialize_ecology",
					record.get("ecology"), legacy_trees, saved_world_time, root_tree_version,
					legacy_fauna, ChunkDataScript.coord_from_record(record))):
				return _load_fail("modified_chunks[%d] ecology payload is invalid" % i)
			return _load_fail("modified_chunks[%d] does not decode into a %dx%d chunk with resources" % [i, ChunkCoordsScript.CHUNK_SIZE, ChunkCoordsScript.CHUNK_SIZE])
		if migrating:
			# Rebuild only the resource channels that the old record really lacks;
			# the saved terrain tiles and the saved `modified` flag are kept
			# exactly as they were.
			if not (item as Dictionary).has("surface_ore_ids_b64"):
				var generated: Object = _generate_target_chunk(chunk.coord, mods)
				chunk.surface_ore_ids = generated.surface_ore_ids
				chunk.surface_ore_remaining = generated.surface_ore_remaining
				# The generated ground channels are empty by construction, and
				# ground items now live only in item_stacks; nothing to copy.
		var key: String = str(chunk.key)
		if key == "":
			return _load_fail("modified_chunks[%d] has an empty key" % i)
		if decoded.has(key):
			return _load_fail("duplicate chunk record: " + key)
		decoded[key] = chunk

	# A version 1 tree payload is upgraded in memory: the migration rule derives
	# the dispersal cursor from the file's own world time, and marking the chunk
	# dirty is what makes that upgrade durable on the next save. Nothing about the
	# decoded trees changes here -- only the clock they continue from.
	if root_tree_version == TreeTypesScript.LEGACY_SCHEMA_VERSION:
		for key in decoded.keys():
			(decoded[key] as Object).ecology_dirty = true

	# Pre-ecology file: rebuild the plant baseline from the generator and catch it
	# up to the file's own world time. Nothing is invented -- the baseline is a
	# pure function of seed + absolute coordinate, and the elapsed time comes from
	# the save itself. The dispersal cursor starts at the ecological origin, so
	# the bounded per-tick catch-up derives the same history the world would have
	# had if this chunk had been simulated from the start; the rebuilt state is
	# marked dirty so the next save writes it back.
	if legacy_ecology:
		for key in decoded.keys():
			var legacy_chunk: Object = decoded[key]
			var generated: Object = _generate_target_chunk(legacy_chunk.coord, mods)
			legacy_chunk.plant_type = generated.plant_type
			legacy_chunk.plant_biomass = generated.plant_biomass
			legacy_chunk.plant_flags = generated.plant_flags
			legacy_chunk.plant_updated = generated.plant_updated
			legacy_chunk.corruption = generated.corruption
			legacy_chunk.plant_next_slice = 0.0
			PlantEcologyScript.catch_up(legacy_chunk, saved_world_time)
			legacy_chunk.ecology_dirty = true

	# Pre-tree save: the deterministic generator supplies only a TEMPLATE. The
	# migrated chunk's own saved corruption and saved terrain decide which
	# template cells may carry a tree; corrupted or non-forest ground stays
	# empty (id, growth, roots and clock). Terrain, ore, plants, exploration and
	# ground items stay exactly as decoded.
	if legacy_trees:
		for key in decoded.keys():
			var tree_chunk: Object = decoded[key]
			var tree_generated: Object = _generate_target_chunk(tree_chunk.coord, mods)
			TreeEcologyScript.adopt_baseline(tree_chunk, tree_generated)

	# Pre-fauna save (Issue #82): the baseline population is a pure function of
	# the seed and the absolute coordinate, so migrating derives it once instead
	# of inventing it. The cursor is the file's own world time, on purpose: the
	# game was closed, and nothing may be simulated while it was closed. Marking
	# the chunk dirty is what makes the migration durable on the next save.
	if legacy_fauna:
		for key in decoded.keys():
			var fauna_chunk: Object = decoded[key]
			FaunaEcologyScript.baseline_animals(fauna_chunk, ChunkCoordsScript.SEED)
			# A legacy save is an already-lived world, not a newly discovered
			# area: keep the previously confirmed migrated herd adult while the
			# live first-observation rule starts its founders at t=0.
			for animal_v in (fauna_chunk.get("fauna_animals") as Array):
				var animal: Dictionary = animal_v as Dictionary
				animal["age"] = maxf(float(animal.get("age", 0.0)),
					FaunaTypesScript.mature_age(int(animal.get("species", 0))))
			fauna_chunk.fauna_next_update = saved_world_time
			fauna_chunk.ecology_dirty = true

	# Page source ownership is per save slot. Attach it only after every chunk
	# has decoded successfully, preserving the previous live session on failure.
	for key_v in decoded.keys():
		var chunk_key: String = str(key_v)
		var chunk: Object = decoded[key_v] as Object
		chunk.call("set_plant_history_archive_source", staged_history_source, chunk_key)

	# Validation finished: only now replace the session's in-memory state.
	_plant_history_archive_source = staged_history_source
	_replay_checkpoints.reset(data.get("ecology_checkpoints"))
	_modified = decoded
	_official_mod_payload = mods.get("payload", {}) if _uses_mod_snapshot(version) else {}
	_finite_payload = extent.get("payload", {})
	_finite_policy = extent.get("bounds", null)
	if _finite_policy != null:
		data["finite_world_policy"] = _finite_policy
	_bound_rules = mods.duplicate(true)
	_format_bound = true
	_disk_authorized = true
	_last_load_error = ""
	_actor_locations = ActorLocations.normalize(slot, data.get(ACTOR_LOCATION_FIELD))
	var restored_chunks: int = decoded.size()

	data["official_mod_rules"] = mods.duplicate(true)
	data["exploration"] = exploration_payload
	data["legacy_exploration"] = bool(exploration_check.get("legacy", false))
	data["colony_state"] = colony_instance
	data["work_settings"] = settings_instance
	data["work_settings_absent"] = bool(settings_check.get("absent", false))
	data["migrated_from_version"] = version if version < VERSION else 0
	data["surface_resource_generator_version"] = SURFACE_RESOURCE_GENERATOR_VERSION
	data["ecology_version"] = ECOLOGY_VERSION
	data["ecology_generator_version"] = ECOLOGY_GENERATOR_VERSION
	data["tree_version"] = TreeTypesScript.SCHEMA_VERSION
	data["tree_version_saved"] = root_tree_version
	data["legacy_ecology"] = legacy_ecology
	data["legacy_trees"] = legacy_trees
	data["fauna_version"] = FAUNA_VERSION
	data["legacy_fauna"] = legacy_fauna
	data["generator_compatible"] = true
	data["restored_chunks"] = restored_chunks
	data["ok"] = true
	return data


## Strict exploration payload gate.
##
## version 1: the field may be absent (old saves had no exploration at all) or
## an empty object, or a legal version 1 payload of 3-field triples.
## version 2: the field is mandatory and must be a legal version 2 payload.
func _validate_exploration_payload(data: Dictionary, version: int) -> Dictionary:
	var has_payload: bool = data.has("exploration")
	if version == LEGACY_VERSION:
		if not has_payload:
			return {"ok": true, "legacy": true, "payload": {}}
		var raw_legacy: Variant = data.get("exploration")
		if not (raw_legacy is Dictionary):
			return {"ok": false, "error": "exploration is not an object in a version 1 save"}
		var legacy_dict: Dictionary = raw_legacy as Dictionary
		if legacy_dict.is_empty():
			return {"ok": true, "legacy": false, "payload": {}}
		if not _is_version_number(legacy_dict.get("version")) or int(legacy_dict.get("version")) != ExplorationScript.LEGACY_STATE_VERSION:
			return {"ok": false, "error": "version 1 save carries an exploration payload that is not version %d" % ExplorationScript.LEGACY_STATE_VERSION}
		var legacy_probe: Object = ExplorationScript.new()
		if not bool(legacy_probe.call("deserialize", legacy_dict)):
			return {"ok": false, "error": "version 1 exploration payload is invalid"}
		return {"ok": true, "legacy": false, "payload": legacy_dict}

	if not has_payload:
		return {"ok": false, "error": "missing exploration payload in a version %d save" % version}
	var raw: Variant = data.get("exploration")
	if not (raw is Dictionary):
		return {"ok": false, "error": "exploration is not an object"}
	var payload: Dictionary = raw as Dictionary
	if payload.is_empty():
		return {"ok": false, "error": "empty exploration payload in a version %d save" % version}
	if not _is_version_number(payload.get("version")):
		return {"ok": false, "error": "exploration version is not an integer"}
	var payload_version: int = int(payload.get("version"))
	# A version 3 file may still carry a version 2 exploration payload (written
	# before the plant snapshot channel existed). It is migrated in memory by
	# ExplorationState on load and rewritten as the current version on the next
	# save; a future version is refused rather than guessed at.
	if payload_version < ExplorationScript.MIN_STATE_VERSION or payload_version > ExplorationScript.STATE_VERSION:
		return {"ok": false, "error": "unsupported exploration version %d (supported: %d..%d)" % [
			payload_version, ExplorationScript.MIN_STATE_VERSION, ExplorationScript.STATE_VERSION
		]}
	var probe: Object = ExplorationScript.new()
	if not bool(probe.call("deserialize", payload)):
		return {"ok": false, "error": "exploration payload is invalid"}
	return {"ok": true, "legacy": false, "payload": payload}


## Ecology marker gate (Issue #21).
##
## The plant layer was added to an existing version 3 format, so the root marker
## is what separates "this file knows about plants" from "this file was written
## before they existed":
##   - absent  -> pre-ecology file; every chunk record is rebuilt from the
##                deterministic baseline at the file's own world time;
##   - present -> must be version 1 with a matching generator version, and every
##                modified chunk record then owes a decodable ecology payload.
## Versions 1 and 2 predate the plant layer entirely, so a marker smuggled into
## one of them is corruption rather than something to guess about.
func _validate_ecology_marker(data: Dictionary, version: int) -> Dictionary:
	var has_marker: bool = data.has("ecology_version")
	# The marker was introduced in v3 and is still legal in v4; only the older
	# roots reject it.
	if version < V3_VERSION:
		if has_marker:
			return {"ok": false, "error": "version %d save must not carry an ecology marker" % version}
		return {"ok": true, "legacy": true}
	if not has_marker:
		return {"ok": true, "legacy": true}
	if not _is_version_number(data.get("ecology_version")):
		return {"ok": false, "error": "ecology_version is not an integer"}
	var schema: int = int(data.get("ecology_version"))
	if schema != ECOLOGY_VERSION:
		return {"ok": false, "error": "ecology version mismatch: %d (expected %d)" % [schema, ECOLOGY_VERSION]}
	if not data.has("ecology_generator_version"):
		return {"ok": false, "error": "missing ecology_generator_version in an ecology-aware save"}
	if not _is_version_number(data.get("ecology_generator_version")):
		return {"ok": false, "error": "ecology_generator_version is not an integer"}
	var generator: int = int(data.get("ecology_generator_version"))
	if generator != ECOLOGY_GENERATOR_VERSION:
		return {"ok": false, "error": "ecology generator version mismatch: %d (expected %d)" % [generator, ECOLOGY_GENERATOR_VERSION]}
	return {"ok": true, "legacy": false}


## Fauna marker gate (Issue #82).
##
## The wild-herbivore channel is a sub-block of the ecology payload, so it is
## coupled to the ecology marker as well as to its own:
##   - absent        -> pre-fauna file; the baseline population is derived from
##                     seed + absolute coordinate once, at the file's world time;
##   - present       -> must equal FAUNA_VERSION and every chunk record then owes
##                     a decodable fauna block, including the "zero animals"
##                     state that keeps an exhausted valley exhausted;
##   - present + no ecology marker -> refused. There is nowhere for the block to
##                     live in a record that denies ecology, so a file claiming
##                     both would have to be reinterpreted -- never guessed at.
## Versions 1 and 2 predate even the plant layer, so a marker smuggled into one
## of them is corruption rather than something to migrate.
func _validate_fauna_marker(data: Dictionary, version: int, legacy_ecology: bool) -> Dictionary:
	var has_marker: bool = data.has("fauna_version")
	if version < V3_VERSION:
		if has_marker:
			return {"ok": false, "error": "version %d save must not carry a fauna marker" % version}
		return {"ok": true, "legacy": true}
	if not has_marker:
		return {"ok": true, "legacy": true}
	if not _is_version_number(data.get("fauna_version")):
		return {"ok": false, "error": "fauna_version is not an integer"}
	var schema: int = int(data.get("fauna_version"))
	if schema != FAUNA_VERSION:
		return {"ok": false, "error": "fauna version mismatch: %d (expected %d)" % [schema, FAUNA_VERSION]}
	if legacy_ecology:
		return {"ok": false, "error": "fauna_version in a save without an ecology marker"}
	return {"ok": true, "legacy": false}


## Colony state gate.
##
## Version 3 must carry a `colony_state` object that ColonyState accepts as a
## whole. Versions 1 and 2 predate the field: migrating them adds a legal empty
## state in memory, and a colony object smuggled into an old file is treated as
## corruption instead of being half-adopted.
func _validate_colony_state(data: Dictionary, version: int) -> Dictionary:
	var has_state: bool = data.has("colony_state")
	# Introduced in v3; v4 keeps the same colony payload unchanged.
	if version < V3_VERSION:
		if has_state:
			return {"ok": false, "error": "version %d save must not carry a colony_state" % version}
		return {"ok": true, "colony": ColonyStateScript.new()}
	if not has_state:
		return {"ok": false, "error": "missing colony_state in a version %d save" % version}
	var raw: Variant = data.get("colony_state")
	if not (raw is Dictionary):
		return {"ok": false, "error": "colony_state is not an object"}
	var probe: Object = ColonyStateScript.new()
	if not bool(probe.call("deserialize", raw)):
		return {"ok": false, "error": "colony_state is invalid: " + str(probe.get("last_error"))}
	return {"ok": true, "colony": probe}


## Work settings gate.
##
## The field is optional within version 3: every save written before SDD-01 has
## no work settings, and the documented default for those files is "both jobs
## off for everybody". A present payload must decode as a whole, so a malformed
## one fails the load instead of silently becoming "everything off".
##
## Version 2 root saves may carry the PR #9 shape (a version 1 index payload);
## that is accepted here and converted by the controller, which knows the current
## scene's stable colonist ids. Saving is refused while the conversion is pending.
## A version 1 root save predates the field entirely, so a work_settings object
## smuggled into one is corruption, not a legacy file.
func _validate_work_settings(data: Dictionary, version: int) -> Dictionary:
	var has_field: bool = data.has("work_settings")
	if version == LEGACY_VERSION:
		if has_field:
			return {"ok": false, "error": "version 1 save must not carry work_settings"}
		return {"ok": true, "settings": WorkSettingsScript.new(), "absent": true}
	if not has_field:
		return {"ok": true, "settings": WorkSettingsScript.new(), "absent": true}
	var raw: Variant = data.get("work_settings")
	if raw is Dictionary and (raw as Dictionary).is_empty():
		# An explicitly empty object is still "no settings recorded", the same
		# way an empty exploration object means "nothing explored".
		return {"ok": true, "settings": WorkSettingsScript.new(), "absent": true}
	if not (raw is Dictionary):
		return {"ok": false, "error": "work_settings is not an object"}
	var probe: Object = WorkSettingsScript.new()
	if not bool(probe.call("deserialize", raw)):
		return {"ok": false, "error": "work_settings is invalid: " + str(probe.get("last_error"))}
	return {"ok": true, "settings": probe, "absent": false}


## v2 saves always carry a legal exploration object. A caller without fog data
## gets an empty version 2 payload, and a legacy version 1 payload is migrated
## through ExplorationState so the file never mixes versions.
func _normalize_exploration_for_save(exploration_data: Dictionary) -> Dictionary:
	if exploration_data.is_empty():
		return ExplorationScript.new().serialize()
	var probe: Object = ExplorationScript.new()
	if not bool(probe.call("deserialize", exploration_data)):
		return {}
	return probe.call("serialize")

func _serialize_modified() -> Array:
	return _serialize_chunk_records(_modified)


func _serialize_chunk_records(chunks: Dictionary) -> Array:
	var result: Array = []
	var keys: Array = chunks.keys()
	keys.sort()
	for key in keys:
		result.append(chunks[key].call("serialize_for_save"))
	return result
