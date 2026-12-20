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
