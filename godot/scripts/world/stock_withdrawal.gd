extends RefCounted

## Synchronous transfer over the existing colony ledger. The caller owns
## assignment release, failure reporting and repainting the resident.
static func transfer(ledger: Object, worker: String, storage: String, item: String,
		count: int, merge_same_item: bool, reject_storage := false, reject_cargo := false) -> Dictionary:
	var held: Dictionary = ledger.cargo_of(worker)
	if not held.is_empty() and (not merge_same_item or held.get("item_type_id") != item):
		return {"ok": false, "error": "colonist is already carrying items", "charge": true}
	# Both ledger methods permit partial transfers. Require the entire claim
	# before debiting stock, including on ordinary hauling trips.
	var capacity: Dictionary = ledger.can_accept_cargo(worker, item, count)
	if count <= 0 or int(capacity.get("accepted", 0)) != count:
		return {"ok": false, "error": "cargo cannot receive all reserved production input"}
	var gate: Dictionary = ledger.can_remove_storage(storage, item, count)
	if int(gate.get("available", 0)) != count:
		return {"ok": false, "error": "storage refused: " + str(gate.get("error", ""))}
	var removed: Dictionary = {} if reject_storage else ledger.remove_storage(storage, item, count)
	if not removed.get("ok", false) or int(removed.get("removed", 0)) != count:
		return {"ok": false, "error": "storage could not release the input"}
	var added := {"error": "injected cargo add failure"}
	if not reject_cargo:
		added = ledger.add_cargo(worker, item, count)
	if not added.get("ok", false) or int(added.get("count", 0)) != count:
		var restored: Dictionary = ledger.add_storage(storage, item, count)
		return {"ok": false, "error": "cargo refused: " + str(added.get("error", "")),
			"restore_failed": not restored.get("ok", false) or restored.get("accepted", 0) != count}
	return {"ok": true}
