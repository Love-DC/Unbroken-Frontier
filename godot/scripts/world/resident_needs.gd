extends RefCounted

## Scene residents remain in their original order. Durable food, energy and
## health always belong to the supplied colony, including during preflight.
const WorkLifecycle := preload("res://scripts/world/work_lifecycle.gd")

var actors: Array
var _jobs: WorkLifecycle


func _init(roster: Array, jobs: WorkLifecycle) -> void:
	actors = roster
	_jobs = jobs


## Stable ids in scene order. This order is only used to *report*; scheduling
## sorts by priority first (see WorkDispatch.ordered_workers), never by array position.
func stable_ids() -> Array:
	var ids: Array = []
	for colonist in actors:
		var c: Object = colonist as Object
		var id: String = str(c.get("stable_id"))
		if id == "":
			id = str(c.call("resolve_stable_id"))
		ids.append(id)
	return ids


func living_ids(colony: Object) -> Array:
	var ids: Array = []
	for id_value in stable_ids():
		var id: String = str(id_value)
		if colony == null or not colony.has_method("is_alive") \
				or bool(colony.call("is_alive", id)):
			ids.append(id)
	return ids


func actor_by_id(colonist_id: String) -> Object:
	for colonist in actors:
		if str((colonist as Object).get("stable_id")) == colonist_id:
			return colonist as Object
	return null


## Ids used by more than one colonist. A duplicate identity would let two
## colonists share one work policy and one reservation, so dispatch refuses to
## run at all instead of silently merging or guessing.
func duplicate_ids() -> Array:
	var seen: Dictionary = {}
	var duplicates: Dictionary = {}
	for id in stable_ids():
		var key: String = str(id)
		if seen.has(key):
			duplicates[key] = true
		seen[key] = true
	var out: Array = duplicates.keys()
	out.sort()
	return out


## Validate a colony's persisted food ledger against this scene and give every
## current colonist a value when the save predates the food channel. Returns ""
## on success, otherwise the reason a world must not be started.
func _prepare_food(target_colony: Object, ids: Array) -> String:
	if target_colony == null or not target_colony.has_method("ensure_food_values"):
		return "colony state has no food ledger"
	if target_colony.has_method("validate_food_holders"):
		var error: String = str(target_colony.call("validate_food_holders", ids))
		if error != "":
			return "colony food is invalid: " + error
	target_colony.call("ensure_food_values", ids)
	return ""


## Validate a colony's persisted energy ledger against this scene and give every
## current colonist a value when the save predates the energy channel. Exactly
## the food contract, one channel later: an unknown holder is corruption, a
## missing value is a migration.
func _prepare_energy(target_colony: Object, ids: Array) -> String:
	if target_colony == null or not target_colony.has_method("ensure_energy_values"):
		return "colony state has no energy ledger"
	if target_colony.has_method("validate_energy_holders"):
		var error: String = str(target_colony.call("validate_energy_holders", ids))
		if error != "":
			return "colony energy is invalid: " + error
	target_colony.call("ensure_energy_values", ids)
	return ""


## Validate and complete the detached target ledger only. In particular, do
## not move, incapacitate, or release claims on any live actor during preflight.
func prepare(target_colony: Object) -> String:
	# Until dynamic actor restoration lands, the registry records only the
	# existing scene members. Never silently ignore an added resident.
	var scene_ids: Array = stable_ids()
	for member_id in target_colony.call("population_ids"):
		if not scene_ids.has(member_id):
			return "population member has no runtime actor: " + str(member_id)
	for actor_id in scene_ids:
		var actor: Object = actor_by_id(str(actor_id))
		var name: String = str(actor.get("display_name")) if actor != null else str(actor_id)
		if name.strip_edges().is_empty() or name == "Colonist":
			name = str(actor_id)
		if not bool(target_colony.call("ensure_founder_identity", str(actor_id), name)):
			return "could not register founder " + str(actor_id)
	var food_error: String = _prepare_food(target_colony, scene_ids)
	if food_error != "":
		return food_error
	var energy_error: String = _prepare_energy(target_colony, scene_ids)
	if energy_error != "":
		return energy_error
	if not target_colony.has_method("ensure_health_values"):
		return "colony state has no health ledger"
	if target_colony.has_method("validate_health_holders"):
		var health_error: String = str(target_colony.call("validate_health_holders", scene_ids))
		if health_error != "":
			return "colony health is invalid: " + health_error
	target_colony.call("ensure_health_values", scene_ids)
	return ""


## Synchronize actors only once the target colony has been adopted.
func adopt(colony: Object, on_death: Callable) -> void:
	for id_value in stable_ids():
		var id: String = str(id_value)
		var actor: Object = actor_by_id(id)
		if not bool(colony.call("is_alive", id)):
			on_death.call(id)
		elif actor != null and is_instance_valid(actor):
			actor.call("set_incapacitated", false)


## Common damage entry for threat systems. ColonyState owns the value and death
## transition; the caller reacts to the death before the next simulation step.
func damage(colony: Object, colonist_id: String, amount: float, on_death: Callable) -> float:
	if colony == null or not colony.has_method("apply_damage"):
		return 0.0
	var applied: float = float(colony.call("apply_damage", colonist_id, amount))
	if applied > 0.0 and not bool(colony.call("is_alive", colonist_id)):
		on_death.call(colonist_id)
	return applied


func advance_food(colony: Object, scheduler: Object, sim_delta: float, starved: Callable) -> void:
	if colony == null or not colony.has_method("advance_food"):
		return
	# Health uses the same simulation step and the pre-drain food value.
	for actor_id_v in living_ids(colony):
		var actor_id: String = str(actor_id_v)
		var actor: Object = actor_by_id(actor_id)
		if actor == null:
			continue
		var change: float = float(colony.call("advance_survival_health", actor_id, sim_delta, bool(actor.get("is_resting"))))
		if change < 0.0 and not bool(colony.call("is_alive", actor_id)):
			starved.call(actor_id)
	colony.call("advance_food", sim_delta, living_ids(colony))
	for colonist in actors:
		var c: Object = colonist as Object
		if c == null or not is_instance_valid(c):
			continue
		var id: String = str(c.get("stable_id"))
		if colony.has_method("is_alive") and not bool(colony.call("is_alive", id)):
			continue
		if not bool(colony.call("should_seek_food", id)):
			continue
		if str(c.get("work_kind")) in ["eat", "emergency_forage"]:
			continue
		# Automatic work yields to an urgent need. A player's direct command is
		# left alone: the existing direct-command contract is unchanged here.
		if bool(c.get("has_work_target")) and str(c.get("work_source")) == "auto":
			c.call("stop")
			_jobs.release_auto(colony, scheduler, c, "food needed")
			_jobs.note(id, "looking for food")


func incapacitate(colony: Object, scheduler: Object, colonist_id: String) -> bool:
	var colonist: Object = actor_by_id(colonist_id)
	if colonist == null or not is_instance_valid(colonist):
		return false
	if colonist.has_method("stop_rest"):
		colonist.call("stop_rest")
	colonist.call("set_incapacitated", true)
	_jobs.release_auto_by_id(colony, scheduler, colonist_id, "")
	_jobs.release_manual(scheduler, colonist_id)
	_jobs.note(colonist_id, "dead")
	return true
