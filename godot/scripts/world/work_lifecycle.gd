extends RefCounted

## Runtime orders for one colony scene. The active scheduler is the only
## reservation table. These maps describe what to release when a trip ends.
## The colony and scheduler are passed at each transition because both can
## be replaced during a slot switch.
const WorkExecution := preload("res://scripts/world/work_execution.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")
const Food := preload("res://scripts/world/food_config.gd")
const WorkSettings := preload("res://scripts/world/work_settings.gd")
const WorkshopOrders := preload("res://scripts/world/workshop_orders.gd")

var assignments: Dictionary = {}
var manual_claims: Dictionary = {}
var manual_next_chop: Dictionary = {}
var manual_farm_seed_fetches: Dictionary = {}
var manual_carry_harvest: Dictionary = {}
var manual_blueprint_deliveries: Dictionary = {}
var manual_pantry_deposits: Dictionary = {}
var manual_priority_wood_hauls: Dictionary = {}
var manual_meal_pickups: Dictionary = {}
var manual_ingredient_pickups: Dictionary = {}
var retrieve_orders: Dictionary = {}
var food_targets: Dictionary = {}
var failed_targets: Dictionary = {}
var notes: Dictionary = {}
var _history: Array = []

var _actor: Callable
var _time: Callable
var _refresh_visible: Callable


func _init(actor_by_id: Callable, now: Callable, refresh_visible: Callable) -> void:
	_actor = actor_by_id
	_time = now
	_refresh_visible = refresh_visible


func clear_claims(scheduler: Object) -> void:
	if scheduler != null:
		scheduler.call("reset")
	assignments.clear()
	manual_claims.clear()
	manual_farm_seed_fetches.clear()
	manual_carry_harvest.clear()
	manual_blueprint_deliveries.clear()
	manual_pantry_deposits.clear()
	manual_priority_wood_hauls.clear()
	manual_meal_pickups.clear()
	manual_ingredient_pickups.clear()
	retrieve_orders.clear()
	food_targets.clear()
	notes.clear()


func reset(scheduler: Object) -> void:
	clear_claims(scheduler)
	manual_next_chop.clear()
	failed_targets.clear()
	_history.clear()


func assign(colony: Object, scheduler: Object, colonist: Object, colonist_id: String,
		sample: Dictionary, path_budget: int) -> bool:
	var ground_pickup := str(sample.get("ground_pickup", ""))
	var started := WorkExecution.start(scheduler, colonist_id, sample, ground_pickup,
		Callable(colonist, "command_work_path"), path_budget)
	if started != WorkExecution.Start.ACCEPTED:
		if started == WorkExecution.Start.REJECTED:
			note(colonist_id, "command rejected: %s" % str(colonist.get("path_failure")))
		return false
	assignments[colonist_id] = WorkExecution.assignment(sample, ground_pickup)
	if colony != null and sample.get("job") == WorkSettings.JOB_PRODUCTION:
		assignments[colonist_id]["work_recipe"] = colony.production_recipe_of(str(sample.building))
	notes.erase(colonist_id)
	colonist.set("auto_note", "")
	return true


func assign_meal(scheduler: Object, colonist: Object, colonist_id: String,
		sample: Dictionary, sleeping_bed: Callable, path_budget: int) -> bool:
	var key: String = str(sample.get("key", ""))
	var tile: Vector2i = sample.get("tile", Vector2i.ZERO)
	var plan: Dictionary = sample.get("plan", {})
	if key == "" or not bool(plan.get("ok", false)):
		return false
	if not bool(scheduler.call("claim", key, colonist_id)):
		return false
	var approach: Vector2i = plan.get("goal", tile)
	var final_pos: Vector2 = Grid.tile_center_world(approach)
	var interrupted_rest := bool(colonist.get("is_resting")) or bool(sample.get("resume_rest", false))
	var rest_bed := str(sample.get("rest_bed", sleeping_bed.call(colonist)))
	var ok: bool = bool(colonist.call("command_work_path", plan.get("path", []), final_pos,
		approach, "eat", tile, "", "", path_budget, "auto"))
	if not ok:
		scheduler.call("release", key, colonist_id)
		return false
	assignments[colonist_id] = {"key": key, "job": "eat", "tile": tile,
		"cost": float(sample.get("cost", 0.0))}
	food_targets[colonist_id] = {"key": key, "tile": tile, "storage": str(sample.get("storage", "")),
		"food_item": str(sample.get("food_item", Food.FOOD_ITEM_ID)), "carried": bool(sample.get("carried", false)),
		"resume_rest": interrupted_rest, "rest_bed": rest_bed,
		"cargo_identity": str(sample.get("cargo_identity", ""))}
	notes.erase(colonist_id)
	colonist.set("auto_note", "")
	return true


func key_of(colonist: Object) -> String:
	var assignment: Variant = assignments.get(str(colonist.get("stable_id")), null)
	if assignment == null:
		return ""
	return str((assignment as Dictionary).get("key", ""))


