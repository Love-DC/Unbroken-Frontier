extends SceneTree

const Dispatch := preload("res://scripts/world/work_dispatch.gd")
const Batch := preload("res://scripts/world/production_execution.gd")
const State := preload("res://scripts/world/colony_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Jobs := preload("res://scripts/world/work_settings.gd")


class Ground extends RefCounted:
	var planks := 3
	var restores := 0

	func capture_ground_items_at(_tile, item) -> Dictionary:
		return {"ok": item == Items.ID_WOOD_PLANK, "count": planks}

	func add_ground_items_at(_tile, _item, count) -> Dictionary:
		planks += count
		return {"ok": true}

	func restore_ground_items_at(_tile, _item, before) -> Dictionary:
		planks = before.count
		restores += 1
		return {"ok": true}


var checks := 0
var failures := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("[FAIL] ", label)


func _initialize() -> void:
	var policies := {"b": {"production": 1}, "a": {"mining": 1}, "c": {"hauling": 2}}
	check(Dispatch.ordered_workers(["c", "b", "a"], null, policies) == ["a", "b", "c"], "worker ties")
	var high := {"key": "haulstore:1", "carrier": "a", "item": Items.ID_WOOD_LOG, "priority": 1}
	var deposit := high.duplicate()
	deposit.priority = 2
	var batch := {"key": "produce:2", "carrier": "a", "work_kind": "produce_fetch",
		"item": Items.ID_WOOD_LOG, "priority": 2}
	var ranked := [high, deposit, batch]
	check(Dispatch.measured_order(ranked, "a", false, "") == [high, batch, deposit], "respect higher priority")
	check(Dispatch.measured_order(ranked, "b", false, "") == ranked, "other carrier unaffected")
	var first := {"key": "chop:a", "priority": 1}
	var mark := {"key": "chop:b", "priority": 1, "timber_priority": true}
	check(Dispatch.prefer_marked_timber([first, high, mark], true) == [mark, high, first], "chop slots")
	var site := {"job": Jobs.JOB_CONSTRUCTION, "building": "a", "priority": 1}
	var other := {"job": Jobs.JOB_CONSTRUCTION, "building": "b", "priority": 1}
	check(Dispatch.measured_order([site, high, other], "a", false, "b") == [other, high, site], "site slots")

	var ledger := State.new()
	var ground := Ground.new()
	var bench: String = ledger.place_building(Buildings.TYPE_WOOD_WORKSHOP, Vector2i.ZERO).id
	check(ledger.set_production_enabled(bench, true, 1).ok, "finite order")
	var missing := Batch.new(ledger, bench, "a", {})
	check(not missing.valid() and not missing.advance(1.0), "no input")
	var cargo := ledger.add_cargo("a", Items.ID_WOOD_LOG, 1)
	var duration := ledger.production_seconds(bench)
	var offer := {"recipe": ledger.production_recipe_of(bench), "remaining": 1,
		"cargo_id": ledger.cargo_of("a").cargo_id, "progress": 0.0, "carried": 1}
	for field: String in ["recipe", "remaining", "cargo_id", "progress", "carried"]:
		var stale := offer.duplicate()
		stale[field] = "changed" if field in ["recipe", "cargo_id"] else 9
		var rejected := Batch.new(ledger, bench, "a", {"named_authored_batch": stale})
		check(not rejected.confirm_named_order(null) and not rejected.charge and not rejected.advance(duration),
			"reject changed " + field)
	check(ledger.production_progress(bench) == 0 and ledger.cargo_of("a").cargo_id == offer.cargo_id,
		"no mutation on stale order")
	var meal_trip := {"named_alternate_meal": offer}
	var meal := Batch.new(ledger, bench, "a", meal_trip)
	check(meal.confirm_named_order(null) and meal_trip.named_alternate_started, "first named tick")
	var first_tick := Batch.new(ledger, bench, "a", {})
	check(not first_tick.advance(duration / 2) and first_tick.error.is_empty(), "in progress")
	check(Batch.new(ledger, bench, "a", meal_trip).confirm_named_order(null), "own progress accepted")
	check(not Batch.new(ledger, bench, "a", {"named_alternate_meal": offer}).confirm_named_order(null),
		"changed progress rejected on fresh offer")
	check(not Batch.new(ledger, bench, "a", {"named_iron": {"actor_id": "a", "workshop": bench}}).confirm_named_order(null),
		"missing claim rejected")
	check(not first_tick.commit(ground, Vector2i.ZERO), "no early output")
	for fault in ["produce_output", "produce_input"]:
		var attempt := Batch.new(ledger, bench, "a", {})
		check(attempt.advance(duration), "finished progress")
		check(not attempt.commit(ground, Vector2i.ZERO, fault), "reject " + fault)
		check(ledger.cargo_id_of("a") == cargo.cargo_id and ground.planks == 3, "conserve input and pile")
		check(ledger.production_remaining(bench) == 1, "order retained")
	check(ground.restores == 1, "only debit failure restores output")
	var retry := Batch.new(ledger, bench, "a", {})
	check(retry.advance(duration) and retry.commit(ground, Vector2i.ZERO), "retry succeeds")
	check(not retry.commit(ground, Vector2i.ZERO) and not retry.advance(duration), "no double commit")
	check(retry.final_batch and not ledger.production_enabled(bench), "order completed")
	check(ground.planks == 4 and ledger.carried_count("a") == 0, "exact conversion")
	print("EXECUTION ", checks - failures, "/", checks)
	quit(int(failures > 0))
