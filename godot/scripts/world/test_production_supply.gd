extends SceneTree

const Supply := preload("res://scripts/world/production_input.gd")
const Withdraw := preload("res://scripts/world/stock_withdrawal.gd")
const Ledger := preload("res://scripts/world/colony_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const LOG := Items.ID_WOOD_LOG
var failures := 0
var checks := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("[FAIL] ", label)


func _initialize() -> void:
	var stock := {"A": 1, "B": 3, "C": 2, "D": 4}
	var offer := Supply.stock_offer(stock, 3, 1)
	check(offer.storage == "D" and offer.count == 3, "rotate full stores")
	check(offer.fallback == {"storage": "C", "count": 2}, "split alternative")
	check(Supply.stock_offer({"A": 1, "C": 2}, 3, 0).count == 1, "split first trip")
	check(Supply.stock_offer({"A": 1, "C": 1}, 3, 0).is_empty(), "no empty trip")
	check(Supply.stock_offer(stock, 0, 0).is_empty(), "already supplied")
	check(not Supply.stock_offer({"A": 1, "B": 3}, 3, 0).has("fallback"), "short split")

	var sources := {"free":{"own":2,"left":1,"right":1,"other":4},
		"owner":{"own":"w","left":"","right":"","other":"r"},
		"physical":{"own":2,"left":1,"right":1,"other":4}}
	var combined := Supply.workshop_stock_offer(sources,"w",2,0,false,true)
	check(combined == {"storage":"own","count":2,"fallback":{"storage":"left","count":1},"uses_shared_pool":true}, "one full crate or complete free fragment pool")
	check(Supply.workshop_stock_offer(sources,"w",2,0,false,false) == {"storage":"own","count":2}, "next bench cannot reuse shared offer")
	sources.physical.left = 2
	check(Supply.workshop_stock_offer(sources,"w",2,0,false,true) == {"storage":"own","count":2}, "exclude reserved fragment and rival crate")
	check(Supply.workshop_stock_offer(sources,"w",1,0,true,true) == {"storage":"own","count":1,"fallback":{"storage":"right","count":1},"uses_shared_pool":true}, "one free fragment may finish partial carry")

	var ledger := Ledger.new()
	var store: String = ledger.place_building(Buildings.TYPE_WOOD_STORAGE, Vector2i.ZERO).id
	var bench: String = ledger.place_building(Buildings.TYPE_WOOD_WORKSHOP, Vector2i(0, 8)).id
	check(ledger.add_storage(store, LOG, 3).accepted == 3, "setup")
	var trip := Supply.fetch_candidate(ledger, bench, "produce:" + bench, LOG, 2, store)
	check(trip.tile == ledger.building_interact_tile(store) and trip.needs_empty_cargo, "dispatch")
	check(ledger.storage_total(store, LOG) == 3 and ledger.cargo_total() == 0, "read only")
	trip.reserved = 2
	check(Supply.confirmed_pickup(trip, bench, store, LOG, 2, 0) == 2, "claim")
	check(Supply.confirmed_pickup(trip, bench, store, LOG, 2, 1) == 0, "stale cargo")
	check(Supply.confirmed_pickup(trip, bench, "other", LOG, 2, 0) == 0, "changed store")
	check(Supply.confirmed_pickup(trip, bench, store, Items.ID_WOOD_PLANK, 2, 0) == 0, "recipe")
	for fault in [0, 1]:
		var rejected := Withdraw.transfer(ledger, "a", store, LOG, 2, true, fault == 0, fault == 1)
		check(not rejected.ok and not rejected.get("restore_failed", false), "reject transfer")
		check(ledger.storage_total(store, LOG) == 3 and ledger.cargo_total() == 0, "rollback")
	check(Withdraw.transfer(ledger, "a", store, LOG, 2, true).ok, "take")
	check(not Withdraw.transfer(ledger, "b", store, LOG, 2, false).ok, "stock depleted")
	check(not Withdraw.transfer(ledger, "a", store, LOG, 1, false).ok, "no merge on haul")
	check(Withdraw.transfer(ledger, "a", store, LOG, 1, true).ok, "top up")
	check(ledger.storage_total(store, LOG) == 0 and ledger.carried_count("a") == 3, "conserved")
	trip.reserved = 0
	check(Supply.confirmed_pickup(trip, bench, store, LOG, 2, 0) == 0, "released")
	print("SUPPLY ", checks - failures, "/", checks)
	quit(int(failures > 0))
