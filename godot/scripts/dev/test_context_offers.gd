extends SceneTree

const Offers := preload("res://scripts/ui/context_offers.gd")
const Ledger := preload("res://scripts/world/colony_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
var checks := 0
var failures := 0


## No world or fog required. A reachable workshop whose order changed while
## the menu was open must reject the click before rebuilding the menu.
class MenuScene extends "res://scripts/dev/colony_exploration.gd":
	var reads := 0

	func _managed_workshop(_id: String, _tile: Vector2i) -> bool:
		return true

	func context_actions_for_target(target: Dictionary) -> Dictionary:
		reads += 1
		return {"actions": [{"id": "production_toggle", "building_id": target.id, "intent": "pause"}]}


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func _initialize() -> void:
	var target := {}
	Offers.remember(target, {"id": "unknown"})
	check(target.is_empty(), "unrecognized action does not create an offer")
	for id in ["alternate_recipe:a", "alternate_recipe_4:a", "alternate_recipe:b"]:
		Offers.remember(target, {"id": id, "building_id": "bench"})
	check(target.alternate_recipe_offers == {"alternate_recipe:a": "bench",
		"alternate_recipe_4:a": "bench", "alternate_recipe:b": "bench"}, "independent quantities")
	var order := {"worker": "a"}
	Offers.remember(target, {"id": "cancel_chop_at_tree", "order": order})
	check(is_same(target.offered_cancel_chop, order), "cancel references the existing order")
	var meal := {"id": "selected_shared_meal", "actor_id": "a", "order": order}
	Offers.remember(target, meal)
	meal.actor_id = "b"
	check(target.offered_selected_shared_meal.actor_id == "a" and
		is_same(target.offered_selected_shared_meal.order, order), "shallow action snapshot")
	Offers.remember(target, {"id": "pickup_cooking_ingredient", "offer": {"order": order}})
	order.worker = "b"
	check(target.offered_cooking_pickup.order.worker == "a", "deep ingredient snapshot")
	Offers.remember(target, {"id": "production_staffing_work", "offer": order, "building_id": "b"})
	check(target.offered_production_staffing_work == order and target.offered_production_building == "b",
		"action-specific and shared production fields")

	var scene := MenuScene.new()
	var ledger := Ledger.new()
	scene.colony = ledger
	var bench: String = ledger.place_building(Buildings.TYPE_WOOD_WORKSHOP, Vector2i.ZERO).id
	ledger.set_production_enabled(bench, true, 1)
	scene._offer_context_actions({"id": bench, "tile": Vector2i.ZERO})
	check(scene._context_target.offered_production_toggle == "pause" and
		scene._context_target.bill_snapshot.left == 1, "original production order")
	ledger.set_production_enabled(bench, true, 4)
	var result := scene.execute_context_action("production_toggle")
	check(not result.ok and scene.reads == 1 and scene._context_target.is_empty(), "reject stale click")
	check(ledger.production_enabled(bench) and ledger.production_remaining(bench) == 4, "preserve replacement")
	scene.free()
	print("CONTEXT OFFERS %d/%d" % [checks - failures, checks])
	quit(int(failures > 0))
