extends RefCounted

## Read-only choice for one recipe cycle. Cargo stays with its owner.
## Never add stacks across residents or mark a trip as claimed here.
const Jobs := preload("res://scripts/world/work_settings.gd")


static func choose_carrier(colony: Object, settings: Jobs, residents: Array,
		item: String, required: int, assignments: Dictionary, offered: Dictionary = {}) -> Dictionary:
	var carrier := ""
	var missing := required
	for id: String in residents:
		if not settings.is_enabled(id, Jobs.JOB_PRODUCTION):
			continue
		# Inputs already travelling to another bench belong to that trip.
		if assignments.has(id) and assignments[id].get("job") == Jobs.JOB_PRODUCTION:
			continue
		var cargo: Dictionary = colony.cargo_of(id)
		if cargo.get("item_type_id") != item:
			continue
		var held := int(cargo.get("count", 0))
		if held >= required:
			return {"carrier": id, "missing": 0}
		# Keep the largest partial stack, breaking ties in resident order.
		# Offer its continuation to at most one bench per dispatch pass.
		if required - held < missing and not offered.has(id):
			carrier = id
			missing = required - held
	return {"carrier": carrier, "missing": missing}


## A visible batch is only a candidate. Inspection cannot reserve or path it.
## Keep the two nearest usable tiles for rotating shared and named attempts.
class GroundSupply:
	var candidates: Array[Dictionary] = []
	var reserved_tile: Variant = null
	var _reserved_distance := 0x7fffffff

	func consider(tile: Vector2i, distance: int, unclaimed: bool) -> void:
		if not unclaimed:
			if distance < _reserved_distance:
				_reserved_distance = distance
				reserved_tile = tile
			return
		var at := 0 if candidates.is_empty() or distance < candidates[0].distance else 1
		if candidates.size() == 2 and distance >= candidates[1].distance:
			return
		candidates.insert(at, {"tile": tile, "distance": distance})
		if candidates.size() > 2:
			candidates.pop_back()

	func describe(row: Dictionary) -> void:
		if not candidates.is_empty():
			row.status = "waiting for worker"
			row["ground_input_tile"] = candidates[0].tile
			row["ground_input_reserved"] = false
		elif reserved_tile != null:
			row["ground_input_tile"] = reserved_tile
			row["ground_input_reserved"] = true
