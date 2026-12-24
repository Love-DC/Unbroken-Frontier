extends RefCounted

## Read-only choice for one recipe cycle. Cargo stays with its owner.
## Never add stacks across residents or mark a trip as claimed here.
const Demand := preload("res://scripts/world/material_demand.gd")
const Jobs := preload("res://scripts/world/work_settings.gd")


static func choose_carrier(demand: Demand, settings: Jobs, residents: Array,
		item: String, required: int, assignments: Dictionary, offered: Dictionary = {}) -> Dictionary:
	var carrier := ""
	var missing := required
	for id: String in demand.carriers(residents, item):
		if demand.delivering(id) or not settings.is_enabled(id, Jobs.JOB_PRODUCTION):
			continue
		# Inputs already travelling to another bench belong to that trip.
		if assignments.has(id) and assignments[id].get("job") == Jobs.JOB_PRODUCTION:
			continue
		var cargo := demand.cargo(id)
		var held := int(cargo.get("count", 0))
		if held >= required:
			return {"carrier": id, "missing": 0}
		# Keep the largest partial stack, breaking ties in resident order.
		# Offer its continuation to at most one bench per dispatch pass.
		if required - held < missing and not offered.has(id):
			carrier = id
			missing = required - held
	return {"carrier": carrier, "missing": missing}


## Keys are stable crate IDs in dispatch order. Prefer completing the trip
## in one leg. A split is useful only when the entire remainder is available.
static func stock_offer(available: Dictionary, missing: int, pass_index: int) -> Dictionary:
	if missing <= 0:
		return {}
	var full := []
	var fragments := []
	var fragment_total := 0
	for storage: String in available:
		var free := int(available[storage])
		if free >= missing:
			full.append(storage)
		elif free > 0:
			fragments.append(storage)
			fragment_total += free
	if full.is_empty() and fragment_total < missing:
		return {}
	# Rotate the head without allocating a rotated copy of the full list.
	var pool := fragments if full.is_empty() else full
	var storage: String = pool[pass_index % pool.size()]
	var offer := {"storage": storage, "count": mini(missing, available[storage])}
	if not full.is_empty() and fragment_total >= missing:
		var alternate: String = fragments[pass_index % fragments.size()]
		offer["fallback"] = {"storage": alternate, "count": available[alternate]}
	return offer


## Select from the same ordered, per-pass crate facts. Empty owner map means
## one eligible workshop; an empty owner within the map means an unassigned crate.
static func workshop_stock_offer(sources: Dictionary, workshop: String, missing: int,
		pass_index: int, partial: bool, allow_shared: bool) -> Dictionary:
	var own := {}
	var extra := {}
	var owners: Dictionary = sources.owner
	for storage: String in sources.free:
		var available: int = sources.free[storage]
		if available <= 0:
			continue
		if owners.is_empty() or owners[storage] == workshop:
			own[storage] = available
		elif allow_shared and owners[storage] == "" and available == int(sources.physical[storage]):
			extra[storage] = available
	var offer := stock_offer(own, missing, pass_index)
	if extra.is_empty() or (not offer.is_empty() and (offer.count != missing or offer.has("fallback"))):
		return offer
	# Preserve primary ordering: unassigned fragments come after this bench's crates.
	own.merge(extra)
	var combined := stock_offer(own, missing, pass_index)
	if offer.is_empty():
		offer = combined
	elif combined.has("fallback"):
		offer["fallback"] = combined.fallback
	elif partial:
		var top_up := stock_offer(extra, missing, pass_index)
		if top_up.is_empty() or top_up.count != missing:
			return offer
		offer["fallback"] = top_up
	else:
		return offer
	if not offer.is_empty():
		offer["uses_shared_pool"] = true
	return offer


## Marked logs take priority for either order mode. Only shared orders may use
## the nearby loose fallback; check the gate lazily and inspect at most 13 cells.
## World facts are supplied by the caller. This offers a source, not a route or claim.
static func plank_ground_source(bench: Vector2i, marked: Dictionary, allow_loose: bool,
		loose_open: Callable, loose_available: Callable) -> Dictionary:
	if not marked.is_empty():
		return {"tile": marked.tile, "loose": false}
	if not allow_loose or not bool(loose_open.call()):
		return {}
	for distance in range(3):
		for y in range(-distance, distance + 1):
			for x in range(-distance, distance + 1):
				if absi(x) + absi(y) == distance:
					var tile := bench + Vector2i(x, y)
					if bool(loose_available.call(tile)):
						return {"tile": tile, "loose": true}
	return {}


static func fetch_candidate(colony: Object, workshop: String, key: String, input_item: String,
		input_count: int, storage: String, carrier: String = "") -> Dictionary:
	return {
		"key": key,
		"job": Jobs.JOB_PRODUCTION,
		"work_kind": "produce_fetch",
		"count": input_count,
		"tile": colony.call("building_interact_tile", storage),
		"destination": colony.call("building_interact_tile", workshop),
		"building": workshop,
		"item": input_item,
		"storage": storage,
		"carrier": carrier,
		"needs_empty_cargo": carrier.is_empty(),
	}


## Check the original claim against the recipe and cargo at arrival.
## A zero result cannot authorize a transfer or a second dispatch.
static func confirmed_pickup(trip: Dictionary, workshop: String, storage: String,
		item: String, need: int, held: int) -> int:
	var pickup := int(trip.get("reserved", 0))
	if str(trip.get("key", "")) != "produce:%s" % workshop \
			or trip.get("storage") != storage or trip.get("item") != item \
			or pickup <= 0 or pickup > need - held:
		return 0
	return pickup
