extends RefCounted

## One dispatch pass shares crate ownership and partial-load continuations
## across workshops. Discard this instance before the next pass.
const ProductionInput := preload("res://scripts/world/production_input.gd")
const MaterialDemand := preload("res://scripts/world/material_demand.gd")
const WorkSettings := preload("res://scripts/world/work_settings.gd")

var ownership: Dictionary = {}
var shared_pool_offered: Dictionary = {}
var continuation_offered: Dictionary = {}
var demand: MaterialDemand
var colony: Object
var settings: WorkSettings
var assignments: Dictionary
var pass_index: int
var crate_ownership: Callable


func _init(state: Object, policy: WorkSettings, active: Dictionary, deliveries: Dictionary,
		index: int, ownership_for_item: Callable) -> void:
	colony = state
	settings = policy
	assignments = active
	pass_index = index
	crate_ownership = ownership_for_item
	demand = MaterialDemand.new(state, active, deliveries)


func candidate(ids: Array, workshop: String, inputs: Dictionary, ground_offer: Callable) -> Dictionary:
	var input_item: String = str(inputs["item"])
	var input_count: int = int(inputs["count"])
	var key: String = "produce:%s" % workshop
	var supply := ProductionInput.choose_carrier(demand, settings, ids,
		input_item, input_count, assignments, continuation_offered)
	if supply.missing == 0:
		return _produce_candidate(workshop, key, input_item,
			colony.call("building_interact_tile", workshop), supply.carrier)
	var partial_carrier: String = supply.carrier
	var missing: int = supply.missing
	if not ownership.has(input_item):
		ownership[input_item] = crate_ownership.call(input_item)
	var offer := ProductionInput.workshop_stock_offer(ownership[input_item], workshop, missing,
		pass_index, not partial_carrier.is_empty(), not shared_pool_offered.has(input_item))
	if offer.has("uses_shared_pool"):
		shared_pool_offered[input_item] = true
	if not offer.is_empty():
		var head := ProductionInput.fetch_candidate(colony, workshop, key, input_item, offer.count, offer.storage, partial_carrier)
		if offer.has("fallback"):
			head["alternate_fetch"] = ProductionInput.fetch_candidate(colony, workshop, key, input_item,
				offer.fallback.count, offer.fallback.storage, partial_carrier)
		if not partial_carrier.is_empty():
			continuation_offered[partial_carrier] = true
		return head
	if not partial_carrier.is_empty():
		return {}
	return ground_offer.call(workshop, key, input_item, input_count)


func _produce_candidate(workshop: String, key: String, input_item: String,
		interact: Vector2i, carrier: String) -> Dictionary:
	return {
		"key": key,
		"job": WorkSettings.JOB_PRODUCTION,
		"work_kind": "produce",
		"tile": interact,
		"building": workshop,
		"item": input_item,
		"carrier": carrier,
	}
