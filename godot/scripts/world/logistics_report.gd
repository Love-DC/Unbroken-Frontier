extends RefCounted

## Project physical ledger counts for inspection. Do not subtract transient
## reservations or use these rows to decide whether a worker can take stock.


static func cargo_row(colony: Object, colonist_id: String) -> Dictionary:
	var cargo: Dictionary = colony.call("cargo_of", colonist_id)
	return {
		"colonist_id": colonist_id,
		"cargo_id": str(cargo.get("cargo_id", "")),
		"item_type_id": str(cargo.get("item_type_id", "")),
		"count": int(cargo.get("count", 0)),
	}


static func haul(colony: Object) -> Dictionary:
	var rows: Array = []
	var delivered_total: int = 0
	if colony != null:
		for building_id in colony.call("building_ids"):
			var id: String = str(building_id)
			if bool(colony.call("is_complete", id)):
				continue
			var bill: Dictionary = colony.call("build_materials", id)
			var have: Dictionary = colony.call("delivered_of", id)
			var need: Dictionary = colony.call("missing_materials", id)
			var delivered: int = 0
			for key in have.keys():
				delivered += int(have[key])
			delivered_total += delivered
			rows.append({
				"id": id,
				"type": str((colony.call("get_building", id) as Dictionary).get("type", "")),
				"bill": bill,
				"delivered": have,
				"missing": need,
				"supplied": need.is_empty(),
				"construction": float(colony.call("construction_fraction", id)),
			})
	return {"rows": rows, "delivered_total": delivered_total}


static func storage(colony: Object, only_id: String = "") -> Array:
	var out: Array = []
	if colony == null or not colony.has_method("storage_ids"):
		return out
	for id_v in ([only_id] if only_id != "" else (colony.call("storage_ids") as Array)):
		var id: String = str(id_v)
		if not bool(colony.call("is_storage_building", id)):
			continue
		var stored: Dictionary = colony.call("storage_of", id)
		var total: int = 0
		for item_id in stored.keys():
			total += int(stored[item_id])
		out.append({
			"id": id,
			"type": str((colony.call("get_building", id) as Dictionary).get("type", "")),
			"items": stored,
			"stored": total,
			"capacity": int(colony.call("storage_capacity", id)),
			"free": maxi(0, int(colony.call("storage_remaining", id))),
			"complete": bool(colony.call("is_complete", id)),
		})
	return out