static func seed_source_key(trip: Dictionary) -> String:
	return str(trip.get("plant_key", trip.get("ground_key", "")))


func release_auto_by_id(colony: Object, scheduler: Object, colonist_id: String, key: String) -> bool:
	if colonist_id == "":
		return false
	var released: bool = false
	var trip: Dictionary = assignments.get(colonist_id, {})
	if scheduler != null and str(trip.get("key", "")).begins_with("produce:"):
		if key != "" and key != trip.key:
			return false
		released = WorkshopOrders.release(colony, scheduler, trip, colonist_id)
	elif scheduler != null:
		if key != "":
			released = bool(scheduler.call("release", key, colonist_id))
		if int(scheduler.call("release_all_for", colonist_id)) > 0:
			released = true
	assignments.erase(colonist_id)
	food_targets.erase(colonist_id)
	return released


func release_auto(colony: Object, scheduler: Object, colonist: Object, reason: String = "") -> bool:
	if colonist == null:
		return false
	var id: String = str(colonist.get("stable_id"))
	var assignment: Variant = assignments.get(id, null)
	if assignment == null:
		return false
	var key: String = str((assignment as Dictionary).get("key", ""))
	var released: bool = release_auto_by_id(colony, scheduler, id, key)
	if reason != "":
		note(id, reason)
	return released


## Reserve `key` for a manual order. The player outranks an *automatic*
## reservation on the same target (that colonist is stopped and released), but
## two manual orders may never share one target: the existing manual holder
## keeps it and the new order is refused before any command is issued.
func claim_manual(colony: Object, scheduler: Object, colonist_id: String, key: String) -> bool:
	if scheduler == null or colonist_id == "" or key == "":
		return false
	if colony != null and colony.has_method("is_alive") \
			and not bool(colony.call("is_alive", colonist_id)):
		return false
	var owner: String = str(scheduler.call("owner_of", key))
	if owner != "" and owner != colonist_id:
		if manual_claims.has(owner):
			return false
		var other: Object = _actor.call(owner)
		if other != null and is_instance_valid(other):
			# `stop()` and not `cancel_work()`: the preempted colonist may still
			# be walking to a target it no longer owns, and stopping only the
			# work would leave it marching to an abandoned job.
			other.call("stop")
		if assignments.has(owner):
			release_auto(colony, scheduler, other, "manual order from %s took the target" % colonist_id)
		else:
			scheduler.call("release", key, owner)
		note(owner, "manual order from %s took the target" % colonist_id)
	release_manual(scheduler, colonist_id)
	if not bool(scheduler.call("claim", key, colonist_id)):
		return false
	manual_claims[colonist_id] = key
	return true


func release_manual(scheduler: Object, colonist_id: String) -> bool:
	if colonist_id == "":
		return false
	var key: String = str(manual_claims.get(colonist_id, ""))
	manual_claims.erase(colonist_id)
	manual_next_chop.erase(colonist_id)
	var seed := seed_source_key(manual_farm_seed_fetches.get(colonist_id, {}))
	if not seed.is_empty() and scheduler != null:
		scheduler.call("release", seed, colonist_id)
	manual_farm_seed_fetches.erase(colonist_id)
	manual_carry_harvest.erase(colonist_id)
	manual_blueprint_deliveries.erase(colonist_id)
	manual_pantry_deposits.erase(colonist_id)
	manual_priority_wood_hauls.erase(colonist_id)
	manual_meal_pickups.erase(colonist_id)
	manual_ingredient_pickups.erase(colonist_id)
	retrieve_orders.erase(colonist_id)
	if key == "" or scheduler == null:
		return false
	return bool(scheduler.call("release", key, colonist_id))


## Cancel a work target that could not commit. The reason is recorded for the
## HUD, the automatic reservation is dropped, and the target is charged one
## failure so a permanently stale memory cannot re-trigger the same cycle.
##
## `charge` is false for a refusal that is known to be transient: a transfer
## that was rejected (not a world that changed) leaves every ledger exactly as it
## was, so the order is allowed to try again instead of being given up on after
## two passes. A production order that gives up would silently stop working while
## the HUD still says it is on.
func fail(colony: Object, scheduler: Object, colonist: Object, reason: String, charge: bool = true) -> void:
	manual_next_chop.erase(str(colonist.get("stable_id")))
	var key: String = key_of(colonist)
	var trip: Dictionary = assignments.get(str(colonist.get("stable_id")), {})
	if key.is_empty():
		release_manual(scheduler, str(colonist.get("stable_id")))
	if key != "" and charge and not bool(trip.get("selected_meal", false)):
		failed_targets[key] = int(failed_targets.get(key, 0)) + 1
	# Repaint/refresh the memory while the colonist is standing next to the tile:
	# if the remembered ore was stale, this is what makes the next pass agree
	# with the world instead of repeating the same doomed assignment.
	_refresh_visible.call()
	# A failed trip may still be walking. Clear that route with the job,
	# otherwise the dispatcher sees a busy worker walking to a released source.
	colonist.call("stop")
	if key != "":
		release_auto(colony, scheduler, colonist, reason)
	else:
		# A manual order has no automatic assignment to release, but the player
		# still needs to see why the ordered work stopped.
		note(str(colonist.get("stable_id")), reason)


