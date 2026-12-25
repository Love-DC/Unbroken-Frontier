extends SceneTree

## Run in isolated user:// data. To verify an independent process, first use
## -- --fixture-id=FRESH_ID and then -- --fixture-id=FRESH_ID --verify-only.
const Saves := preload("res://scripts/world/world_save.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const FOG := "uf.fog_of_war"
const C := "uf.corruption"
const LOG := "wood.log"

var checks := 0
var failures := 0
var prefix := ""


class TamperingSave:
	extends WorldSave

	func _init(slot_name: String) -> void:
		super(slot_name)

	func _verify_written(path: String, chunks: int, buildings: int, settings: Dictionary,
			history: Dictionary, version: int, mods: Dictionary) -> Dictionary:
		# A valid but different rule must still fail read-back before rename.
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		data.official_mods.enabled["uf.fog_of_war"] = true
		data.official_mods.versions["uf.fog_of_war"] = 1
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			return {"ok": false, "error": "test could not inject a temp-file fault"}
		f.store_string(JSON.stringify(data))
		f.close()
		return super(path, chunks, buildings, settings, history, version, mods)


func _initialize() -> void:
	var verify_only := false
	var fixture_id := "%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	for arg in OS.get_cmdline_user_args():
		if arg == "--verify-only":
			verify_only = true
		elif arg.begins_with("--fixture-id="):
			fixture_id = arg.trim_prefix("--fixture-id=")
	if fixture_id.is_empty() or not ("t_" + fixture_id).is_valid_identifier():
		printerr("Invalid fixture identifier")
		quit(1)
		return
	prefix = "mod_save_test_" + fixture_id + "_"
	if not verify_only:
		_seed_worlds()
	_read_worlds()
	if not verify_only:
		_test_legacy()
		_test_refusals()
	print("Official MOD world disk: %d/%d passed" % [checks - failures, checks])
	quit(1 if failures else 0)


func _seed_worlds() -> void:
	var slot_a := Saves.new(prefix + "off")
	var selected := slot_a.configure_new_world_mods({FOG: false})
	_check(selected.get("ok") == true, "freeze an explicit off choice")
	if selected.get("ok") == true:
		selected.payload.enabled[FOG] = true
	_check(slot_a.get_official_mod_rules().get("enabled", {}) == {FOG: false, C: true},
		"configure result cannot mutate the session")
	var chunk: Object = Generator.generate(Vector2i(-3, 4))
	_check(chunk.add_ground_items(Vector2i(1, 1), LOG, 3).get("ok") == true, "seed ground items")
	var colony := Colony.new()
	_check(colony.add_cargo("worker", LOG, 4).get("ok") == true, "seed colony cargo")
	_check(slot_a.save_world(Vector2i(-3, 4), 12.5, {}, [chunk], {}, colony),
		"write off world with ground items/cargo, " + slot_a.last_save_error())
	var slot_b := Saves.new(prefix + "on")
	_check(slot_b.configure_new_world_mods({FOG: true}).get("ok") == true, "freeze on")
	_check(slot_b.save_world(Vector2i.ZERO, 3.0, {}), "write on world as v5")
	var implicit := Saves.new(prefix + "implicit")
	_check(implicit.save_world(Vector2i.ZERO, 2.0, {}), "write implicit v4")
	var raw := _read(implicit)
	_check(raw.get("version") == 4.0 and not raw.has("official_mods"), "legacy writer shape stays v4")
	_check(slot_a.configure_new_world_mods({FOG: true}).get("ok") == false,
		"cannot reconfigure active world")


func _read_worlds() -> void:
	var a := Saves.new(prefix + "off")
	var b := Saves.new(prefix + "on")
	var a_data := a.load_world()
	var b_data := b.load_world()
	_check(a_data.get("ok") == true and a_data.get("version") == 5.0
		and a.get_official_mod_rules().get("enabled", {}) == {FOG: false, C: true},
		"slot A reads disabled v5")
	_check(b_data.get("ok") == true and b_data.get("version") == 5.0
		and b.get_official_mod_rules().get("enabled", {}) == {FOG: true, C: true}
		and _read(b).get("official_mods", {}).get("versions") == {FOG: 1.0, C: 1.0},
		"slot B independently reads enabled v5 with version pin")
	if a_data.get("ok") != true or b_data.get("ok") != true:
		return
	_check(a_data.colony_state.carried_count("worker") == 4, "restored cargo in v5")
	var chunk: Object = a.load_modified_chunk("-3,4")
	_check(chunk != null and chunk.get_ground_item_count(Vector2i(1, 1), LOG) == 3,
		"restored ground item stack in v5")
	_check(a.configure_new_world_mods({FOG: true}).get("ok") == false,
		"loaded slot refuses a selection change")
	a_data.official_mod_rules.enabled[FOG] = true
	_check(a.get_official_mod_rules().enabled == {FOG: false, C: true}, "load result is detached")
	_check(a.save_world(Vector2i(-3, 4), 12.5, {}, [], {}, a_data.colony_state),
		"loaded slot writes without a new choice")
	_check(_read(a).get("version") == 5.0
		and _read(a).get("official_mods", {}).get("enabled") == {FOG: false, C: true},
		"resave does not downgrade or change a choice")
	_check(b.save_world(Vector2i.ZERO, 3.0, {}, [], {}, b_data.colony_state)
		and _read(b).get("official_mods", {}).get("versions") == {FOG: 1.0, C: 1.0},
		"resaving a loaded enabled world preserves its version pin")


func _test_legacy() -> void:
	var v4 := _read(Saves.new(prefix + "implicit"))
	for version in [1, 2, 3, 4]:
		var old: Dictionary = v4.duplicate(true)
		old.version = version
		if version < 4:
			for field in ["item_version", "tree_version", "plant_history_archive_version",
					"plant_history_archive_manifest"]:
				old.erase(field)
		if version < 3:
			for field in ["ecology_version", "ecology_generator_version", "fauna_version", "colony_state"]:
				old.erase(field)
		if version == 1:
			for field in ["surface_resource_generator_version", "exploration", "work_settings"]:
				old.erase(field)
		var s := Saves.new(prefix + "legacy_" + str(version))
		_check(_write_fixture(s, old), "write legacy fixture %d" % version)
		var loaded := s.load_world()
		_check(loaded.get("ok") == true and s.get_official_mod_rules().get("enabled") == {FOG: true, C: true},
			"legacy %d retains historical fog: %s" % [version, str(loaded.get("error", ""))])
		if loaded.get("ok") == true:
			_check(s.save_world(Vector2i.ZERO, 2.0, {}) and _read(s).get("version") == 4.0
				and not _read(s).has("official_mods"), "legacy resave remains implicit")


func _test_refusals() -> void:
	print("[EXPECTED_FAILURE_INJECTION] incompatible root and MOD data, and invalid temp read-back")
	var a := Saves.new(prefix + "off")
	var bytes := FileAccess.get_sha256(a.save_path())
	_check(a.configure_new_world_mods({FOG: true}).get("ok") == false, "occupied slot requires intent")
	_check(not a.save_world(Vector2i.ZERO, 0.0, {})
		and bytes == FileAccess.get_sha256(a.save_path()), "unbound writer cannot downgrade v5")
	var fresh := Saves.new(prefix + "collision")
	_check(fresh.configure_new_world_mods({FOG: false}).get("ok") == true, "configure empty slot")
	var occupier := Saves.new(fresh.slot)
	_check(occupier.save_world(Vector2i.ZERO, 1.0, {}), "occupy slot before first configured save")
	var occupied_hash := FileAccess.get_sha256(occupier.save_path())
	_check(not fresh.save_world(Vector2i.ZERO, 0.0, {})
		and occupied_hash == FileAccess.get_sha256(occupier.save_path()), "configured world protects an occupied slot")

	var valid := _read(Saves.new(prefix + "on"))
	var broken_colony := valid.duplicate(true)
	broken_colony.colony_state.cargo = []
	var bad_cargo := Saves.new(prefix + "bad_cargo")
	_check(_write_fixture(bad_cargo, broken_colony) and bad_cargo.load_world().get("ok") == false,
		"v5 still validates colony cargo")
	for field in ["official_mods", "item_version", "surface_resource_generator_version", "ecology_generator_version"]:
		var bad := Saves.new(prefix + "missing_" + field)
		var data := valid.duplicate(true)
		data.erase(field)
		_check(_write_fixture(bad, data), "write fixture missing " + field)
		_check(bad.load_world().get("ok") == false, "v5 rejects missing " + field)
		var hash := FileAccess.get_sha256(bad.save_path())
		_check(not bad.save_world(Vector2i.ZERO, 0.0, {})
			and hash == FileAccess.get_sha256(bad.save_path()), "failed load protects " + field)
		_check(not Saves.new(bad.slot).save_world(Vector2i.ZERO, 0.0, {})
			and hash == FileAccess.get_sha256(bad.save_path()), "unbound probe protects " + field)
	var incompatible := Saves.new(prefix + "incompatible")
	var wrong_pin := valid.duplicate(true)
	wrong_pin.official_mods.versions[FOG] = 2
	_check(_write_fixture(incompatible, wrong_pin), "write unsupported pin")
	_check(incompatible.load_world().get("ok") == false, "wrong pin fails on v5")
	wrong_pin.version = 4
	_check(_write_fixture(incompatible, wrong_pin), "write v4 with illegal snapshot")
	_check(incompatible.load_world().get("ok") == false, "v4 cannot carry snapshot")

	var attack := TamperingSave.new(prefix + "off")
	var old := attack.load_world()
	_check(old.get("ok") == true, "load old file before temp write fault")
	if old.get("ok") == true:
		_check(not attack.save_world(Vector2i.ZERO, 12.5, {}, [], {}, old.colony_state)
			and attack.last_save_error().contains("changed on disk"),
			"verification rejects a valid but different policy")
		_check(bytes == FileAccess.get_sha256(a.save_path())
			and not FileAccess.file_exists(a.save_path() + ".tmp"), "previous file retained; temp removed")
		_check(a.load_world().get("ok") == true and a.get_official_mod_rules().enabled == {FOG: false, C: true},
			"previous world and its archive still readable")


func _read(s: WorldSave) -> Dictionary:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(s.save_path()))
	return data if data is Dictionary else {}


func _write_fixture(s: WorldSave, root: Dictionary) -> bool:
	if DirAccess.make_dir_recursive_absolute(s.slot_dir()) != OK:
		return false
	var file := FileAccess.open(s.save_path(), FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(root))
	var wrote := file.get_error()
	file.close()
	return wrote == OK


func _check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(label)
