extends RefCounted

## A world's rules are a snapshot, not a reference to the next game's defaults.
## Check ok before using enabled (runtime) or payload (world.json[FIELD]).
const Mods := preload("res://scripts/rules/official_mods.gd")
const FIELD := "official_mods"
const VERSION := 1
const CONTENT_VERSION := 2
const MOD_WORLD_VERSION := 5
const LEGACY := {
	"version": 1,
	"enabled": {"uf.fog_of_war": true},
	"versions": {"uf.fog_of_war": 1},
}


static func for_new_world(selection: Variant = {}) -> Dictionary:
	if not selection is Dictionary:
		return _error("Expected a dictionary of official mod choices")
	var resolved := Mods.resolve(selection)
	if not resolved.ok:
		return resolved
	var pins := {}
	for id in resolved.enabled:
		if resolved.enabled[id]:
			pins[id] = resolved.versions[id]
	var payload := {"version": VERSION, "enabled": resolved.enabled.duplicate(), "versions": pins}
	if not resolved.digests.is_empty():
		payload.version = CONTENT_VERSION
		payload.digests = resolved.digests.duplicate()
	resolved.payload = payload
	return resolved


## WorldSave still validates the full root. Legacy formats cannot carry
## rules; v5 must carry them so an old binary cannot silently ignore choices.
static func from_world(world: Dictionary) -> Dictionary:
	var root_version: Variant = world.get("version")
	if not (root_version is int or root_version is float) \
			or root_version < 1 or root_version > MOD_WORLD_VERSION or root_version != floor(root_version):
		return _error("Unsupported world version for official mods")
	var is_mod_world: bool = root_version == MOD_WORLD_VERSION
	if is_mod_world and not world.has(FIELD):
		return _error("MOD world is missing its official_mods snapshot")
	if not is_mod_world and world.has(FIELD):
		return _error("Legacy world must not carry an official_mods snapshot")
	var saved: Variant = world.get(FIELD) if is_mod_world else LEGACY
	if not saved is Dictionary:
		return _error("Invalid official mod snapshot")
	var has_content := _matches(saved.get("version"), CONTENT_VERSION)
	if has_content:
		if saved.size() != 4 or not saved.get("digests") is Dictionary:
			return _error("Missing module content digests")
	elif saved.size() != 3 or not _matches(saved.get("version"), VERSION):
		return _error("Invalid or unsupported official mod snapshot")
	var choices: Variant = saved.get("enabled")
	var pins: Variant = saved.get("versions")
	if not choices is Dictionary or not pins is Dictionary:
		return _error("Missing or invalid official mod choices or versions")
	if not choices.has("uf.fog_of_war"):
		return _error("Missing uf.fog_of_war choice in v1 snapshot")

	# Newly installed mods must not adopt their new-game defaults on reload.
	var selection: Dictionary = choices.duplicate()
	for id in Mods.INSTALLED:
		if not selection.has(id):
			selection[id] = false
	var result := for_new_world(selection)
	if not result.ok:
		var pin: Variant = pins.get(result.get("module_id", ""))
		if Mods._version(pin):
			result.error += " (save requires v%d)" % pin
		return result
	if result.payload.version != saved.version or result.enabled != choices:
		return _error("Module choices do not match the snapshot format")
	var expected: Dictionary = result.payload.versions
	for id in pins:
		if not id is String or not expected.has(id):
			return _error("Unexpected version pin for official mod: %s" % [id])
	for id in expected:
		if not _matches(pins.get(id), expected[id]):
			return _error("Version mismatch for %s (save %s, installed %d)" % [id, pins.get(id), expected[id]])
	if has_content and result.digests != saved.digests:
		for id in result.digests:
			if result.digests[id] != saved.digests.get(id):
				return _error("Content changed. Restore the original %s.json" % id)
		return _error("Unexpected module digest")
	return result


static func _matches(value: Variant, expected: int) -> bool:
	return (value is int or value is float) and value == expected


static func _error(message: String) -> Dictionary:
	return {"ok": false, "error": message}