## True when a reserved key can no longer be honoured by the remembered world.
## Only mining keys can expire this way; a research key is validated against the
## live colony state at commit time instead.
func _assignment_went_stale(remembered_ore: Callable, key: String) -> bool:
	if not key.begins_with("mine:"):
		return false
	var parts: PackedStringArray = key.substr(5).split(",")
	if parts.size() != 2:
		return false
	var tile := Vector2i(int(parts[0]), int(parts[1]))
	if not remembered_ore.is_valid():
		return false
	var memory: Dictionary = remembered_ore.call(tile)
	return int(memory.get("ore_id", 0)) <= 0 or int(memory.get("ore_remaining", 0)) <= 0


func _take_abort_reason(colonist_id: String) -> String:
	var colonist: Object = _actor.call(colonist_id)
	if colonist == null or not colonist.has_method("take_abort_reason"):
		return ""
	return str(colonist.call("take_abort_reason"))


## Manual reservations are released the moment the colonist no longer performs
## the ordered work, which covers completion, cancellation, a new command and a
## manual target that was replaced by a player move.
func release_finished_manual_claims(scheduler: Object) -> void:
	if manual_claims.is_empty():
		return
	var done: Array = []
	for id in manual_claims.keys():
		var colonist: Object = _actor.call(str(id))
		if colonist == null or not is_instance_valid(colonist):
			done.append(str(id))
			continue
		if not bool(colonist.get("has_work_target")) or str(colonist.get("work_source")) != "manual":
			done.append(str(id))
	for id in done:
		var colonist_id: String = str(id)
		# A manual order ends exactly like an automatic one: when the colonist
		# stopped itself because its path could not be re-planned, that
		# navigation reason is the only explanation the player gets. Consume it
		# here as well, otherwise the HUD falls back to a generic line and the
		# manual case looks like it failed for no reason.
		var abort_reason: String = _take_abort_reason(colonist_id)
		release_manual(scheduler, colonist_id)
		if abort_reason != "":
			note(colonist_id, "work stopped: " + abort_reason)


## Release the reservation of every colonist that no longer holds its work
## target. This single place covers depletion, a finished research node, a
## demolished bench, a manual command and a cancelled command, so none of those
## paths can leak a claim.
func reconcile(colony: Object, scheduler: Object, remembered_ore: Callable) -> void:
	if assignments.is_empty() and manual_claims.is_empty():
		return
	var finished: Array = []
	var stale: Array = []
	for id in assignments.keys():
		var colonist: Object = _actor.call(str(id))
		if colonist == null or not is_instance_valid(colonist):
			finished.append(str(id))
			continue
		if not bool(colonist.get("has_work_target")):
			finished.append(str(id))
			continue
		var assignment: Dictionary = assignments.get(id, {})
		if _assignment_went_stale(remembered_ore, str(assignment.get("key", ""))):
			stale.append(str(id))
	# A stale mining target is dropped *before* the colonist arrives: the
	# remembered index is the only source the scheduler trusts, so it is also
	# the only source allowed to revoke a target. Charging the failure here is
	# what keeps the same dead key from being re-claimed on the next pass.
	for id in stale:
		var stale_colonist: Object = _actor.call(str(id))
		if stale_colonist != null:
			fail(colony, scheduler, stale_colonist, "ore target is no longer minable: memory refreshed")
	for id in finished:
		var assignment: Dictionary = assignments.get(id, {})
		var abort_reason: String = _take_abort_reason(id)
		release_auto_by_id(colony, scheduler, id, str(assignment.get("key", "")))
		if abort_reason != "":
			# The colonist stopped itself (a path that could not be re-planned).
			# Keep the navigation reason: "work target ended" would hide why.
			note(id, "work stopped: " + abort_reason)
		elif not notes.has(id):
			note(id, "work target ended")
	release_finished_manual_claims(scheduler)


func note(colonist_id: String, text: String) -> void:
	if colonist_id == "":
		return
	if text == "":
		notes.erase(colonist_id)
		return
	notes[colonist_id] = text
	_history.append({"id": colonist_id, "text": text, "t": _time.call()})
	if _history.size() > 512:
		_history.pop_front()
	var colonist: Object = _actor.call(colonist_id)
	if colonist != null:
		colonist.set("auto_note", text)


## Read-only reason log. `colonist_id` "" returns every entry.
func history(colonist_id: String = "") -> Array:
	if colonist_id == "":
		return _history.duplicate(true)
	var out: Array = []
	for entry in _history:
		if str((entry as Dictionary).get("id", "")) == colonist_id:
			out.append((entry as Dictionary).duplicate(true))
	return out
