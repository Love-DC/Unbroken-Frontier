extends RefCounted

## One synchronous work callback. Read the worker and trip at arrival and
## discard the cycle before returning to the simulation loop.
const WorkLifecycle := preload("res://scripts/world/work_lifecycle.gd")

var worker: Node
var id: String
var tile: Vector2i
var colony: Object
var scheduler: Object
var jobs: WorkLifecycle
var fault: String


func _init(actor: Node, target: Vector2i, ledger: Object, claims: Object, orders: WorkLifecycle,
		transfer_fault := "") -> void:
	worker = actor
	id = str(actor.get("stable_id"))
	tile = target
	colony = ledger
	scheduler = claims
	jobs = orders
	fault = transfer_fault


static func accepts(actor: Node, target: Vector2i) -> bool:
	return is_instance_valid(actor) and actor.has_work_target and actor.work_tile == target


static func pickup_key(tile: Vector2i) -> String:
	return "pickup:%d,%d" % [tile.x, tile.y]


static func adjacent(here: Vector2i, target: Vector2i) -> bool:
	var delta := here - target
	return maxi(absi(delta.x), absi(delta.y)) == 1


func in_reach(target: Vector2i) -> bool:
	var here: Vector2i = worker.call("world_tile")
	return here == target or adjacent(here, target)


func manual() -> bool:
	return str(worker.get("work_source")) == "manual"


func assignment() -> Dictionary:
	return jobs.assignments.get(id, {})


func fail(reason: String, charge := true) -> void:
	jobs.fail(colony, scheduler, worker, reason, charge)


func release_auto(reason := "") -> void:
	jobs.release_auto(colony, scheduler, worker, reason)


func release_manual() -> void:
	jobs.release_manual(scheduler, id)


func note(reason: String) -> void:
	jobs.note(id, reason)
