extends RefCounted

## The colony registry owns these structures. Never use a painted object,
## a remembered tile, or visibility as proof of identity.
static func registered_at(ledger: Object, id: String, tile: Vector2i) -> bool:
	return ledger != null and not id.is_empty() and ledger.has_building(id) \
		and ledger.building_origin(id) == tile and ledger.building_at_tile(tile).get("id", "") == id


static func manageable(ledger: Object, id: String, tile: Vector2i) -> bool:
	return registered_at(ledger, id, tile) and ledger.is_production_building(id) and ledger.is_complete(id)


## Revalidate a menu without freezing the simulation while it is open.
## Progress may advance, but a different recipe, batch count or policy needs a new click.
static func snapshot(ledger: Object, id: String) -> Dictionary:
	return {"id": id, "recipe": ledger.production_recipe_of(id), "left": ledger.production_remaining(id),
		"enabled": ledger.production_enabled(id), "meal": ledger.meal_reserve(id),
		"reserve": ledger.has_output_reserve(id)}
