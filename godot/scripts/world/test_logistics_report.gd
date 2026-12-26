extends SceneTree

const Reports := preload("res://scripts/world/logistics_report.gd")
const Ledger := preload("res://scripts/world/colony_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const LOG := Items.ID_WOOD_LOG
var checks := 0
var failures := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func _initialize() -> void:
	check(Reports.haul(null) == {"rows": [], "delivered_total": 0}, "empty scene")
	check(Reports.storage(null).is_empty(), "no stores without ledger")
	var ledger := Ledger.new()
	var store: String = ledger.place_building(Buildings.TYPE_WOOD_STORAGE, Vector2i.ZERO).id
	var site: String = ledger.place_blueprint(Buildings.TYPE_WOOD_WORKSHOP, Vector2i(0, 8)).id
	ledger.add_storage(store, LOG, 3)
	ledger.add_cargo("worker", LOG, 1)
	ledger.deliver_material(site, LOG, 1)
	var before := ledger.serialize().duplicate(true)
	var haul := Reports.haul(ledger)
	check(haul.rows.size() == 1 and haul.rows[0].id == site, "only unfinished sites")
	check(haul.delivered_total == 1 and haul.rows[0].delivered[LOG] == 1, "site delivery")
	check(haul.rows[0].missing == ledger.missing_materials(site), "bill remainder")
	var storage := Reports.storage(ledger)
	check(storage == Reports.storage(ledger, store) and storage.size() == 1, "focused storage")
	check(Reports.storage(ledger, site).is_empty(), "not a warehouse")
	check(storage[0].stored == 3 and storage[0].items[LOG] == 3, "physical stock only")
	check(storage[0].free == ledger.storage_remaining(store), "remaining capacity")
	var cargo := Reports.cargo_row(ledger, "worker")
	check(cargo.count == 1 and cargo.item_type_id == LOG and cargo.cargo_id == ledger.cargo_id_of("worker"),
		"cargo identity")
	check(Reports.cargo_row(ledger, "empty").count == 0, "empty hands")
	check(before == ledger.serialize(), "reporting leaves ledger unchanged")
	print("LOGISTICS REPORT %d/%d" % [checks - failures, checks])
	quit(0 if failures == 0 else 1)
