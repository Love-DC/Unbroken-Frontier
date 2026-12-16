extends RefCounted

## Only the built-in list may address res://. Community files are plain data,
## never script paths, resources, scenes or PCKs. Discovery never activates them.
const ROOT := "user://mods"
const LIMIT := 65536
const MAX_ENABLED := 32


static func valid_id(id: String) -> bool:
	if id.length() > 48 or id.begins_with("uf.") or id.count(".") != 1:
		return false
	for part in id.split("."):
		if part.is_empty() or part[0] < "a" or part[0] > "z":
			return false
		for ch in part:
			if not ch in "abcdefghijklmnopqrstuvwxyz0123456789_":
				return false
	return true


static func available() -> Array[String]:
	var ids: Array[String] = []
	var dir := _folder()
	if dir != null:
		for file in dir.get_files():
			var id := file.trim_suffix(".json")
			if file != id and valid_id(id) and not dir.is_link(file):
				ids.append(id)
	ids.sort()
	return ids


static func _folder() -> DirAccess:
	var user := DirAccess.open("user://")
	var pack := OS.get_environment("UF_DATA_PACK")
	if not pack.is_empty():
		if user == null or pack.length() != 64 or not pack.is_valid_hex_number(false) \
				or user.is_link("uf_packs") or user.is_link("uf_packs/" + pack):
			return null
		return DirAccess.open("user://uf_packs/" + pack)
	if user == null or user.is_link("mods") or not user.dir_exists("mods"):
		return null
	return DirAccess.open(ROOT)


static func read(id: String, builtin: bool) -> Dictionary:
	var path := "res://mods/%s/manifest.json" % id
	if not builtin:
		var dir := _folder()
		if not valid_id(id) or dir == null or dir.is_link(id + ".json"):
			return {"error": "Unavailable data module: " + id}
		path = dir.get_current_dir().path_join(id + ".json")
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > LIMIT:
		return {"error": "Missing or oversized manifest: " + id}
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK:
		return {"error": "%s line %d: %s" % [id, json.get_error_line(), json.get_error_message()]}
	return {"data": json.data}
