extends SceneTree

## Pure rules only: no scene, user profile, scheduler or save mutation.
const Intake := preload("res://scripts/world/manual_storage_intake.gd")
# Synthetic identifiers deliberately differ from production data.
const IDS := {"food_kind": "pantry", "wood_kinds": ["box", "barn"],
	"mineral_kind": "depot", "reinforced_kind": "reinforced",
	"food_cargo": ["berry", "meal", "meat"], "direct_ingots": ["iron", "copper"]}

var passed := 0
var total := 0


func expect(value: bool, description: String) -> void:
	total += 1
	if value:
		passed += 1
	print("MANUAL_STORAGE_INTAKE %s %s" % ["PASS" if value else "FAIL", description])


func _initialize() -> void:
	var reinforced := Intake.kind_for("reinforced", false, IDS)
	var minerals := Intake.kind_for("depot", false, IDS)
	expect(Intake.action_for(reinforced) == Intake.ORE
		and Intake.action_for(minerals) == Intake.ORE
		and Intake.action_for(Intake.kind_for("box", false, IDS)) == Intake.WOOD
		and Intake.action_for(Intake.kind_for("pantry", false, IDS)) == Intake.FOOD
		and Intake.action_for(Intake.kind_for("test.cabinet", true, IDS)) == Intake.AUTHORED
		and Intake.action_for(Intake.kind_for("test.unknown", false, IDS)).is_empty(), "type facts select one action")
	expect(Intake.policy_allows(reinforced, "iron", false, true, IDS)
		and Intake.policy_allows(reinforced, "copper", false, true, IDS)
		and not Intake.policy_allows(reinforced, "raw-ore", false, true, IDS)
		and Intake.policy_allows(minerals, "copper", false, true, IDS),
		"reinforced direct ingot returns do not change raw ore or ordinary mineral warehouse policy")
	expect(Intake.policy_allows(Intake.Kind.WOOD, "log", false, true, IDS)
		and not Intake.policy_allows(Intake.Kind.WOOD, "log", false, false, IDS)
		and not Intake.policy_allows(Intake.Kind.FOOD, "meal", true, true, IDS),
		"wood toggle and food pause are caller facts")
	var fibre := {"cargo_id": "fibre-load", "item_type_id": "plant.material", "count": 2}
	var accepts_fibre := {"ok": true, "accepted": 2}
	var rejects_fibre := {"ok": false, "accepted": 0}
	expect(Intake.policy_allows(Intake.Kind.WOOD, "plant.material", false, true, IDS)
		and not Intake.policy_allows(Intake.Kind.WOOD, "plant.material", false, false, IDS)
		and not Intake.snapshot(Intake.WOOD, "wood-storehouse", "worker", fibre, accepts_fibre).is_empty()
		and Intake.snapshot(Intake.WOOD, "wood-storehouse", "worker", fibre, rejects_fibre).is_empty(),
		"the existing ledger decides compatible cargo; wood mode remains independent")
	var cargo := {"cargo_id": "load-a", "item_type_id": "metal.iron", "count": 2}
	var ok := {"ok": true, "accepted": 2}
	var order := Intake.snapshot(Intake.ORE, "warehouse", "worker", cargo, ok)
	expect(Intake.matches_click(order, order) and Intake.arrival_request(order, Intake.ORE, "warehouse", "worker", cargo) == 2
		and Intake.snapshot(Intake.ORE, "warehouse", "worker", cargo, {"ok": false, "accepted": 2}).is_empty()
		and Intake.snapshot(Intake.ORE, "warehouse", "worker", cargo, {"ok": true, "accepted": 0}).is_empty(),
		"live compatible capacity comes only from supplied ledger gate")
	var replacement := cargo.duplicate()
	replacement["cargo_id"] = "load-b"
	var stale := Intake.snapshot(Intake.ORE, "warehouse", "worker", replacement, ok)
	var other_actor := Intake.snapshot(Intake.ORE, "warehouse", "other", cargo, ok)
	expect(not Intake.matches_click(order, stale) and Intake.arrival_request(order, Intake.ORE, "warehouse", "worker", replacement) == 0
		and not Intake.matches_click(order, other_actor) and Intake.arrival_request(order, Intake.ORE, "different", "worker", cargo) == 0
		and Intake.arrival_request(order, Intake.AUTHORED, "warehouse", "worker", cargo) == 0, "new load, recipient or action cannot use old intent")
	var smaller_gate := {"ok": true, "accepted": 1}
	var less_room := Intake.snapshot(Intake.ORE, "warehouse", "worker", cargo, smaller_gate)
	var reduced_cargo := cargo.duplicate()
	reduced_cargo["count"] = 1
	expect(not Intake.matches_click(order, less_room) and Intake.arrival_request(order, Intake.ORE, "warehouse", "worker", cargo) == 2
		and Intake.arrival_request(order, Intake.ORE, "warehouse", "worker", reduced_cargo) == 0,
		"click checks capacity changes; arrival submits the original cap for the ledger and rejects a changed ore load")
	var food_cargo := {"cargo_id": "meal-a", "item_type_id": "food.meal", "count": 2}
	var food := Intake.snapshot(Intake.FOOD, "pantry", "worker", food_cargo, ok)
	food_cargo["count"] = 1
	var less_food := Intake.snapshot(Intake.FOOD, "pantry", "worker", food_cargo, smaller_gate)
	expect(not Intake.matches_click(food, less_food) and Intake.arrival_request(food, Intake.FOOD, "pantry", "worker", food_cargo) == 1,
		"same remaining food load retains the established arrival exception")
	print("UF_MANUAL_STORAGE_INTAKE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 8 else 1)
