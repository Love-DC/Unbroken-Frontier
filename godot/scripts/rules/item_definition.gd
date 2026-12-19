extends RefCounted

## Shared explicit-item row schema, independent of source and registration scope.
## The caller owns ID namespaces, collision policy and table publication.
static func parse(row: Variant) -> Dictionary:
	if not row is Dictionary or not row.has_all(["id", "name"]) \
			or row.size() != 2 + int(row.has("nutrition")):
		return {"error": "expects id, name and optional nutrition"}
	if not row.id is String or row.id.is_empty():
		return {"error": "expects an item id"}
	if not row.name is String or row.name.is_empty() or row.name != row.name.strip_edges() \
			or row.name.length() > 48 or row.name != row.name.strip_escapes() \
			or "\u2028" in row.name or "\u2029" in row.name:
		return {"error": "expects a single-line display name (1..48 characters)"}
	var profile := {}
	if row.has("nutrition"):
		profile = nutrition_profile(row.nutrition)
		if profile.is_empty():
			return {"error": "nutrition must be 1..100"}
	return {"id": row.id, "name": row.name, "profile": profile}


## A normalized food profile, or an empty dictionary for invalid nutrition.
static func nutrition_profile(value: Variant) -> Dictionary:
	if not (value is int or value is float) or not is_finite(value) \
			or value < 1.0 or value > 100.0:
		return {}
	return {"restore": float(value)}
