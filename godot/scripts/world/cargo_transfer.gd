extends RefCounted

## Settle physical transfers after the caller has checked visibility, orders
## and reservations. No scene updates are emitted before a transfer commits.
static func pickup(colony: Object, ground: Object, colonist_id: String, world_tile: Vector2i,
		type_id: String, available: int, max_count: int, fault := "") -> Dictionary:
	var wanted: int = available if max_count <= 0 else mini(max_count, available)
	var gate: Dictionary = colony.call("can_accept_cargo", colonist_id, type_id, wanted)
	if not bool(gate.get("ok", false)):
		return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "", "error": str(gate.get("error", "cargo refused"))}
	var take: int = int(gate.get("accepted", 0))
	if take <= 0:
		return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "", "error": "nothing can be taken"}
	# Snapshot the exact group first. Undoing a removal by re-adding the same
	# amount would restore the total but not the world: the count would merge into
	# whichever stack survived and a fresh ordinal would be burnt. A failed pickup
	# has to leave the ground byte-identical, so the capture is what the rollback
	# puts back.
	var capture: Dictionary = ground.call("capture_ground_items_at", world_tile, type_id)
	if not bool(capture.get("ok", false)):
		return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "",
			"error": "ground stack could not be read: " + str(capture.get("reason", ""))}
	var removed: Dictionary = ground.call("remove_ground_items_at", world_tile, type_id, take)
	if not bool(removed.get("ok", false)):
		return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "",
			"error": "ground stack refused the removal: " + str(removed.get("reason", ""))}
	var added: Dictionary = {"ok": false, "error": "injected cargo add failure"}
	if fault != "cargo_add":
		added = colony.call("add_cargo", colonist_id, type_id, take)
	if not bool(added.get("ok", false)):
		# Put the group back exactly. A restore failure would be a genuine loss,
		# so it is reported instead of being swallowed.
		var restore: Dictionary = ground.call("restore_ground_items_at", world_tile, type_id, capture)
		if not bool(restore.get("ok", false)):
			return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "",
				"error": "pickup rolled back but the ground restore failed: " + str(restore.get("reason", ""))}
		return {"ok": false, "taken": 0, "type_id": type_id, "remaining": available, "cargo_id": "",
			"error": "carry ledger refused the item: " + str(added.get("error", ""))}
	return {
		"ok": true,
		"taken": take,
		"type_id": type_id,
		"remaining": int(removed.get("remaining", 0)),
		"cargo_id": str(added.get("cargo_id", "")),
		"error": "",
	}


static func drop(colony: Object, ground: Object, colonist_id: String, target: Vector2i,
		cargo: Dictionary, requested_count: int, fault := "") -> Dictionary:
	var type_id: String = str(cargo.get("item_type_id", ""))
	var held: int = int(cargo.get("count", 0))
	var count := held if requested_count == -1 else requested_count
	if count <= 0 or count > held:
		return {"ok": false, "dropped": 0, "type_id": type_id, "tile": target, "error": "invalid drop quantity"}
	# Snapshot the destination group so a ledger refusal can be undone exactly:
	# the stack this drop created is removed and the stacks it merged into go back
	# to their previous counts, with the allocator counter restored too.
	var capture: Dictionary = ground.call("capture_ground_items_at", target, type_id)
	if not bool(capture.get("ok", false)):
		return {"ok": false, "dropped": 0, "type_id": type_id, "tile": target,
			"error": "destination could not be read: " + str(capture.get("reason", ""))}
	var added: Dictionary = ground.call("add_ground_items_at", target, type_id, count)
	if not bool(added.get("ok", false)):
		return {"ok": false, "dropped": 0, "type_id": type_id, "tile": target,
			"error": "ground refused the drop: " + str(added.get("reason", ""))}
	var removed: Dictionary = {"ok": false, "error": "injected cargo remove failure"}
	if fault != "cargo_remove":
		removed = colony.call("remove_cargo", colonist_id, count)
	if not bool(removed.get("ok", false)):
		var undo: Dictionary = ground.call("restore_ground_items_at", target, type_id, capture)
		if not bool(undo.get("ok", false)):
			return {"ok": false, "dropped": 0, "type_id": type_id, "tile": target,
				"error": "drop rolled back but the ground undo failed: " + str(undo.get("reason", ""))}
		return {"ok": false, "dropped": 0, "type_id": type_id, "tile": target,
			"error": "carry ledger refused the removal: " + str(removed.get("error", ""))}
	return {"ok": true, "dropped": count, "type_id": type_id, "tile": target, "error": ""}


static func deliver(colony: Object, colonist_id: String, building_id: String, item: String, take: int) -> Dictionary:
	var removed: Dictionary = colony.call("remove_cargo", colonist_id, take)
	if not bool(removed.get("ok", false)):
		return {"ok": false, "error": "cannot release the carried stack"}
	var delivered: Dictionary = colony.call("deliver_material", building_id, item, take)
	if bool(delivered.get("ok", false)):
		return {"ok": true}
	var restored: Dictionary = colony.call("add_cargo", colonist_id, item, take)
	return {
		"ok": false,
		"error": "delivery refused: " + str(delivered.get("error", "")),
		"restore_failed": not bool(restored.get("ok", false)),
	}


## Retiring the last carried unit also retires the cargo id. Stage the
## reversible storage increment first so a refusal never needs to mint a
## replacement cargo id. These two ledger calls are synchronous.
static func store(colony: Object, colonist_id: String, building_id: String, item: String,
		take: int, fault := "") -> Dictionary:
	var held: Dictionary = colony.call("cargo_of", colonist_id)
	if take <= 0 or held.get("item_type_id") != item or int(held.get("count", 0)) < take:
		return {"ok": false, "error": "cannot release the carried stack"}
	var stored := {"ok": false, "error": "injected storage add failure"}
	if fault != "storage_add":
		stored = colony.call("add_storage", building_id, item, take)
	var accepted := int(stored.get("accepted", 0))
	var error := "storage refused: " + str(stored.get("error", ""))
	if bool(stored.get("ok", false)) and accepted == take:
		if fault != "cargo_remove" and colony.call("remove_cargo", colonist_id, take).get("ok", false):
			return {"ok": true}
		error = "cannot release the carried stack"
	if accepted > 0:
		var undo: Dictionary = colony.call("remove_storage", building_id, item, accepted)
		if not undo.get("ok", false) or int(undo.get("removed", 0)) != accepted:
			return {"ok": false, "restore_failed": true, "error": error}
	return {"ok": false, "error": error}
