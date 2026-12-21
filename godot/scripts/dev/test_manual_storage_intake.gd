extends SceneTree

## Pure rules only: no scene, user profile, scheduler or save mutation.
const Intake := preload("res://scripts/world/manual_storage_intake.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")

var passed := 0
var total := 0


func expect(value: bool, description: String) -> void:
	total += 1
	if value:
		passed += 1
	print("MANUAL_STORAGE_INTAKE %s %s" % ["PASS" if value else "FAIL", description])


func _initialize() -> void:
	var reinforced := Buildings.TYPE_REINFORCED_STOREHOUSE
	var minerals := Buildings.TYPE_MINERAL_DEPOT
	expect(Intake.action_for(reinforced, false) == Intake.ORE
		and Intake.action_for(minerals, false) == Intake.ORE
		and Intake.action_for(Buildings.TYPE_WOOD_STORAGE, false) == Intake.WOOD
		and Intake.action_for(Buildings.TYPE_WOOD_FOOD_BIN, false) == Intake.FOOD
		and Intake.action_for("test.cabinet", true) == Intake.AUTHORED
		and Intake.action_for("test.unknown", false).is_empty(), "type facts select one action")
	expect(Intake.policy_allows(Intake.ORE, reinforced, Items.ID_IRON_INGOT, false, true)
		and not Intake.policy_allows(Intake.ORE, reinforced, "metal.copper", false, true)
		and not Intake.policy_allows(Intake.ORE, reinforced, "ore.iron", false, true)
		and Intake.policy_allows(Intake.ORE, minerals, "metal.copper", false, true),
		"reinforced manual iron restriction does not become a mineral warehouse allowlist")
	expect(Intake.policy_allows(Intake.WOOD, Buildings.TYPE_WOOD_STORAGE, Items.ID_WOOD_LOG, false, true)
		and not Intake.policy_allows(Intake.WOOD, Buildings.TYPE_WOOD_STORAGE, Items.ID_WOOD_LOG, false, false)
		and not Intake.policy_allows(Intake.FOOD, Buildings.TYPE_WOOD_FOOD_BIN, Items.ID_FOOD_MEAL, true, true),
		"wood toggle and food pause are caller facts")
	var cargo := {"cargo_id": "load-a", "item_type_id": Items.ID_IRON_INGOT, "count": 2}
	var ok := {"ok": true, "accepted": 2}
	var order := Intake.snapshot(Intake.ORE, "warehouse", "worker", cargo, ok)
	expect(Intake.matches_click(order, order) and Intake.arrival_count(order, order) == 2
		and Intake.snapshot(Intake.ORE, "warehouse", "worker", cargo, {"ok": false, "accepted": 2}).is_empty()
		and Intake.snapshot(Intake.ORE, "warehouse", "worker", cargo, {"ok": true, "accepted": 0}).is_empty(),
		"live compatible capacity comes only from supplied ledger gate")
	var replacement := cargo.duplicate()
	replacement["cargo_id"] = "load-b"
	var stale := Intake.snapshot(Intake.ORE, "warehouse", "worker", replacement, ok)
	var other_actor := Intake.snapshot(Intake.ORE, "warehouse", "other", cargo, ok)
	var other_building := Intake.snapshot(Intake.ORE, "different", "worker", cargo, ok)
	var other_action := Intake.snapshot(Intake.AUTHORED, "warehouse", "worker", cargo, ok)
	expect(not Intake.matches_click(order, stale) and Intake.arrival_count(order, stale) == 0
		and not Intake.matches_click(order, other_actor) and Intake.arrival_count(order, other_building) == 0
		and Intake.arrival_count(order, other_action) == 0, "new load, recipient or action cannot use old intent")
	var smaller_gate := {"ok": true, "accepted": 1}
	var less_room := Intake.snapshot(Intake.ORE, "warehouse", "worker", cargo, smaller_gate)
	var reduced_cargo := cargo.duplicate()
	reduced_cargo["count"] = 1
	var less_held := Intake.snapshot(Intake.ORE, "warehouse", "worker", reduced_cargo, smaller_gate)
	expect(not Intake.matches_click(order, less_room) and Intake.arrival_count(order, less_room) == 1
		and Intake.arrival_count(order, less_held) == 0,
		"capacity shrink is rechecked at click and capped at arrival; changed ore load is rejected")
	var food_cargo := {"cargo_id": "meal-a", "item_type_id": Items.ID_FOOD_MEAL, "count": 2}
	var food := Intake.snapshot(Intake.FOOD, "pantry", "worker", food_cargo, ok)
	food_cargo["count"] = 1
	var less_food := Intake.snapshot(Intake.FOOD, "pantry", "worker", food_cargo, smaller_gate)
	expect(not Intake.matches_click(food, less_food) and Intake.arrival_count(food, less_food) == 1,
		"same remaining food load retains the established arrival exception")
	print("UF_MANUAL_STORAGE_INTAKE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 7 else 1)
