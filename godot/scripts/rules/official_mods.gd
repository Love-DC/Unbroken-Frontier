extends RefCounted

## Resolve once at world setup. Only a built-in ID can select a file or provider.
## The caller must check ok before passing enabled to the runtime.
const INSTALLED := {
	"uf.fog_of_war": {"provider": "visibility", "version": 1},
}


static func resolve(selection: Dictionary = {}) -> Dictionary:
	var manifests := {}
	for id in INSTALLED:
		var path := "res://mods/%s/manifest.json" % id
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			return _error("Missing official mod manifest: %s" % id)
		var json := JSON.new()
		if json.parse(file.get_as_text()) != OK:
			return _error("Invalid official mod JSON: %s" % id)
		manifests[id] = json.data
	return _resolve(manifests, selection)


static func _resolve(manifests: Dictionary, selection: Dictionary) -> Dictionary:
	for id in selection:
		if not id is String or not INSTALLED.has(id):
			return _error("Unknown official mod: %s" % [id])
		if not selection[id] is bool:
			return _error("Expected boolean choice for %s" % id)

	var enabled := {}
	var versions := {}
	var providers := {}
	for id in INSTALLED:
		var data: Variant = manifests.get(id)
		if not data is Dictionary or data.size() != 5 or not _matches(data.get("schema"), 1):
			return _error("Unsupported manifest schema for %s" % id)
		var spec: Dictionary = INSTALLED[id]
		if not data.get("id") is String or data.id != id:
			return _error("Manifest ID mismatch for %s" % id)
		if not _matches(data.get("version"), spec.version):
			return _error("Unsupported version for %s" % id)
		if not data.get("provider") is String or data.provider != spec.provider:
			return _error("Unexpected provider for %s" % id)
		if not data.get("default_enabled") is bool:
			return _error("Invalid default for %s" % id)
		enabled[id] = selection.get(id, data.default_enabled)
		versions[id] = spec.version
		if enabled[id]:
			if providers.has(data.provider):
				return _error("Conflicting provider: %s" % data.provider)
			providers[data.provider] = id
	return {"ok": true, "error": "", "enabled": enabled, "versions": versions}


static func _matches(value: Variant, expected: int) -> bool:
	# JSON numbers arrive as floats. Don't coerce strings or truncate fractions.
	return (value is int or value is float) and value == expected


static func _error(message: String) -> Dictionary:
	return {"ok": false, "error": message}
