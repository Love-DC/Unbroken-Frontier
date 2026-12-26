extends RefCounted

## Transient rest decisions. The colony owns needs and completed beds, while
## this routine remembers interrupted choices and the last recovery recipients.
const BedSearch := preload("res://scripts/world/bed_search.gd")
const BuildingTypesScript := preload("res://scripts/world/building_types.gd")
const ColonyStateScript := preload("res://scripts/world/colony_state.gd")
const ExplorationScript := preload("res://scripts/world/exploration_state.gd")
const RecoveryHealthScript := preload("res://scripts/world/health_config.gd")
const ResidentNeeds := preload("res://scripts/world/resident_needs.gd")
const ResidentReport := preload("res://scripts/world/resident_report.gd")
const WorkLifecycle := preload("res://scripts/world/work_lifecycle.gd")
const WorkRoutes := preload("res://scripts/world/work_routes.gd")

const CHOSEN_BED_TRAVEL := ResidentReport.CHOSEN_BED_TRAVEL
const RECOVERY_BED_TRAVEL := ResidentReport.RECOVERY_BED_TRAVEL
const RECOVERY_BED_REST := "chosen_recovery_bed_rest"
const CHOSEN_GROUND_REST_TRAVEL := "chosen_ground_rest_travel"

var resume_after_food: Dictionary = {}
var recovering_by_bed: Dictionary = {}
var _chosen_bed_ticket := 0
var _needs: ResidentNeeds
var _jobs: WorkLifecycle
var _routes: WorkRoutes
var _move_budget: int
var _threat: Callable
var _spot_open: Callable


func _init(needs: ResidentNeeds, jobs: WorkLifecycle, routes: WorkRoutes,
		move_budget: int, visible_threat: Callable, spot_open: Callable) -> void:
	_needs = needs
	_jobs = jobs
	_routes = routes
	_move_budget = move_budget
	_threat = visible_threat
	_spot_open = spot_open


func reset() -> void:
	resume_after_food.clear()
	recovering_by_bed.clear()


func forget_bed(id: String) -> void:
	resume_after_food.erase(id)


func evaluate(colony: Object, scheduler: Object, combat_orders: Dictionary, no_route: Callable) -> void:
	for colonist in _needs.actors:
		var c: Object = colonist as Object
		if c == null or not is_instance_valid(c):
			continue
		var id: String = str(c.get("stable_id"))
		if colony != null and colony.has_method("is_alive") \
				and not bool(colony.call("is_alive", id)):
			c.call("stop_rest")
			continue
		if combat_orders.has(id):
			continue
		var rest_source := str(c.get("work_source"))
		if rest_source == CHOSEN_GROUND_REST_TRAVEL:
			_advance_ground_rest_trip(colony, c, id)
			continue
		if rest_source in [RECOVERY_BED_TRAVEL, RECOVERY_BED_REST]:
			_advance_recovery_bed(colony, c, id, rest_source == RECOVERY_BED_REST)
			continue
		if rest_source in ["rest_travel", CHOSEN_BED_TRAVEL]:
			if _advance_bed_trip(colony, c, id, rest_source, no_route):
				continue
		if bool(c.get("is_resting")):
			if bool(colony.call("should_end_rest", id)):
				_end_rest(c)
			continue
		if not bool(colony.call("should_rest", id)):
			continue
		# A player's direct order outranks the rest need, and an eat cycle that
		# is already running outranks it too. Neither is interrupted here.
		if manual_command_active(c):
			continue
		if bool(c.get("has_work_target")) and str(c.get("work_kind")) in ["eat", "emergency_forage"]:
			continue
		start(colony, scheduler, c)


## False lets a cancelled walk fall through to the ordinary rest threshold.
func _advance_bed_trip(colony: Object, c: Object, id: String, rest_source: String, no_route: Callable) -> bool:
	if bool(c.get("has_move_target")):
		var goal: Vector2i = c.get("path_goal_tile")
		var bed := BedSearch.completed_id(colony, goal)
		if not bed.is_empty() and not bool(colony.call("should_seek_food", id)):
			return true
		if not bed.is_empty() and rest_source == CHOSEN_BED_TRAVEL:
			resume_after_food[id] = bed
		c.call("stop")
		return false
	# A failed explicit trip is not permission to sleep on the ground.
	# The automatic case keeps its current fallback; an explicit case
	# can return to ordinary auto-rest on the next evaluation if tired.
	if rest_source == CHOSEN_BED_TRAVEL and not str(c.get("path_failure")).is_empty():
		c.call("stop")
		_jobs.note(id, "")
		no_route.call(c)
		return true
	var failed_goal: Variant = null
	if rest_source == "rest_travel" and not str(c.get("path_failure")).is_empty():
		failed_goal = c.get("path_goal_tile")
	c.call("stop")
	# A blocked automatic trip can still have another reachable bed.
	# Skip the failed destination for this check only; keep its preference.
	if failed_goal != null and not bool(colony.call("should_seek_food", id)) \
			and _try_walk_to_bed(colony, c, failed_goal):
		_jobs.note(id, "Going to bed")
		return true
	c.call("start_rest")
	_jobs.note(id, "")
	return true


