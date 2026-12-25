extends RefCounted

## Preserve the existing IDs and reject collisions rather than remapping on load.
## The first extended ID uses the wide ExplorationState codec; larger IDs
## are not part of this validated registration slice.
const FIRST_ID := 3
const LAST_ID := 16
const Catalog := preload("res://scripts/rules/module_catalog.gd")
const ItemDefinition := preload("res://scripts/rules/item_definition.gd")
const FIELDS := ["id", "name", "color", "weight", "max_biomass", "regrow_rate", "harvest", "nutrition"]


static func validate(entries: Array) -> String:
	var seen := {}
	for index in entries.size():
		var entry: Variant = entries[index]
		var label := "plants[%d]" % index
		if not entry is Dictionary:
			return label + " must be an object"
		for key in entry:
			if not key in FIELDS:
				return "%s unknown field: %s" % [label, key]
		var id: Variant = entry.get("id")
		if not _between(id, FIRST_ID, LAST_ID) or id != floor(id):
			return label + ".id must be an integer 3..16"
		if seen.has(int(id)):
			return "%s duplicates species id %d" % [label, id]
		seen[int(id)] = true
		if entry.has("harvest"):
			var crop: Variant = entry.harvest
			if not crop is String or not crop.begins_with("crop.") or not Catalog.valid_id(crop):
				return label + ".harvest must be a crop ID like crop.flax"
			if seen.has(crop):
				return label + ".harvest duplicates " + crop
			seen[crop] = true
		if entry.has("nutrition"):
			if not entry.has("harvest") or ItemDefinition.nutrition_profile(entry.nutrition).is_empty():
				return label + ".nutrition needs a harvest item and must be 1..100"
		var title: Variant = entry.get("name")
		if not title is String or title.strip_edges().is_empty() or title.length() > 48:
			return label + ".name must be 1..48 characters"
		var color: Variant = entry.get("color")
		if not color is String or color.length() != 7 or not color.begins_with("#") or not Color.html_is_valid(color):
			return label + ".color must be #RRGGBB"
		if not _between(entry.get("weight"), 0.01, 1.0):
			return label + ".weight must be 0.01..1"
		if not _between(entry.get("max_biomass", 24), 6.0, 100.0):
			return label + ".max_biomass must be 6..100"
		if not _between(entry.get("regrow_rate", 0.25), 0.01, 5.0):
			return label + ".regrow_rate must be 0.01..5"
	return ""


static func _between(value: Variant, low: float, high: float) -> bool:
	return (value is int or value is float) and value >= low and value <= high
