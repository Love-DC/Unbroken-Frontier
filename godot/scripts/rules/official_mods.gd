extends RefCounted

## One resolver for bundled and user modules. A plan is pure data. Only the
## controller adopting a world may publish it to the live definition tables.
const Catalog := preload("res://scripts/rules/module_catalog.gd")
const Plants := preload("res://scripts/rules/plant_extension.gd")
const Recipes := preload("res://scripts/rules/recipe_extension.gd")
const Buildings := preload("res://scripts/rules/building_extension.gd")
const Fauna := preload("res://scripts/rules/fauna_extension.gd")
const Items := preload("res://scripts/world/item_types.gd")
const ItemDefinition := preload("res://scripts/rules/item_definition.gd")
const BuiltinItems := preload("res://scripts/rules/builtin_items.gd")
const Active := preload("res://scripts/rules/active_content.gd")
const ResidentView := preload("res://scripts/mods/fog_of_war.gd")
const FINITE_WORLD := "uf.finite_world"
const WOOD_BATCH := "uf.batch_wood_haul"
const INSTALLED := {
	"uf.fog_of_war": {"provider": "visibility", "version": 1},
	"uf.corruption": {"provider": "content", "version": 1},
	FINITE_WORLD: {"provider": "content", "version": 1},
	WOOD_BATCH: {"provider": "content", "version": 1},
}
const FIELDS := ["schema", "id", "version", "provider", "default_enabled",
	"requires", "plants", "recipes", "visibility", "work_time_factor", "animals", "buildings", "items"]


static func bind_world(rules: Dictionary, fog: Object, streamer: Object, radius: int) -> void:
	Active.swap(rules.get("content", {}))
	var sight: Dictionary = rules.get("visibility", {})
	# Without a sight rule show only resident chunks. Never expand the map
	# or record the entire transient projection as an observation.
	var projection: Object = ResidentView.new(streamer) if rules.ok and sight.is_empty() else null
	fog.bind_rule(sight, radius, projection)


static func release_world() -> void:
	Active.swap({})


static func resolve(selection: Dictionary = {}) -> Dictionary:
	var manifests := {}
	var ids := INSTALLED.keys()
	for id in selection:
		if not id is String or not selection[id] is bool:
			return _error("Expected module ID and boolean choice")
		if not INSTALLED.has(id):
			if not Catalog.valid_id(id):
				return _error("Invalid module ID: " + id)
			if selection[id]:
				ids.append(id)
	if ids.size() > Catalog.MAX_ENABLED + INSTALLED.size():
		return _error("Too many data modules")
	for id in ids:
		var result := Catalog.read(id, INSTALLED.has(id))
		if result.has("error"):
			return {"ok": false, "module_id": id, "error": result.error}
		manifests[id] = result.data
	return _resolve(manifests, selection)


