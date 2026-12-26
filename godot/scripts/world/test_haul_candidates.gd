extends SceneTree

## The candidate list borrows real ledger and claim data. Supply deterministic
## piles so source exclusion and rotation can be verified without navigation.
const Batch := preload("res://scripts/world/haul_candidates.gd")
const Ledger := preload("res://scripts/world/colony_state.gd")
const Jobs := preload("res://scripts/world/work_settings.gd")
const Scheduler := preload("res://scripts/world/work_scheduler.gd")
const Types := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const LOG := Items.ID_WOOD_LOG
var ledger := Ledger.new()
var jobs := Jobs.new()
var claims := Scheduler.new()
var checks := 0
var failures := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func find_stack(item: String, _center: Vector2i, _radius: int, excluded: Array, _gate := Callable()) -> Dictionary:
	if item == LOG:
		for x in range(12):
			var tile := Vector2i(x, 5)
			if tile not in excluded:
				return {"tile": tile}
	return {}


func batch() -> Batch:
	var result := Batch.new(["a"], ledger, jobs, claims, {}, 2)
	result.is_busy = func(_worker): return false
	result.site_sources = func(_tile, _item): return []
	result.find_stack = find_stack
	result.accepts_item = func(_store, item, _free): return item == LOG
	result.has_carrier = func(_ids, _item): return false
	result.source_filter = func(_item): return Callable()
	return result


func _initialize() -> void:
	jobs.assign("a", jobs.create_profile("Builder"))
	jobs.set_enabled("a", true, Jobs.JOB_HAULING)
	var store: String = ledger.place_building(Types.TYPE_WOOD_STORAGE, Vector2i.ZERO).id
	var sites: Array = []
	for i in range(Batch.MAX_HAUL_CANDIDATES + 1):
		sites.append(ledger.place_blueprint(Types.TYPE_WOOD_WORKSHOP, Vector2i(8 * (i + 1), 0)).id)
	var test := batch()
	check(not test.append_sites(sites, 1) and test.out.size() == Batch.MAX_HAUL_CANDIDATES, "candidate cap")
	check(test.out.front().building == sites[1] and test.out.back().building == sites.back(), "rotate before cap")
	test = batch()
	test.protect_log(Vector2i(0, 5))
	test.append_sites([sites[0]], 0)
	test.append_storage()
	check(test.out.size() == 2 and test.out[0].tile == Vector2i(1, 5), "protect manual pile")
	check(test.out[1].building == store and test.out[1].tile == Vector2i(2, 5), "unrelated pile available")
	check(ledger.set_blueprint_auto_dispatch_paused(sites[0], true), "pause site")
	test = batch()
	test.append_sites([sites[0]], 0)
	test.append_storage()
	check(test.out.size() == 1 and test.out[0].tile == Vector2i(0, 5), "paused releases source next pass")
	ledger.set_blueprint_auto_dispatch_paused(sites[0], false)
	var key := "haul:%s:pickup:%s" % [sites[0], LOG]
	claims.claim(key, "b")
	test = batch()
	test.append_sites([sites[0]], 0)
	test.append_storage()
	check(test.out.size() == 1 and test.out[0].tile == Vector2i(1, 5), "claimed site keeps source")
	check(claims.owner_of(key) == "b", "queries never steal a claim")
	claims.reset()
	ledger.add_cargo("a", LOG, 1)
	test = batch()
	test.append_sites([sites[0]], 0)
	check(test.reserved_carriers.has("a") and test.out[0].carrier == "a", "carried materials first")
	test = batch()
	test.player_busy["a"] = true
	test.append_sites([sites[0]], 0)
	check(not test.reserved_carriers.has("a") and test.out[0].work_kind == "pickup", "manual actor excluded")
	check(ledger.carried_count("a") == 1 and claims.claim_count() == 0, "candidates leave cargo and claims alone")
	print("HAUL CANDIDATES %d/%d" % [checks - failures, checks])
	quit(int(failures > 0))
