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


## A trip leases one workshop and optionally one ground source. Neither the
## route nor the worker owns the remaining count or credited work.
static func accepts(ledger: Object, scheduler: Object, trip: Dictionary, worker: String, site: String) -> bool:
	var key := "produce:" + site
	return ledger != null and scheduler != null and not worker.is_empty() \
		and trip.get("key") == key and scheduler.owner_of(key) == worker \
		and ledger.is_production_building(site) and ledger.is_complete(site) \
		and trip.get("work_recipe") == ledger.production_recipe_of(site)


static func release(ledger: Object, scheduler: Object, trip: Dictionary, worker: String) -> bool:
	var key := str(trip.key)
	var site := key.trim_prefix("produce:")
	# A one-off commissioned for a particular worker must not turn into public
	# work on interruption. A completed bill has already reached zero.
	if trip.get("personal_batch", false) and accepts(ledger, scheduler, trip, worker, site) \
			and ledger.production_enabled(site) and ledger.production_remaining(site) == 1:
		ledger.set_production_enabled(site, false)
	var released := bool(scheduler.release(key, worker))
	var source := str(trip.get("ground_pickup", ""))
	if not source.is_empty():
		released = scheduler.release(source, worker) or released
	return released