static func _resolve(manifests: Dictionary, selection: Dictionary) -> Dictionary:
	if not Items.Builtin.error().is_empty():
		return _error(Items.Builtin.error())
	for id in INSTALLED:
		if not manifests.has(id):
			return _error("Missing official mod manifest: %s" % id)
	var enabled := {}
	var versions := {}
	var digests := {}
	var pending := []
	for id: String in manifests:
		var data: Variant = manifests[id]
		var error := _validate(id, data)
		if not error.is_empty():
			return _error("%s: %s" % [id, error])
		var choice: Variant = selection.get(id, data.default_enabled)
		if not choice is bool:
			return _error("Expected boolean choice for %s" % id)
		if not choice and not INSTALLED.has(id):
			continue # Disabled add-ons are not dependencies of a world.
		enabled[id] = choice
		versions[id] = int(data.version)
		if choice:
			pending.append(id)
			if not INSTALLED.has(id):
				digests[id] = JSON.stringify(data, "", true, true).sha256_text()

	# Deterministic topological order. Never silently enable a dependency.
	pending.sort()
	var order := []
	while not pending.is_empty():
		var ready := ""
		for id in pending:
			var dependencies: Dictionary = manifests[id].get("requires", {})
			var waiting := false
			for dep in dependencies:
				if not enabled.get(dep, false) or versions[dep] != dependencies[dep]:
					return _error("%s requires %s v%d" % [id, dep, dependencies[dep]])
				if not dep in order:
					waiting = true
			if not waiting:
				ready = id
				break
		if ready.is_empty():
			return _error("Dependency cycle: " + ", ".join(pending))
		order.append(ready)
		pending.erase(ready)

	var content := {"plants": [], "recipes": [], "work_time_factor": 1.0}
	var visibility := {}
	for id in order:
		var data: Dictionary = manifests[id]
		if data.provider == "visibility":
			if not visibility.is_empty():
				return _error("Choose one visibility provider: %s / %s" % [visibility.id, id])
			visibility = data.get("visibility", {"shape": "circle"}).duplicate()
			visibility.id = id
		content.plants.append_array(data.get("plants", []))
		content.work_time_factor *= data.get("work_time_factor", 1.0)
	if content.work_time_factor < 0.25 or content.work_time_factor > 4.0:
		return _error("Combined work_time_factor must be 0.25..4")
	var problem := Plants.validate(content.plants)
	if not problem.is_empty():
		return _error("%s: %s" % [", ".join(order), problem])
	# Resolve crop references across the entire selection but report file-local indices.
	var item_definitions := {}
	var item_packs := {}
	for id: String in order:
		for row: Dictionary in manifests[id].get("plants", []):
			if row.has("harvest"):
				var crop: String = row.harvest
				item_definitions[crop] = {"id": crop, "name": row.name.strip_edges(),
					"profile": ItemDefinition.nutrition_profile(row.get("nutrition")), "origin": "crop"}
				item_packs[crop] = id
	var selected_animals: Array = order.filter(func(id): return manifests[id].has("animals"))
	if not selected_animals.is_empty():
		var plan := Fauna.propose(selected_animals, manifests,
				{"ok": true, "enabled": enabled, "versions": versions, "digests": digests})
		if not plan.ok:
			var source: String = plan.get("source", "")
			var origin: String = plan.get("previous", "")
			return _error(("%s: " % source if not source.is_empty() else "")
					+ plan.error + (" (first: %s)" % origin if not origin.is_empty() else ""))
		content.fauna = plan.rows
	var item_sources := {}
	for animal: Dictionary in content.get("fauna", []):
		var drop: Dictionary = animal.get("drop", {})
		if drop.is_empty():
			continue
		var item_id: String = drop.item
		if Items.is_builtin(item_id) or item_definitions.has(item_id):
			return _error("Animal drop expects a new game.* item id")
		item_definitions[item_id] = {"id": item_id, "name": drop.name,
			"profile": ItemDefinition.nutrition_profile(drop.get("nutrition")), "origin": "animal_drop"}
		item_packs[item_id] = str(animal.pack_id)
		item_sources[item_id] = str(animal.pack_id) + ".json (animal drop)"
	for id in order:
		var rows: Array = manifests[id].get("items", [])
		for index in rows.size():
			var row: Variant = rows[index]
			var source := "%s.json items[%d]" % [id, index]
			var entry := ItemDefinition.parse(row)
			if entry.has("error"):
				return _error(source + " " + entry.error)
			var item_id: String = entry.id
			if not item_id.begins_with("game.") or not Catalog.valid_id(item_id) \
					or Items.is_builtin(item_id) or item_definitions.get(item_id, {}).get("origin") == "crop":
				return _error(source + " expects a new game.* item id")
			if item_definitions.has(item_id):
				return _error("%s duplicate item %s (first: %s)" % [source, item_id, item_sources[item_id]])
			entry.origin = "standalone"
			item_definitions[item_id] = entry
			item_packs[item_id] = id
			item_sources[item_id] = source
	if not item_definitions.is_empty():
		content.item_definitions = item_definitions
	var known_item_names := {}
	for item_id: String in item_definitions:
		known_item_names[item_id] = item_definitions[item_id].name
	var seen := {}
	for id in order:
		var rows: Array = manifests[id].get("recipes", [])
		var source := "%s.json: " % id
		problem = Recipes.validate(rows, known_item_names, seen, source)
		if not problem.is_empty():
			return _error(source + problem)
		content.recipes.append_array(rows)
	var variants := []
	# Only a declared variant may take these registered materials. Never
	# widen any base cabinet or infer a food intake policy from this field.
	var registered_materials := {}
	var built_in_materials := {}
	var construction_by_pack := {}
	var base: Dictionary = BuiltinItems.definitions()
	for item_id: String in base:
		# Raw cooking ingredients can have zero direct nutrition without being
		# construction material. The reserved food namespace keeps them out.
		if not item_id.begins_with("food.") and base[item_id].profile.is_empty():
			built_in_materials[item_id] = true
	for item_id: String in item_definitions:
		var entry: Dictionary = item_definitions[item_id]
		if not entry.profile.is_empty():
			continue
		# Preserve the narrower contents filter; only construction bills expand.
		if entry.origin != "crop":
			registered_materials[item_id] = entry.name
		var pack: String = item_packs[item_id]
		if not construction_by_pack.has(pack):
			construction_by_pack[pack] = {}
		construction_by_pack[pack][item_id] = true
	var building_claimed := seen.duplicate()
	for id in order:
		var rows: Array = manifests[id].get("buildings", [])
		if rows.is_empty():
			continue
		var allowed_bill: Dictionary = built_in_materials.merged(construction_by_pack.get(id, {}))
		for dep: String in manifests[id].get("requires", {}):
			allowed_bill.merge(construction_by_pack.get(dep, {}))
		problem = Buildings.validate(rows, building_claimed, id + ".json", registered_materials, allowed_bill)
		if not problem.is_empty():
			return _error(problem)
		variants.append_array(rows)
	if not variants.is_empty():
		content.buildings = variants
	return {"ok": true, "error": "", "enabled": enabled, "versions": versions,
		"order": order, "content": content, "visibility": visibility, "digests": digests}


