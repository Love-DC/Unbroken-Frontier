extends RefCounted

const Definition := preload("res://scripts/rules/item_definition.gd")
const PATH := "res://data/builtin_items.json"

static var _catalog: Dictionary = _read()


static func error() -> String:
	return _catalog.get("error", "")


static func definitions() -> Dictionary:
	return _catalog.get("items", {})


static func parse_json(text: String) -> Dictionary:
	var data: Variant = JSON.parse_string(text)
	if not data is Dictionary or data.size() != 1 or not data.get("items") is Array \
			or data.items.is_empty():
		return {"error": "expects one nonempty items array"}
	var items := {}
	for index in data.items.size():
		var entry := Definition.parse(data.items[index])
		if entry.has("error"):
			return {"error": "items[%d]: %s" % [index, entry.error]}
		if items.has(entry.id):
			return {"error": "duplicate item " + entry.id}
		items[entry.id] = entry
	return {"items": items}


static func _read() -> Dictionary:
	var file := FileAccess.open(PATH, FileAccess.READ)
	var result: Dictionary = {"error": "could not open bundled item definitions"}
	if file != null:
		result = parse_json(file.get_as_text())
	if result.has("error"):
		result.error = "%s: %s" % [PATH, result.error]
		push_error(result.error)
	return result
