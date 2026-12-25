extends SceneTree

const Colony := preload("res://scripts/world/colony_state.gd")
const Jobs := preload("res://scripts/world/work_settings.gd")
const Demand := preload("res://scripts/world/material_demand.gd")
const InputChoice := preload("res://scripts/world/production_input.gd")
const Execution := preload("res://scripts/world/work_execution.gd")
const LOG := "wood.log"

func _initialize() -> void:
	var failures := check_carriers()
	print("PRODUCTION_CARRIER_COMMITMENT failures: ", failures)
	quit(int(not failures.is_empty()))

func check_carriers() -> Array:
	var colony := Colony.new()
	var jobs := Jobs.new()
	var automatic := {}
	var manual := {}
	var ids := ["A", "B"]
	for id: String in ids:
		jobs.assign(id, jobs.create_profile(id))
		jobs.set_priority(id, Jobs.JOB_PRODUCTION, 1)
	colony.add_cargo("A", LOG, 1)
	var order := {"actor_id": "A", "building_id": "wall", "item": LOG,
		"count": 1, "cargo_id": colony.cargo_of("A").cargo_id}
	var failures := []
	var expect := func(label: String, id: String) -> void:
		var demand := Demand.new(colony, automatic, manual)
		var got := InputChoice.choose_carrier(demand, jobs, ids, LOG, 1, automatic)
		if got.carrier != id or got.missing != int(id.is_empty()):
			failures.append(label)
	expect.call("idle backpack", "A")
	manual["A"] = order
	expect.call("manual wall delivery", "")
	colony.add_cargo("B", LOG, 1)
	expect.call("second uncommitted carrier", "B")
	colony.remove_cargo("B", 1)
	expect.call("second stack removed", "")
	manual.erase("A")
	expect.call("manual commitment released", "A")
	automatic["A"] = Execution.assignment({"key": "wall-job", "job": Jobs.JOB_HAULING,
		"delivery": order}, "")
	expect.call("accepted automatic wall delivery", "")
	automatic["A"] = Execution.assignment({"key": "ore-job", "job": Jobs.JOB_MINING}, "")
	expect.call("unrelated work does not promise cargo", "A")
	if colony.cargo_of("A").get("cargo_id") != order.cargo_id or colony.cargo_of("A").count != 1:
		failures.append("read-only choice changed A's stack")
	return failures
