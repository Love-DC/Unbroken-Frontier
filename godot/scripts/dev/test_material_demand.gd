extends SceneTree

const World := preload("res://scripts/dev/colony_exploration.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Jobs := preload("res://scripts/world/work_settings.gd")
const LOG := preload("res://scripts/world/item_types.gd").ID_WOOD_LOG
const SITES := 6


class CountedColony extends ColonyState:
	var lists := 0
	var bills := 0
	var packs := 0

	func building_ids() -> Array:
		lists += 1
		return super.building_ids()

	func missing_materials(site: String) -> Dictionary:
		bills += 1
		return super.missing_materials(site)

	func cargo_of(id: String) -> Dictionary:
		packs += 1
		return super.cargo_of(id)


class EmptyGround:
	func find_ground_stack(_item, _center, _radius, _excluded, _accept = null) -> Dictionary:
		return {}


func _initialize() -> void:
	var world := World.new()
	world.add_child(world._frontier_view)
	world.add_child(world._underground_view)
	world.work_settings = Jobs.new()
	world.scheduler = World.WorkSchedulerScript.new()
	world._streamer = EmptyGround.new()
	var ledger := CountedColony.new()
	world.colony = ledger
	var ok := check_pass(world, ledger) and check_busy(world, ledger)
	world.free()
	quit(0 if ok else 1)


func check_pass(world: Node, ledger: CountedColony) -> bool:
	var ids := ["Colonist0", "Colonist1"]
	ledger.ensure_food_values(ids)
	for id: String in ids:
		world.work_settings.assign(id, world.work_settings.create_profile(id))
		for job: String in Jobs.KNOWN_JOBS:
			world.work_settings.set_priority(id, job, 1 if job in [
				Jobs.JOB_PRODUCTION, Jobs.JOB_HAULING, Jobs.JOB_CONSTRUCTION] else 0)
		if not ledger.add_cargo(id, LOG, 1).ok:
			return false
	for i in SITES:
		if not ledger.place_blueprint(Buildings.TYPE_WOOD_WALL, Vector2i(i * 4, 0)).ok:
			return false
		var bench := ledger.place_building(Buildings.TYPE_WOOD_WORKSHOP, Vector2i(i * 4, 8))
		if not bench.ok or not ledger.set_production_enabled(bench.id, true, 1).ok:
			return false
	ledger.lists = 0
	ledger.bills = 0
	ledger.packs = 0
	var offers: Array = world._work_candidates(ids, world._material_demand(), {
		Jobs.JOB_PRODUCTION: true, Jobs.JOB_HAULING: true, Jobs.JOB_CONSTRUCTION: true})
	var hauls := offers.filter(func(row): return row.work_kind == "haul").size()
	var batches := offers.filter(func(row): return row.work_kind == "produce").size()
	print("DEMAND_PASS lists=", ledger.lists, " bills=", ledger.bills, " cargo=", ledger.packs,
		" deliveries=", hauls, " batches=", batches)
	var bounded := ledger.lists == 1 and ledger.bills == SITES and ledger.packs == ids.size() \
		and hauls == mini(SITES * ids.size(), World.MAX_HAUL_CANDIDATES) and batches == SITES

	var site: String = world._material_demand().sites()[0]
	var order := {"building_id": site, "item": LOG, "count": 2}
	world._auto_assignments[ids[1]] = {"delivery": order, "reserved": 2}
	if world._material_demand().uncovered(site, LOG) != 0 \
			or world._material_demand(ids[0], true).uncovered(site, LOG) != 2:
		return false
	world._manual_blueprint_deliveries[ids[0]] = order
	var pickup = world._material_demand(ids[1])
	if pickup.uncovered(site, LOG) != 0 or pickup.missing(site).get(LOG) != 2 \
			or not pickup.delivering(ids[0]):
		return false
	world._manual_blueprint_deliveries.clear()
	world._auto_assignments[ids[1]].reserved = 0
	return bounded and world._material_demand(ids[0], true).uncovered(site, LOG) == 0


func check_busy(world: Node, ledger: CountedColony) -> bool:
	world._auto_assignments.clear()
	for id: String in ["Colonist0", "Colonist1"]:
		var actor := Colonist.new()
		actor.stable_id = id
		world.add_child(actor)
		world._colonists.append(actor)
		actor.start_rest()
	ledger.lists = 0
	ledger.bills = 0
	ledger.packs = 0
	for i in 30:
		world._dispatch_pass()
	print("BUSY_PASS lists=", ledger.lists, " bills=", ledger.bills, " cargo=", ledger.packs,
		" passes=", world._dispatch_passes)
	return world._dispatch_passes == 30 and ledger.lists == 0 and ledger.bills == 0 and ledger.packs == 0
