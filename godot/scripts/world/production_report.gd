extends RefCounted

## One read-only projection per request. Scene queries own visibility, actors
## and policies. Never keep a resident or cargo index between reports.
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const RecipeTypesScript = preload("res://scripts/world/recipe_types.gd")
const MaterialDemand := preload("res://scripts/world/material_demand.gd")
const ProductionInput := preload("res://scripts/world/production_input.gd")

class Status:
	var label := "not finished"
	var free := -1
	var reason := ""


var actor_of: Callable
var worker_active: Callable
var power_block: Callable
var eligible_residents: Callable
var available_stock: Callable
var focused_input: Callable
var personal_meal: Callable

var colony: Object
var work_settings: Object
var _auto_assignments: Dictionary
var _manual_blueprint_deliveries: Dictionary
var residents: Array
var demand: MaterialDemand


func _init(ledger: Object, settings: Object, assignments: Dictionary, deliveries: Dictionary) -> void:
	colony = ledger
	work_settings = settings
	_auto_assignments = assignments
	_manual_blueprint_deliveries = deliveries


func build(only_id: String = "") -> Array:
	var out: Array = []
	if colony == null or not colony.has_method("production_ids"):
		return out
	demand = null
	for workshop_v in ([only_id] if only_id != "" else (colony.call("production_ids") as Array)):
		var workshop: String = str(workshop_v)
		if not bool(colony.call("is_production_building", workshop)):
			continue
		var record: Dictionary = colony.call("get_building", workshop)
		var type_id: String = str(record.get("type", ""))
		var recipe: String = str(colony.call("production_recipe_of", workshop))
		var input_item: String = RecipeTypesScript.input_item(recipe)
		var input_count: int = RecipeTypesScript.input_count(recipe)
		var enabled: bool = bool(colony.call("production_enabled", workshop))
		var complete: bool = bool(colony.call("is_complete", workshop))
		var worker: String = actor_of.call(workshop, "produce")
		var fetching: String = actor_of.call(workshop, "produce_fetch")
		var working: bool = false
		var carrier: String = _production_carrier_of(worker, input_item, input_count)
		if worker != "" and carrier == worker:
			working = worker_active.call(worker)
		var state := Status.new()
		if complete:
			if not enabled:
				state.label = "order off"
			elif input_item == "" or input_count <= 0:
				state.label = "no recipe"
			elif not str(power_block.call(workshop, type_id)).is_empty():
				state.label = "Workshop needs power"
			elif carrier != "":
				# `is_working()` is false while the carrier is still walking, so
				# this distinguishes "carrying to the bench" from "at the bench".
				state.label = "working" if working else "carrying input"
			elif fetching != "":
				state.label = "fetching input"
			elif worker != "":
				state.label = "waiting for worker"
			else:
				_idle_status(state, workshop, recipe, input_item, input_count, only_id == workshop)
		var row := {
			"id": workshop,
			"type": type_id,
			"recipe": recipe,
			"remaining": colony.call("production_remaining", workshop),
			"enabled": enabled,
			"complete": complete,
			"status": state.label,
			"worker": worker,
			"working": working,
			"fetching": fetching,
			"carrier": carrier,
			"input_item": input_item,
			"input_count": input_count,
			"input_free": state.free,
			"input_stored": int(colony.call("storage_total_all", input_item)) if input_item != "" else 0,
			"output_item": RecipeTypesScript.output_item(recipe),
			"output_count": RecipeTypesScript.output_count(recipe),
			"progress": float(colony.call("production_progress", workshop)),
			"seconds": float(colony.call("production_seconds", workshop)),
			"fraction": float(colony.call("production_fraction", workshop)),
		}
		if not state.reason.is_empty():
			row["input_wait_reason"] = state.reason
		# A named single serving holds the existing claim but does not turn
		# on the public bill. Never use its transient progress as bill progress.
		if complete and type_id == BuildingTypesScript.TYPE_WOOD_COOKSTOVE and not enabled:
			var meal: Dictionary = personal_meal.call(workshop)
			if not meal.is_empty():
				var resident: String = meal["id"]
				var stage := ""
				if working and worker == resident:
					stage = "working"
				elif fetching == resident:
					stage = "fetching input"
				elif carrier == resident:
					stage = "carrying input"
				row["personal_meal"] = {
					"name": meal["name"],
					"status": stage,
					"progress": float(_auto_assignments[resident].get("selected_meal_progress", 0.0)),
					"seconds": row["seconds"],
				}
		out.append(row)
	return out


func _idle_status(state: Status, workshop: String, recipe: String, input_item: String,
		input_count: int, focused: bool) -> void:
	# Only the shortfall must be available in storage. Keep cargo
	# out of both warehouse counts and leave routes to dispatch.
	if demand == null:
		residents = eligible_residents.call()
		demand = MaterialDemand.new(colony, _auto_assignments, _manual_blueprint_deliveries)
	var supply := ProductionInput.choose_carrier(demand, work_settings, residents,
		input_item, input_count, _auto_assignments)
	if supply.missing > 0:
		state.free = available_stock.call(input_item, input_count)
	state.label = "waiting for worker" if supply.missing == 0 or state.free >= supply.missing else "waiting for input"
	# Only a focused workshop report checks marked ground. The colony-wide
	# HUD projection keeps its existing warehouse-only loop and cost.
	if state.label == "waiting for input" and focused and supply.carrier.is_empty():
		var fact: String = focused_input.call(workshop, recipe, input_item, input_count)
		if fact == "ground_available":
			state.label = "waiting for worker"
		elif fact == "off_duty_carrier":
			state.reason = fact


## The colonist assigned to the produce leg who is actually carrying this
## workshop's input. Cargo is a durable ledger, so it is the authority here;
## the work assignment tells us which workshop that load belongs to.
func _production_carrier_of(worker: String, input_item: String, input_count: int) -> String:
	if worker == "" or input_item == "" or input_count <= 0 or colony == null:
		return ""
	var cargo: Dictionary = colony.call("cargo_of", worker)
	if str(cargo.get("item_type_id", "")) != input_item:
		return ""
	if int(cargo.get("count", 0)) < input_count:
		return ""
	return worker