static func _version(value: Variant) -> bool:
	return (value is int or value is float) and value >= 1 and value <= 2147483647 and value == floor(value)


static func _validate(id: String, data: Variant) -> String:
	if not data is Dictionary or not _version(data.get("schema")) or data.schema != 1:
		return "Expected manifest schema 1"
	for key in data:
		if not key in FIELDS:
			return "Unexpected field: %s" % key
	if not data.get("id") is String or data.id != id or not _version(data.get("version")):
		return "Check filename, id and positive integer version"
	if not data.get("default_enabled") is bool or not data.get("provider") is String:
		return "Missing boolean default_enabled or provider"
	if INSTALLED.has(id):
		if data.version != INSTALLED[id].version or data.provider != INSTALLED[id].provider \
				or (id in [FINITE_WORLD, WOOD_BATCH] and data.default_enabled):
			return "Unexpected official version or provider"
	elif data.default_enabled or not Catalog.valid_id(id):
		return "Community modules must be opt-in"
	if not data.get("requires", {}) is Dictionary:
		return "requires must map module IDs to versions"
	for dep in data.get("requires", {}):
		if not _version(data.requires[dep]):
			return "Invalid dependency version"
	if data.has("items") and data.provider != "content":
		return "Only content modules can declare items"
	for field in ["plants", "recipes", "buildings", "items"]:
		if not data.get(field, []) is Array:
			return "%s must be an array" % field
	var factor: Variant = data.get("work_time_factor", 1.0)
	if not (factor is float or factor is int) or not is_finite(factor) or factor < 0.25 or factor > 4:
		return "work_time_factor must be 0.25..4"
	if data.provider == "visibility":
		var rule: Variant = data.get("visibility", {"shape": "circle"} if INSTALLED.has(id) else null)
		if not rule is Dictionary or not rule.get("shape") in ["circle", "diamond", "square"]:
			return "Expected visibility.shape circle, diamond or square"
		for field in rule:
			if not field in ["radius", "shape"]:
				return "Unknown visibility field: %s" % field
		if rule.has("radius") and (not _version(rule.radius) or rule.radius > 32):
			return "visibility.radius must be an integer 1..32"
	elif data.provider != "content" or data.has("visibility"):
		return "Expected content or visibility provider"
	return ""


static func _error(message: String) -> Dictionary:
	return {"ok": false, "error": message}
