extends RefCounted

## A workshop has one carried input and one ground output per work cycle.
## Validate the combined set before any recipe or building becomes available.
const Catalog := preload("res://scripts/rules/module_catalog.gd")
const Items := preload("res://scripts/world/item_types.gd")
const FIELDS := ["id", "name", "input", "output", "seconds"]


static func validate(entries: Array, crops: Dictionary = {}, seen: Dictionary = {}, source: String = "") -> String:
	# Serialized input is bounded at the catalog boundary, not by a slot count.
	for index in entries.size():
		var row: Variant = entries[index]
		if not row is Dictionary or not row.has_all(FIELDS) \
				or row.size() != FIELDS.size() + int(row.has("station")):
			return "recipes[%d] expects id, name, input, output, seconds and optional station" % index
		if row.has("station") and (not row.station is String or row.station != "wood_cookstove"):
			return "recipes[%d].station must be wood_cookstove when present" % index
		if not row.id is String or not Catalog.valid_id(row.id):
			return "recipes[%d].id must be a namespaced identifier like reed.press (lowercase, digits, underscore)" % index
		if seen.has(row.id):
			return "recipes[%d] duplicate workshop %s, first declared at %s" % [index, row.id, seen[row.id]]
		seen[row.id] = "%srecipes[%d]" % [source, index]
		if not row.name is String or row.name.strip_edges().is_empty() or row.name.length() > 12:
			return "%s.name must be 1..12 characters" % row.id
		for ch in row.name:
			if ch < " " or ch in ["\u007f", "\u2028", "\u2029"]:
				return "%s.name must fit a single line" % row.id
		for field in ["input", "output"]:
			var stack: Variant = row[field]
			if not stack is Dictionary or stack.size() != 1:
				return "%s.%s expects exactly one registered item" % [row.id, field]
			var item: Variant = stack.keys()[0]
			if not item is String or not (Items.is_builtin(item) or crops.has(item)):
				return "%s.%s unknown item %s in this selection" % [row.id, field, item]
			var count: Variant = stack.values()[0]
			if not (count is int or count is float) or not is_finite(count) \
					or count < 1 or count > Items.CARRY_CAPACITY or count != floor(count):
				return "%s.%s expects a count of 1..%d" % [row.id, field, Items.CARRY_CAPACITY]
		if row.input.keys()[0] == row.output.keys()[0]:
			return "%s input and output must differ" % row.id
		var seconds: Variant = row.seconds
		if not (seconds is int or seconds is float) or not is_finite(seconds) \
				or seconds < 0.1 or seconds > 3600.0:
			return "%s.seconds must be 0.1..3600" % row.id
	return ""
