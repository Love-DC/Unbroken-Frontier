extends SceneTree

## Verify on-disk community MOD version and content pins in separate processes.
## Linux: export XDG_DATA_HOME="$(mktemp -d /tmp/uf-community-pin-XXXXXX)"
## Run this script first with -- --pin-write and again with -- --pin-verify.
const Saves := preload("res://scripts/world/world_save.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const Active := preload("res://scripts/rules/active_content.gd")
const MOD := "fixture.workrate"
const SLOT := "fixture_community_pin"
const MANIFEST := "user://mods/" + MOD + ".json"
const V1 := {"schema": 1, "id": MOD, "version": 1, "provider": "content",
	"default_enabled": false, "work_time_factor": 0.75}

var _checks := 0
var _failed := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var data_root := OS.get_environment("XDG_DATA_HOME").simplify_path().trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").simplify_path().trim_suffix("/")
	var project := ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/")
	if not data_root.is_absolute_path() or not data_root.get_file().begins_with("uf-community-pin-") \
			or not actual.begins_with(data_root + "/") or actual.begins_with(project + "/") \
			or args.size() != 1 or args[0] not in ["--pin-write", "--pin-verify"]:
		printerr("[COMMUNITY_PIN] Requires an isolated uf-community-pin-* XDG_DATA_HOME and one phase.")
		quit(2)
		return

	var session := Saves.new(SLOT)
	if args[0] == "--pin-write":
		_write(session)
	else:
		_verify(session)
	print("[COMMUNITY_PIN_RESULT] phase=%s passed=%d/%d" % [args[0], _checks - _failed, _checks])
	quit(0 if _failed == 0 else 1)


func _write(session: WorldSave) -> void:
	if not _check(not session.has_save_file() and not FileAccess.file_exists(MANIFEST),
			"fresh fixture; never overwrite a save or manifest"):
		return
	if not _check(DirAccess.make_dir_recursive_absolute("user://mods") == OK
			and _put_manifest(V1), "write actual v1 community manifest"):
		return
	var rules := session.configure_new_world_mods({MOD: true})
	if not _check(rules.ok and rules.payload.versions.get(MOD) == 1
			and not str(rules.payload.digests.get(MOD, "")).is_empty(), "pin installed v1 and content digest"):
		return
	var previous := Active.swap(rules.content)
	var colony := Colony.new()
	var store := colony.place_building("wood_storage", Vector2i(2, 2))
	if _check(store.ok and colony.add_storage(store.id, "wood.log", 3).ok, "seed real warehouse ledger"):
		_check(session.save_world(Vector2i.ZERO, 12.5, {}, [], {}, colony), "save pinned world to disk")
	Active.swap(previous)


func _verify(session: WorldSave) -> void:
	if not _check(session.has_save_file() and FileAccess.file_exists(MANIFEST), "new process sees fixture"):
		return
	var original := FileAccess.get_file_as_string(MANIFEST)
	if not _check(JSON.parse_string(original) == JSON.parse_string(JSON.stringify(V1)), "installed file is the expected untouched v1 fixture"):
		return
	var saved_sha := FileAccess.get_sha256(session.save_path())
	if not _check(not saved_sha.is_empty() and _loads_original(), "v1 reloads original clock, rules and stock"):
		return
	var upgraded := V1.merged({"version": 2}, true)
	if _check(_put_manifest(upgraded), "replace installed file with same-id v2"):
		var wrong_version := Saves.new(SLOT).load_world()
		var explanation := str(wrong_version.get("error", ""))
		_check(not wrong_version.ok and "Version mismatch" in explanation and MOD in explanation
			and "save 1" in explanation and "installed 2" in explanation,
			"reject v2; name package, saved version and installed version: " + explanation)
		_check(FileAccess.get_sha256(session.save_path()) == saved_sha, "rejected upgrade leaves save byte-identical")
	var changed := V1.merged({"work_time_factor": 1.25}, true)
	if _check(_put_manifest(changed), "replace installed file with altered v1 content"):
		var wrong_content := Saves.new(SLOT).load_world()
		var explanation := str(wrong_content.get("error", ""))
		_check(not wrong_content.ok and "Content changed" in explanation and MOD + ".json" in explanation,
			"reject same-version content changes and name original file: " + explanation)
		_check(FileAccess.get_sha256(session.save_path()) == saved_sha, "rejected content leaves save byte-identical")
	if _check(_put_raw(original), "restore byte-exact original v1 manifest"):
		_check(_loads_original(), "original manifest restores clock, rules and all warehouse stock")
		_check(FileAccess.get_sha256(session.save_path()) == saved_sha, "restoration never rewrites the original save")


func _loads_original() -> bool:
	var world := Saves.new(SLOT).load_world()
	if not world.ok:
		return false
	return is_equal_approx(float(world.world_time), 12.5) \
		and is_equal_approx(float(world.official_mod_rules.content.work_time_factor), 0.75) \
		and world.colony_state.storage_total_all("wood.log") == 3


func _put_manifest(manifest: Dictionary) -> bool:
	return _put_raw(JSON.stringify(manifest))


func _put_raw(content: String) -> bool:
	var file := FileAccess.open(MANIFEST, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(content)
	file.close()
	return true


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failed += 1
	print("[PASS] " if ok else "[FAIL] ", label)
	return ok

