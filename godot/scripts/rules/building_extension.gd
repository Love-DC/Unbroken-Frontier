extends RefCounted

## A deliberately narrow data-only variant: existing wood storage geometry,
## construction bill and simulation, with an explicit local stock filter.
const Catalog := preload("res://scripts/rules/module_catalog.gd")
const TEMPLATE := "wood_storage"
const ITEMS := ["wood.log", "wood.plank"]
const MAX_ACCEPTED := 2
const FIELDS := ["id", "name", "template", "accepts"]

static func validate(rows: Array, claimed: Dictionary, source: String,
		registered_materials: Dictionary = {}) -> String:
	for index in rows.size():
		var row: Variant = rows[index]
		var here := "%s: buildings[%d]" % [source, index]
		if not row is Dictionary or row.size() != FIELDS.size():
			return here + " must specify id, name, template and accepts only"
		for field in row:
			if field not in FIELDS:
				return here + " unexpected field: " + str(field)
		if not row.id is String or not Catalog.valid_id(row.id) or row.id.begins_with("uf."):
			return here + ".id must be a namespaced building ID"
		if claimed.has(row.id):
			return here + " duplicates building " + row.id + " (first: " + claimed[row.id] + ")"
		if not row.name is String or row.name != row.name.strip_edges() or row.name.is_empty() \
				or row.name.length() > 18 or row.name != row.name.strip_escapes():
			return here + ".name must be 1..18 visible characters"
		if row.template != TEMPLATE:
			return here + ".template must be wood_storage"
		if not row.accepts is Array or row.accepts.is_empty() or row.accepts.size() > MAX_ACCEPTED:
			return here + ".accepts must list one or two allowed materials"
		var items := {}
		for item in row.accepts:
			if not item is String or (item not in ITEMS and not registered_materials.has(item)) or items.has(item):
				return here + ".accepts contains unknown or duplicate items"
			items[item] = true
		claimed[row.id] = here
	return ""
