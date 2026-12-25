extends SceneTree

const Saves := preload("res://scripts/world/world_save.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const Codec := preload("res://scripts/rules/official_mod_save.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")
const ID := "uf.corruption"
const FOG := "uf.fog_of_war"
const PACK := "fixture.workrate"
var fails := 0
var total := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, name: String) -> void:
	total += 1
	if not ok:
		fails += 1
	print("PASS " if ok else "FAIL ", name)

func run() -> void:
	var home := OS.get_environment("XDG_DATA_HOME").simplify_path()
	if not home.get_file().begins_with("uf-community-pin-") or not ProjectSettings.globalize_path("user://").begins_with(home + "/"):
		quit(2)
		return
	var slot := Saves.new("fixture_community_pin")
	var next := Saves.new("fixture_corruption_off")
	if "--write-off" in OS.get_cmdline_user_args():
		if next.has_save_file():
			quit(2)
			return
		var rules := next.configure_new_world_mods({ID:false,FOG:false,PACK:true})
		check(rules.get("ok",false) and rules.get("payload",{}).get("version") == 4, "new v5 writer uses explicit content envelope")
		check(next.save_world(Vector2i.ZERO, 12.5, {}, [], {}, Colony.new()), "new OFF v5 written")
	else:
		var legacy_sha := FileAccess.get_sha256(slot.save_path())
		var next_sha := FileAccess.get_sha256(next.save_path())
		var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(slot.save_path()))
		var raw_next: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(next.save_path()))
		var old := slot.load_world()
		var newer := next.load_world()
		check(old.get("ok",false), "old v5 loads through real WorldSave")
		check(newer.get("ok",false), "new OFF v5 loads through real WorldSave")
		if old.get("ok",false) and newer.get("ok",false):
			var a: Dictionary = old.official_mod_rules
			var b: Dictionary = newer.official_mod_rules
			check(raw.version == 5 and raw.official_mods.version == 2 and not raw.official_mods.enabled.has(ID) and a.enabled.get(ID) == true and a.enabled.get(FOG) == false, "old snapshot defaults historical corruption ON while fog stays OFF")
			check(a.digests == raw.official_mods.digests and a.payload.versions[PACK] == raw.official_mods.versions[PACK] and b.digests == a.digests, "both saves preserve creator fingerprints and old version pins")
			check(raw_next.version == 5 and raw_next.official_mods.version == 4 and b.enabled.get(ID) == false and b.enabled.get(FOG) == false and not b.payload.versions.has(ID), "new OFF retained explicitly, no OFF version pin")
			var bad := raw_next.duplicate(true)
			bad.official_mods.enabled.erase(ID)
			check(not Codec.from_world(bad).get("ok",false), "new envelope rejects missing choice")
			var coord := Vector2i(8,9)
			var actual: Object = next.call("_generate_target_chunk", coord,b)
			var clean: Object = Generator.generate(coord, 20261130, {}, false)
			check(actual.serialize() == clean.serialize(), "target-save reconstruction chooses clean policy")
		check(not legacy_sha.is_empty() and not next_sha.is_empty() and legacy_sha == FileAccess.get_sha256(slot.save_path()) and next_sha == FileAccess.get_sha256(next.save_path()), "neither load rewrites original save bytes")
	print("CORRUPTION_DISK_COMPAT ", total-fails, "/",total)
	quit(1 if fails else 0)