func advance_energy(colony: Object, scheduler: Object, sim_delta: float,
		combat_orders: Dictionary, no_route: Callable) -> void:
	if colony == null or not colony.has_method("advance_energy"):
		return
	# One step for the whole colony, then one decision per colonist on the value
	# that step produced. A colonist that crosses the threshold this frame starts
	# (or ends) resting in that same frame, so the HUD never shows "25% and
	# working" for a frame after the decision should have been made.
	recovering_by_bed = live_bed_recovery(colony)
	var sheltered_sleepers: Array = []
	var floored_sleepers: Array = []
	for bed: String in recovering_by_bed:
		var grade := int(colony.call("bed_room_comfort", bed))
		if grade >= ColonyStateScript.BedRoomComfort.SHELTERED:
			var resident: String = str(recovering_by_bed[bed])
			sheltered_sleepers.append(resident)
			if grade == ColonyStateScript.BedRoomComfort.FLOORED:
				floored_sleepers.append(resident)
	colony.call("advance_energy", sim_delta, _resting_ids(), _needs.living_ids(colony),
		recovering_by_bed.values(), sheltered_sleepers, floored_sleepers)
	evaluate(colony, scheduler, combat_orders, no_route)


func _resting_ids() -> Array:
	var out: Array = []
	for colonist in _needs.actors:
		var c: Object = colonist as Object
		if c != null and is_instance_valid(c) and bool(c.get("is_resting")):
			out.append(str(c.get("stable_id")))
	return out


static func manual_command_active(colonist: Object) -> bool:
	if str(colonist.get("work_source")) != "manual":
		return false
	return bool(colonist.get("has_move_target")) or bool(colonist.get("has_work_target"))


func start(colony: Object, scheduler: Object, colonist: Object) -> void:
	var id: String = str(colonist.get("stable_id"))
	# A tired resident can rest in place while waiting for reachable food.
	# That fallback must not forget the bed chosen before the meal.
	if not bool(colony.call("should_seek_food", id)):
		resume_after_food.erase(id)
	var key: String = _jobs.key_of(colonist)
	if key != "":
		_jobs.release_auto_by_id(colony, scheduler, id, key)
	_jobs.release_manual(scheduler, id)
	colonist.call("stop")
	if not bool(colony.call("should_seek_food", id)) and _try_walk_to_bed(colony, colonist):
		_jobs.note(id, "Going to bed")
		return
	colonist.call("start_rest")
	# Resting is a state, not a failure: the HUD reads it from `resting`, and a
	# stale "work target ended" line would read as if something went wrong.
	_jobs.note(id, "")


func live_bed_recovery(colony: Object) -> Dictionary:
	return BedSearch.recovering(colony, _needs.actors, recovering_by_bed)


func occupied_tiles(colony: Object, actor: Object, physically_occupied: Variant = null) -> Dictionary:
	var occupied: Dictionary = {}
	for other in _needs.actors:
		if other == actor or not is_instance_valid(other) \
				or not bool(colony.call("is_alive", str(other.get("stable_id")))):
			continue
		var other_tile: Vector2i = other.call("world_tile")
		occupied[other_tile] = true
		if physically_occupied is Dictionary:
			physically_occupied[other_tile] = true
		if str(other.get("work_source")) in ["rest_travel", CHOSEN_BED_TRAVEL, RECOVERY_BED_TRAVEL] \
				and bool(other.get("has_move_target")):
			occupied[other.get("path_goal_tile")] = true
	return occupied


func _try_walk_to_bed(colony: Object, actor: Object, skip_tile: Variant = null) -> bool:
	return BedSearch.try_walk(colony, actor, occupied_tiles(colony, actor), skip_tile, _routes, _move_budget)


func can_recover(colony: Object, id: String) -> bool:
	return not id.is_empty() and bool(colony.call("is_alive", id)) \
		and float(colony.call("health_value", id)) < RecoveryHealthScript.MAX_HEALTH \
		and float(colony.call("food_value", id)) > RecoveryHealthScript.RECOVERY_MIN_FOOD


func stop_recovery_bed(actor: Object, id: String) -> void:
	actor.remove_meta("selected_recovery_bed")
	actor.call("stop")
	_jobs.note(id, "")


func _advance_recovery_bed(colony: Object, actor: Object, id: String, resting: bool) -> void:
	var bed := str(actor.get_meta("selected_recovery_bed", ""))
	var destination: Vector2i = colony.call("building_origin", bed)
	var here: Vector2i = actor.call("world_tile")
	if not can_recover(colony, id) or bed.is_empty() or BedSearch.completed_id(colony, destination) != bed \
			or _threat.call(here) \
			or not str(actor.get("path_failure")).is_empty():
		stop_recovery_bed(actor, id)
	elif resting:
		# Unlike ordinary bed rest, reaching the normal energy stop level is
		# not the end condition for this explicit injury recovery order.
		if not bool(actor.get("is_resting")) or here != destination:
			stop_recovery_bed(actor, id)
	elif not bool(actor.get("has_move_target")):
		if here != destination or occupied_tiles(colony, actor).has(destination):
			stop_recovery_bed(actor, id)
		else:
			actor.call("start_rest")
			actor.set("work_source", RECOVERY_BED_REST)
			_jobs.note(id, "")


