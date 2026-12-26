extends RefCounted

## One roster read, with scene-owned orders and notes borrowed for this call.
## No scheduling, bed allocation or creation of missing ledger entries.
const FoodConfigScript = preload("res://scripts/world/food_config.gd")
const RestConfigScript = preload("res://scripts/world/rest_config.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")
const CHOSEN_BED_TRAVEL := "chosen_bed_travel"
const RECOVERY_BED_TRAVEL := "chosen_recovery_bed_travel"

var assignments: Dictionary
var combat_orders: Dictionary
var manual_claims: Dictionary
var work_notes: Dictionary
var ranking: Dictionary
var food_targets: Dictionary


static func health_state(colony: Object, colonist_id: String, node: Object) -> Dictionary:
	var value: float = 100.0
	if colony != null and colony.has_method("health_value"):
		value = float(colony.call("health_value", colonist_id))
	return {
		"id": colonist_id,
		"health": value,
		"alive": value > 0.0,
		"incapacitated": bool(node.get("incapacitated")) if node != null else value <= 0.0,
	}


static func food_state(colony: Object, colonist_id: String, node: Object, target: Dictionary, reason: String) -> Dictionary:
	var value: float = FoodConfigScript.INITIAL_FOOD
	if colony != null and colony.has_method("food_value"):
		value = float(colony.call("food_value", colonist_id))
	return {
		"id": colonist_id,
		"food": value,
		"seeking": value <= FoodConfigScript.SEEK_THRESHOLD,
		"work_kind": str(node.get("work_kind")) if node != null else "",
		"target": target,
		"reason": reason,
	}


static func energy_state(colony: Object, colonist_id: String, node: Object, in_bed: bool, reason: String) -> Dictionary:
	var value: float = RestConfigScript.INITIAL_ENERGY
	if colony != null and colony.has_method("energy_value"):
		value = float(colony.call("energy_value", colonist_id))
	return {
		"id": colonist_id,
		"energy": value,
		"resting": bool(node.get("is_resting")) if node != null else false,
		"in_bed": in_bed,
		"needs_rest": value <= RestConfigScript.REST_START_THRESHOLD,
		"work_kind": str(node.get("work_kind")) if node != null else "",
		"reason": reason,
	}


func work_rows(actors: Array, colony: Object, work_settings: Object, bed_sleepers: Array,
		display_name: Callable, harvest_label: Callable) -> Array:
	var rows: Array = []
	for i in actors.size():
		var c: Object = actors[i] as Object
		var id: String = str(c.get("stable_id"))
		var has_work: bool = bool(c.get("has_work_target"))
		var has_move: bool = bool(c.get("has_move_target"))
		var resting: bool = bool(c.get("is_resting"))
		var dead: bool = colony != null and colony.has_method("is_alive") \
			and not bool(colony.call("is_alive", id))
		var state := "idle"
		# MVP-04B: resting is its own activity. It must never fall through to
		# "idle", which would read as "nothing to do" while the colonist is
		# deliberately recovering.
		if dead:
			state = "dead"
		elif resting:
			state = "resting"
		elif has_work and has_move:
			state = "moving to work"
		elif has_work:
			state = "working"
		elif has_move:
			state = "moving"
		var source: String = str(c.get("work_source"))
		if source == "manual" and (has_work or has_move):
			state = "manual " + state
		var assignment: Dictionary = assignments.get(id, {})
		var harvest_name := ""
		if has_work and c.get("work_kind") == "forage":
			harvest_name = harvest_label.call(c.get("work_tile"))
		var profile := str(work_settings.call("profile_of", id)) if work_settings != null else ""
		rows.append({
			"index": i,
			"id": id,
			"display_name": display_name.call(id),
			# Issue #52: the card and the roster both name the shared identity this
			# colonist belongs to, so "why is it not mining" has a visible answer.
			"profile_id": profile,
			"profile_name": str(work_settings.call("profile_name", profile)) if work_settings != null else "",
			"state": state,
			"combat": str((combat_orders.get(id, {}) as Dictionary).get("mode", "")),
			"job": str(c.get("work_kind")) if has_work else str(assignment.get("job", "")),
			"harvest_name": harvest_name,
			"target": c.get("work_tile") if has_work else assignment.get("tile", Vector2i.ZERO),
			"tech": str(c.get("work_tech")),
			"building": str(c.get("work_building_id")),
			"auto": assignment.size() > 0,
			"manual": manual_claims.has(id),
			"claimed_key": str(assignment.get("key", "")),
			"cost": float(assignment.get("cost", -1.0)),
			"progress": float(c.call("work_progress_fraction")),
			"mining": int(work_settings.call("job_priority", id, WorkSettingsScript.JOB_MINING)) if work_settings != null else 0,
			"research": int(work_settings.call("job_priority", id, WorkSettingsScript.JOB_RESEARCH)) if work_settings != null else 0,
			"foraging": work_settings.job_priority(id, WorkSettingsScript.JOB_FORAGING) if work_settings != null else 0,
			"chopping": int(work_settings.call("job_priority", id, WorkSettingsScript.JOB_CHOPPING)) if work_settings != null else 0,
			"hauling": int(work_settings.call("job_priority", id, WorkSettingsScript.JOB_HAULING)) if work_settings != null else 0,
			"construction": int(work_settings.call("job_priority", id, WorkSettingsScript.JOB_CONSTRUCTION)) if work_settings != null else 0,
			"production": int(work_settings.call("job_priority", id, WorkSettingsScript.JOB_PRODUCTION)) if work_settings != null else 0,
			"reason": str(work_notes.get(id, "")),
			"ranking": str(ranking.get(id, "")),
			"food": float(colony.call("food_value", id)) if colony != null \
				and colony.has_method("food_value") else FoodConfigScript.INITIAL_FOOD,
			"seeking_food": bool(colony.call("should_seek_food", id)) if colony != null \
				and colony.has_method("should_seek_food") else false,
			"food_reason": str(work_notes.get(id, "")),
			"food_item": str((food_targets.get(id, {}) as Dictionary).get("food_item", "")),
			"dining": bool((food_targets.get(id, {}) as Dictionary).get("dining", false)),
			"resting": resting,
			"in_bed": bed_sleepers.has(id),
			"going_to_bed": source in ["rest_travel", CHOSEN_BED_TRAVEL, RECOVERY_BED_TRAVEL] and has_move,
			"energy": float(colony.call("energy_value", id)) if colony != null \
				and colony.has_method("energy_value") else RestConfigScript.INITIAL_ENERGY,
			"health": float(colony.call("health_value", id)) if colony != null \
				and colony.has_method("health_value") else 100.0,
			"needs_rest": bool(colony.call("should_rest", id)) if colony != null \
				and colony.has_method("should_rest") else false,
		})
	return rows
