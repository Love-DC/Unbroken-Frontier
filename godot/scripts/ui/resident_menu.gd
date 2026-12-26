extends RefCounted

## The scene resolves eligible orders. Only format those offers, in the
## same sequence in which the player sees them and the HUD captures them.
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")
var actions: Array


func _init(rows: Array) -> void:
	actions = rows


func append_duty(duty: Dictionary, shelter_end: Dictionary, carried_drop: Dictionary, one_drop: Dictionary) -> void:
	if not duty.is_empty():
		var duty_label := tr("Return to automatic work") if bool(duty.off_duty) \
			else tr("Finish this job, then go off duty")
		actions.append({"id": "toggle_automatic_duty", "label": duty_label, "offer": duty})
	if not shelter_end.is_empty():
		actions.append({"id": "release_shelter", "offer": shelter_end, "label": tr("End indoor shelter order")})
	if not carried_drop.is_empty():
		actions.append({"id": "drop_own_carried_stack", "offer": carried_drop,
			"label": tr("Drop %d × %s at their feet") % [int(carried_drop.count),
				PlayerTextScript.item_name(str(carried_drop.item))]})
		if not one_drop.is_empty():
			actions.append({"id": "drop_one_own_carried", "offer": one_drop,
				"label": tr("Put down one %s and keep the rest") % PlayerTextScript.item_name(str(one_drop.item))})


func append_food(resident_name: String, feed_patient: Dictionary, give_food: Dictionary,
		meal_preference: Dictionary, carried_food: Dictionary) -> void:
	if not feed_patient.is_empty():
		actions.append({"id": "feed_bed_patient", "offer": feed_patient,
			"label": tr("Feed %s one %s without waking them") % [resident_name,
				PlayerTextScript.item_name(str(feed_patient.item))]})
	if not give_food.is_empty():
		actions.append({"id": "give_food", "offer": give_food,
			"label": tr("Give %s one %s") % [resident_name,
				PlayerTextScript.item_name(str(give_food.item))]})
	if not meal_preference.is_empty():
		var label := tr("Use ordinary automatic food selection") if bool(meal_preference.was_preferred) \
			else tr("Prefer available cooked meals (other food is allowed)")
		actions.append({"id": "cooked_meal_preference", "offer": meal_preference, "label": label})
	if not carried_food.is_empty():
		actions.append({"id": "eat_own_food", "offer": carried_food,
			"label": tr("Eat one carried %s") % PlayerTextScript.item_name(str(carried_food.item))})


func append_stops(walking: Dictionary, last_waypoint: Dictionary, stop_order: Dictionary,
		cancel_camp: Dictionary, cancel_bed: Dictionary) -> void:
	if not walking.is_empty():
		actions.append({"id": "stop_selected_walk", "label": tr("Stop selected walks (%d)") % (walking.orders as Dictionary).size(),
			"order": walking})
	if not last_waypoint.is_empty():
		actions.append({"id": "undo_last_walk_waypoint", "label": tr("Remove this resident’s last queued move"),
			"order": last_waypoint})
	if not stop_order.is_empty():
		actions.append({"id": "stop_selected_tactical_move", "label": "Stop selected tactical movement and hold here", "orders": stop_order})
	if not cancel_camp.is_empty():
		actions.append({"id": "cancel_ground_rest", "order": cancel_camp, "label": tr("Cancel trip to rest spot")})
	if not cancel_bed.is_empty():
		actions.append({"id": "cancel_chosen_bed", "label": tr("Stop this recovery rest") \
			if bool(cancel_bed.get("recovery", false)) else "Cancel trip to this bed", "order": cancel_bed})


func append_cancellations(cancel_chop: Dictionary, cancel_berry: Dictionary,
		cancel_priority_haul: Dictionary, cancel_mine: Dictionary, cancel_hunt: Dictionary) -> void:
	if not cancel_chop.is_empty():
		actions.append({"id": "cancel_chop", "label": "Cancel this chop order", "order": cancel_chop})
	if not cancel_berry.is_empty():
		actions.append({"id": "cancel_personal_berry_harvest", "label": tr("Cancel this harvest order"),
			"order": cancel_berry})
	if not cancel_priority_haul.is_empty():
		actions.append({"id": "cancel_priority_wood_haul", "label": tr("Cancel this priority wood haul"),
			"order": cancel_priority_haul})
	if not cancel_mine.is_empty():
		actions.append({"id": "cancel_mine", "label": tr("Cancel this mining order"), "order": cancel_mine})
	if not cancel_hunt.is_empty():
		actions.append({"id": "cancel_hunt", "label": tr("Cancel this hunt"), "order": cancel_hunt})