func _mark_chosen_bed_trip(actor: Object, recovery: bool = false) -> void:
	_chosen_bed_ticket += 1
	actor.set_meta("chosen_bed_ticket", _chosen_bed_ticket)
	actor.set("work_source", RECOVERY_BED_TRAVEL if recovery else CHOSEN_BED_TRAVEL)


func _advance_ground_rest_trip(colony: Object, actor: Object, id: String) -> void:
	var goal: Vector2i = actor.get_meta("chosen_ground_rest_goal", Vector2i(2147483647, 2147483647))
	var here: Vector2i = actor.call("world_tile")
	if bool(colony.call("should_seek_food", id)) or bool(colony.call("should_end_rest", id)) \
			or not str(actor.get("path_failure")).is_empty() or int(actor.get("path_replans")) > 0 \
			or _threat.call(here) or not _spot_open.call(actor, goal):
		actor.remove_meta("chosen_ground_rest_goal")
		actor.call("stop")
		_jobs.note(id, "")
		return
	if bool(actor.get("has_move_target")):
		return
	actor.remove_meta("chosen_ground_rest_goal")
	actor.call("stop")
	_jobs.note(id, "")
	if here == goal:
		actor.call("start_rest")


func _end_rest(colonist: Object) -> void:
	if not bool(colonist.get("is_resting")):
		return
	colonist.call("stop_rest")
	var id := str(colonist.get("stable_id"))
	resume_after_food.erase(id)
	_jobs.note(id, "")


func _resume_interrupted_bed(colony: Object, actor: Node, id: String, bed: String) -> void:
	var record: Dictionary = colony.call("get_building", bed)
	if str(record.get("type", "")) != BuildingTypesScript.TYPE_WOOD_BED \
			or not bool(colony.call("is_complete", bed)):
		return
	var tile: Vector2i = colony.call("building_origin", bed)
	if occupied_tiles(colony, actor).has(tile):
		return
	var here: Vector2i = actor.call("world_tile")
	if here == tile:
		actor.call("start_rest")
		_jobs.note(id, "")
		return
	var plan := _routes.direct(here, tile, _move_budget)
	if bool(plan.get("ok", false)) and bool(actor.call("command_path", plan.get("path", []),
			ExplorationScript.tile_center_world(tile), tile, _move_budget)):
		_mark_chosen_bed_trip(actor)
		_jobs.note(id, "Going to bed")


func finish_meal(colony: Object, scheduler: Object, combat_orders: Dictionary,
		actor: Node, id: String, reason: String) -> void:
	var target: Dictionary = _jobs.food_targets.get(id, {})
	var resume_rest := bool(target.get("resume_rest", false))
	var rest_bed := str(target.get("rest_bed", ""))
	var pending_bed := str(resume_after_food.get(id, ""))
	var manual_active := manual_command_active(actor)
	_jobs.food_targets.erase(id)
	actor.call("cancel_work")
	_jobs.release_auto(colony, scheduler, actor, reason)
	if manual_active or combat_orders.has(id) or bool(actor.get("has_move_target")) \
			or bool(actor.get("has_work_target")) or not bool(colony.call("is_alive", id)) \
			or bool(colony.call("should_end_rest", id)):
		resume_after_food.erase(id)
		return
	if bool(colony.call("should_seek_food", id)):
		if pending_bed.is_empty() and resume_rest and not rest_bed.is_empty():
			resume_after_food[id] = rest_bed
		return
	resume_after_food.erase(id)
	if not pending_bed.is_empty():
		_resume_interrupted_bed(colony, actor, id, pending_bed)
	elif resume_rest:
		start(colony, scheduler, actor)


func start_chosen(colony: Object, scheduler: Object, actor: Object, id: String,
		building_id: String, plan: Dictionary, recovery: bool) -> bool:
	var key := _jobs.key_of(actor)
	var goal: Vector2i = plan["tile"]
	var path: Array = plan["path"]
	if not path.is_empty():
		if not bool(actor.call("command_path", path, ExplorationScript.tile_center_world(goal),
				goal, _move_budget)):
			return false
		actor.call("stop_rest")
		_mark_chosen_bed_trip(actor, recovery)
	else:
		actor.call("start_rest")
		if recovery:
			_chosen_bed_ticket += 1
			actor.set_meta("chosen_bed_ticket", _chosen_bed_ticket)
			actor.set("work_source", RECOVERY_BED_REST)
	if recovery:
		actor.set_meta("selected_recovery_bed", building_id)
	else:
		actor.remove_meta("selected_recovery_bed")
	if key != "":
		_jobs.release_auto_by_id(colony, scheduler, id, key)
	_jobs.release_manual(scheduler, id)
	resume_after_food.erase(id)
	_jobs.note(id, "Going to bed" if not path.is_empty() else "")
	return true
