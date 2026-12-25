extends RefCounted

## Validate data-only community species against the world’s pinned packages.
const Catalog := preload("res://scripts/rules/module_catalog.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")
const Types := preload("res://scripts/world/fauna_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const ItemDefinition := preload("res://scripts/rules/item_definition.gd")
const TEMPLATE := "wild_herbivore"
const APPEARANCES := ["coat.ochre","coat.teal"]
const ROOT_KEYS := ["schema","id","version","provider","default_enabled","animals"]
const RECORD_KEYS := ["key","species_id","name","template","appearance"]
const OPTIONAL_RECORD_KEYS := ["drop", "mature_age_seconds"]

static func propose(selected: Array, installed: Dictionary, world_rules: Dictionary) -> Dictionary:
	if world_rules.get("ok") != true or not world_rules.get("enabled") is Dictionary \
			or not world_rules.get("versions") is Dictionary or not world_rules.get("digests") is Dictionary:
		return error("verified world pins required")
	var packs := []
	var seen_packs := {}
	for id in selected:
		if not id is String or not Catalog.valid_id(id) or id.begins_with("uf.") or seen_packs.has(id):
			return error("invalid selected animal pack")
		seen_packs[id] = true
		packs.append(id)
	packs.sort()
	var owners := {}
	var number_owners := {}
	var drop_owners := {}
	var rows: Array[Dictionary] = []
	for id in packs:
		if world_rules.enabled.get(id) != true:
			return error("animal pack is not enabled in world",id)
		if not installed.has(id):
			return error("missing animal pack",id)
		var manifest: Variant = installed[id]
		if not manifest is Dictionary or not _exact_keys(manifest,ROOT_KEYS):
			return error("unsupported animal pack field",id)
		if manifest.get("id") != id or not _int_between(manifest.get("schema"),1,1) \
				or manifest.get("provider") != "content" or not manifest.get("default_enabled") is bool or manifest.default_enabled:
			return error("invalid animal pack envelope",id)
		if not _int_between(manifest.get("version"),1,2147483647) \
				or not _int_between(world_rules.versions.get(id),1,2147483647) \
				or manifest.version != world_rules.versions[id]:
			return error("animal pack version mismatch",id)
		var digest := JSON.stringify(manifest,"",true,true).sha256_text()
		if world_rules.digests.get(id) != digest:
			return error("animal pack content digest mismatch",id)
		if not manifest.animals is Array or manifest.animals.is_empty():
			return error("animals must be a nonempty array",id)
		for i in manifest.animals.size():
			var row: Variant = manifest.animals[i]
			var location := "%s: animals[%d]" % [id,i]
			if not row is Dictionary:
				return error("unsupported animal record field",location)
			var keys: Array = RECORD_KEYS.duplicate()
			for optional_key: String in OPTIONAL_RECORD_KEYS:
				if row.has(optional_key):
					keys.append(optional_key)
			if not _exact_keys(row, keys):
				return error("unsupported animal record field",location)
			if not row.key is String or not Catalog.valid_id(row.key) or row.key.begins_with("uf."):
				return error("invalid canonical species key",location)
			if not row.name is String or row.name != row.name.strip_edges() \
					or row.name.is_empty() or row.name.length() > 48 or row.name != row.name.strip_escapes():
				return error("invalid display name",location)
			if not row.template is String or not row.appearance is String or row.template != TEMPLATE or row.appearance not in APPEARANCES:
				return error("not an approved built-in template or appearance",location)
			# Existing memory's representation bounds the proof; it is not a
			# promise to publish every representable species number.
			if not _int_between(row.species_id,1,Memory.FAUNA_SPECIES_MASK) or int(row.species_id) <= Types.MAX_SPECIES:
				return error("reserved or unrepresentable species id",location)
			var species := int(row.species_id)
			if owners.has(row.key):
				return error("duplicate species key",location,owners[row.key])
			if number_owners.has(species):
				return error("duplicate species id",location,number_owners[species])
			owners[row.key]=location
			number_owners[species]=location
			var registered := {"key": row.key, "species_id": species, "name": row.name,
				"template": row.template, "appearance": row.appearance, "pack_id": id,
				"pack_version": int(manifest.version), "pack_digest": digest}
			if row.has("mature_age_seconds"):
				if not _int_between(row.mature_age_seconds, 60, 600):
					return error("mature_age_seconds must be an integer from 60 to 600", location)
				registered["mature_age_seconds"] = int(row.mature_age_seconds)
			if row.has("drop"):
				var drop: Variant = row.drop
				if not drop is Dictionary or not _exact_keys(drop, ["item", "name", "count"]
						+ (["nutrition"] if drop.has("nutrition") else [])):
					return error("drop expects item, name, count and optional nutrition", location)
				if not drop.item is String or not drop.item.begins_with("game.") or not Catalog.valid_id(drop.item):
					return error("drop item must be a new game.* identifier", location)
				if drop_owners.has(drop.item):
					return error("duplicate drop item id", location, drop_owners[drop.item])
				if not drop.name is String or drop.name.strip_edges().is_empty() \
						or drop.name != drop.name.strip_edges() or drop.name.length() > 48 \
						or drop.name != drop.name.strip_escapes():
					return error("invalid drop display name", location)
				if not _int_between(drop.count, 1, Items.CARRY_CAPACITY):
					return error("invalid drop count", location)
				var normalized := {"item": drop.item, "name": drop.name, "count": int(drop.count)}
				if drop.has("nutrition"):
					var profile := ItemDefinition.nutrition_profile(drop.nutrition)
					if profile.is_empty():
						return error("drop nutrition must be 1..100", location)
					normalized["nutrition"] = profile.restore
				drop_owners[drop.item] = location
				registered["drop"] = normalized
			rows.append(registered)
	rows.sort_custom(func(a:Dictionary,b:Dictionary)->bool: return a.key<b.key)
	return {"ok":true,"rows":rows}

static func _exact_keys(value: Dictionary, allowed: Array) -> bool:
	if value.size()!=allowed.size():
		return false
	for key in value:
		if key not in allowed:
			return false
	return true

static func _int_between(value: Variant, lo: int, hi: int) -> bool:
	return (value is int or value is float) and value >= lo and value <= hi and value == floor(value)

static func error(message: String, source := "", previous := "") -> Dictionary:
	return {"ok":false,"error":message,"source":source,"previous":previous}
