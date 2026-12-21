extends SceneTree

const World := preload("res://scripts/dev/colony_exploration.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const LOG := Items.ID_WOOD_LOG
const DEPOTS := 12
const BENCHES := 8


class CountingColony extends ColonyState:
	var listings := 0
	var reads := 0

	func storage_ids() -> Array:
		listings += 1
		return super.storage_ids()

	func storage_of(id: String) -> Dictionary:
		reads += 1
		return super.storage_of(id)


func _initialize() -> void:
	var world := World.new()
	# This probe never enters the scene tree, so parent the two views
	# normally attached in _ready() to give them the same lifetime.
	world.add_child(world._frontier_view)
	world.add_child(world._underground_view)
	var ledger := CountingColony.new()
	world.colony = ledger
	world.work_settings = World.WorkSettingsScript.new()
	world.scheduler = World.WorkSchedulerScript.new()
	var ok := exercise(world, ledger)
	world.free()
	quit(0 if ok else 1)


func exercise(world: Node, ledger: CountingColony) -> bool:
	var stores := []
	for i in DEPOTS:
		var box := ledger.place_building(Buildings.TYPE_WOOD_STORAGE, Vector2i(5 * i, 0))
		if not box.ok or ledger.add_storage(box.id, LOG, 2).accepted != 2:
			printerr("Failed to create test store ", box)
			return false
		stores.append(box.id)
	for i in BENCHES:
		var bench := ledger.place_building(Buildings.TYPE_WOOD_WORKSHOP, Vector2i(5 * i, 8))
		if not bench.ok or not ledger.set_production_enabled(bench.id, true, 1).ok:
			printerr("Failed to create test workshop ", bench)
			return false
	ledger.listings = 0
	ledger.reads = 0
	var rows: Array = world.production_report()
	print("MATERIAL_REPORT shops=", rows.size(), " listings=", ledger.listings, " reads=", ledger.reads)
	var single_report_read := ledger.listings == 1 and ledger.reads == DEPOTS
	ledger.listings = 0
	ledger.reads = 0
	var offers: Array = world._production_candidates([])
	print("MATERIAL_OFFERS offers=", offers.size(), " listings=", ledger.listings, " reads=", ledger.reads)
	if offers.is_empty() or ledger.listings != 1 or ledger.reads != DEPOTS:
		return false
	if rows.size() != BENCHES or not single_report_read:
		return false
	for row: Dictionary in rows:
		if row.input_stored != DEPOTS * 2 or row.input_free != 1:
			return false
	var trip := {"key": "produce:test", "storage": stores[0], "reserved": 1}
	var door := ledger.building_interact_tile(stores[0])
	ledger.listings = 0
	world.scheduler.claim(trip.key, "worker")
	if world._reserved_storage_at(trip, door, "worker") != stores[0] \
			or world._reserved_storage_at(trip, door, "other") != "" \
			or world._reserved_storage_at(trip, ledger.building_interact_tile(stores[1]), "worker") != "":
		return false
	world.scheduler.release(trip.key, "worker")
	if world._reserved_storage_at(trip, door, "worker") != "" or ledger.listings != 0:
		return false
	print("MATERIAL_ARRIVAL owner and door checked, listings=", ledger.listings)
	for i in DEPOTS:
		world._auto_assignments[str(i)] = {"storage": stores[i], "item": LOG, "reserved": 1}
		world._retrieve_orders["manual" + str(i)] = {"storage": stores[i], "item": LOG, "reserved": 1}
	var blocked: Array = world.production_report()
	if blocked[0].input_free != 0 or blocked[0].input_stored != DEPOTS * 2:
		return false
	world._retrieve_orders.erase("manual0")
	if world.production_report()[0].input_free != 1 or world._free_stock(stores[0], LOG, "0") != 2:
		return false
	ledger.remove_storage(stores[0], LOG, 1)
	var changed: Array = world.production_report()
	if changed[0].input_free != 0 or changed[0].input_stored != DEPOTS * 2 - 1:
		return false
	print("MATERIAL_REPORT PASS mixed claims, owner exclusion, release and depletion")
	return true
