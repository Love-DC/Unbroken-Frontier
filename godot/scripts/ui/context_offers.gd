extends RefCounted

## Remember exactly what was offered when the menu opened. A click still has
## to revalidate its target. Keep original references, shallow snapshots and
## deep copies distinct: consumers rely on the payload shape of each action.
const ManualStorageIntakeScript = preload("res://scripts/world/manual_storage_intake.gd")

const OFFERS := {
	"automatic_construction_priority": "offered_construction_preference",
	"bed_preference": "offered_bed_preference",
	"bed_reassign_preference": "offered_bed_reassignment",
	"blueprint_hauling_work": "offered_blueprint_hauling_work",
	"cancel_named_blueprint_log_fetch": "offered_cancel_blueprint_log_fetch",
	"cancel_named_sow": "offered_cancel_named_sow",
	"cancel_selected_shared_iron": "offered_cancel_selected_shared_iron",
	"cancel_selected_shared_plank": "offered_cancel_selected_shared_plank",
	"cooked_meal_preference": "offered_cooked_meal_preference",
	"demolish_floor_beneath_furniture": "offered_floor_beneath_furniture",
	"discard_paused_batch": "offered_discard_paused_batch",
	"drive_wildlife": "offered_drive_wildlife",
	"drop_one_own_carried": "offered_carried_one_drop",
	"drop_own_carried_stack": "offered_carried_drop",
	"eat_own_food": "offered_eat_own_food",
	"feed_bed_patient": "offered_feed_bed_patient",
	"fetch_blueprint_logs": "offered_blueprint_log_fetch",
	"fetch_blueprint_planks": "offered_blueprint_plank_fetch",
	"fetch_seed_and_sow": "offered_fetch_seed_and_sow",
	"finish_current_alternate": "offered_finish_current_alternate",
	"give_food": "offered_give_food",
	"group_chop_tree": "offered_group_tree_chop",
	"group_mine": "offered_group_mine",
	"guard_until_clear": "offered_guard_until_clear",
	"hunt_wildlife": "offered_hunt_wildlife",
	"industrial_drill_once": "offered_industrial_drill_once",
	"nudge_wood_table": "offered_table_nudge",
	"pick_one_berry_meal": "offered_named_berry_meal",
	"plan_drill_at_deposit": "offered_plan_drill_at_deposit",
	"plan_from_ground_material": "offered_ground_material_plan",
	"plan_last_bedroom_roof": "offered_roof_tile",
	"plan_roof_tile": "offered_roof_tile",
	"production_staffing_work": "offered_production_staffing_work",
	"queue_next_chop": "offered_next_chop",
	"release_shelter": "offered_shelter_order",
	"repair_wall_repeat": "offered_repair_wall_repeat",
	"repair_wood_wall": "offered_repair_wood_wall",
	"selected_shared_copper": "offered_selected_shared_copper",
	"selected_shared_iron": "offered_selected_shared_iron",
	"selected_shared_plank": "offered_selected_shared_plank",
	"shelter_inside_door": "offered_shelter_order",
	"single_timber_priority": "offered_single_timber_priority",
	"start_selected_single_iron": "offered_start_selected_single_iron",
	"start_selected_single_plank": "offered_start_selected_single_plank",
	"toggle_automatic_duty": "offered_automatic_duty",
	"toggle_wood_stockpile_mode": "offered_wood_stockpile_mode",
	"wildlife_door_passage": "offered_wildlife_door",
	"wildlife_observation": "offered_wildlife_observation",
}

const ORDERS := {
	"cancel_chop": "offered_cancel_chop",
	"cancel_chop_at_tree": "offered_cancel_chop",
	"cancel_chosen_bed": "offered_cancel_chosen_bed",
	"cancel_ground_rest": "offered_cancel_ground_rest",
	"cancel_hunt": "offered_cancel_hunt",
	"cancel_hunt_at_prey": "offered_cancel_hunt",
	"cancel_mine": "offered_cancel_mine",
	"cancel_named_build": "offered_cancel_named_build",
	"cancel_named_research": "offered_cancel_named_research",
	"cancel_personal_berry_harvest": "offered_cancel_personal_berry_harvest",
	"cancel_personal_berry_harvest_at_crop": "offered_cancel_personal_berry_harvest",
	"cancel_personal_meal": "offered_cancel_personal_meal",
	"cancel_priority_wood_haul": "offered_cancel_priority_wood_haul",
	"group_rest_here": "offered_group_rest",
	"stop_selected_walk": "offered_selected_walk_stop",
	"undo_last_walk_waypoint": "offered_last_walk_waypoint",
}

const ACTION_COPIES := {
	"circuit_close": "offered_isolator",
	"circuit_open": "offered_isolator",
	"plank_reserve_change": "offered_plank_reserve_change",
	"plank_reserve_start": "offered_plank_reserve",
	"plank_reserve_stop": "offered_plank_reserve",
	"power_priority_high": "offered_power_priority",
	"power_priority_normal": "offered_power_priority",
	"priority_wood_haul": "offered_priority_wood_haul",
	"retrieve_pantry_meal": "offered_retrieve_pantry_meal",
	"selected_meal": "offered_selected_meal",
	"selected_shared_meal": "offered_selected_shared_meal",
}

const FLAGS := {
	"mark_existing_berry_farm": "offered_mark_existing_berry_farm",
	"mark_ground_berry_stockpile": "offered_mark_ground_berry_stockpile",
	"remove_empty_farm_square": "offered_remove_empty_farm_square",
	"remove_stockpile_cell": "offered_remove_stockpile_cell",
	"stockpile_to_farm": "offered_stockpile_to_farm",
	"unmark_existing_berry_farm": "offered_unmark_existing_berry_farm",
}

const ACTORS := {
	"choose_ground_rest": "offered_ground_rest_actor",
	"chop_tree": "offered_chop_actor",
	"pickup": "offered_pickup_actor",
	"pickup_cooked_meal": "offered_pickup_cooked_meal",
	"pickup_iron_ingots": "offered_pickup_iron_ingots",
	"rest_here": "offered_rest_here",
	"sow_berry": "offered_sow_actor",
}

const OFFER_COPIES := {
	"pack_pantry_ration": "offered_pantry_ration",
	"selected_alternate_meal": "offered_selected_alternate_meal",
	"selected_authored_batch": "offered_selected_authored_batch",
	"toggle_blueprint_auto_dispatch": "offered_blueprint_auto_dispatch",
}


static func is_ground_food_action(action: String) -> bool:
	return action in ["eat_ground_meal", "eat_ground_berry"] or action.begins_with("eat_registered_from_ground:")


static func is_personal_pantry_eat_action(action_id: String) -> bool:
	return action_id in ["eat_from_pantry", "eat_berry_from_pantry"] \
		or action_id.begins_with("eat_registered_from_pantry:")


static func remember(target: Dictionary, action: Dictionary) -> void:
	var id := str(action.get("id", ""))
	if OFFERS.has(id):
		target[OFFERS[id]] = action.get("offer", {})
	elif ORDERS.has(id):
		target[ORDERS[id]] = action.get("order", {})
	elif ACTION_COPIES.has(id):
		target[ACTION_COPIES[id]] = action.duplicate()
	elif FLAGS.has(id):
		target[FLAGS[id]] = true
	elif ACTORS.has(id):
		target[ACTORS[id]] = str(action.get("actor_id", ""))
	elif OFFER_COPIES.has(id):
		target[OFFER_COPIES[id]] = action.get("offer", {}).duplicate()
	elif id in ["rest_at_bed", "recover_at_bed"]:
		var key := "offered_recovery_bed" if id == "recover_at_bed" else "offered_bed"
		target[key + "_actor"] = str(action.get("actor_id", ""))
		target[key] = str(action.get("building_id", ""))
	elif id == "mark_nearby_ripe_berries":
		target["offered_nearby_ripe_berries"] = (action.get("tiles", []) as Array).duplicate()
	elif id in ["priority_berry_harvest", "carry_berry_harvest"]:
		target["offered_berry_harvest_actor"] = str(action.get("actor_id", ""))
		if id == "carry_berry_harvest":
			target["offered_berry_harvest_carry"] = true
	elif id == "stop_selected_tactical_move":
		target["offered_selected_tactical_stop"] = action.get("orders", {})
	elif is_ground_food_action(id):
		var foods: Dictionary = target.get("offered_ground_foods", {})
		foods[action.id] = action.get("offer", {})
		target["offered_ground_foods"] = foods
	elif id in ["farm_pause_tile", "farm_pause_harvest_tile"]:
		target["offered_" + id] = action.get("offer", {})
	elif id in ["research", "research_optional"]:
		var offers: Dictionary = target.get("offered_research", {})
		offers[id] = action.duplicate()
		target["offered_research"] = offers
	elif id == "automatic_research_focus":
		target["offered_automatic_research_focus"] = action.get("order", {}).duplicate()
	elif id.begins_with("plan_research_building:"):
		var options: Array = target.get("offered_research_buildings", [])
		options.append(str(action.id).trim_prefix("plan_research_building:"))
		target["offered_research_buildings"] = options
	elif id == "pickup_cooking_ingredient":
		target["offered_cooking_pickup"] = action.get("offer", {}).duplicate(true)
	elif is_personal_pantry_eat_action(id):
		var choices: Dictionary = target.get("offered_eat_from_pantry", {})
		choices[id] = action.get("order", {}).duplicate()
		target["offered_eat_from_pantry"] = choices
	elif id in ManualStorageIntakeScript.ACTIONS:
		target["offered_pantry_deposit"] = action.duplicate()
	elif id == "demolish" and action.has("refund_offer"):
		target["cancel_refund_offer"] = action.refund_offer.duplicate()
	elif id == "prioritize_build":
		target["offered_prioritize_build"] = action
	elif id == "deliver_blueprint":
		target["offered_blueprint_delivery"] = action
	elif id == "retrieve":
		target["offered_retrieve_item"] = str(action.get("retrieve_item", ""))
		target["offered_retrieve_building"] = str(action.get("building_id", ""))
	elif id.begins_with("retrieve_authored:"):
		var offers: Dictionary = target.get("offered_retrieve_authored", {})
		offers[str(action.id)] = action.duplicate()
		target["offered_retrieve_authored"] = offers
	elif id.begins_with("retrieve_batch_"):
		var offers: Dictionary = target.get("offered_retrieve_batches", {})
		offers[str(action.id)] = action.duplicate()
		target["offered_retrieve_batches"] = offers
	elif id in ["retrieve_iron_cargo", "retrieve_copper_cargo"]:
		target["offered_" + str(action.id)] = action.duplicate()
	elif id == "retrieve_plank":
		target["offered_retrieve_plank_building"] = str(action.get("building_id", ""))
	elif id.begins_with("wood_intake_"):
		var offers: Dictionary = target.get("offered_wood_intake", {})
		offers[id] = action.duplicate()
		target["offered_wood_intake"] = offers
	elif id.begins_with("pantry_"):
		target["offered_pantry"] = str(action.get("building_id", ""))
	elif id.begins_with("industrial_scan_once:"):
		var scans: Dictionary = target.get("offered_targeted_scan", {})
		scans[str(action.id)] = str(action.get("building_id", ""))
		target["offered_targeted_scan"] = scans
	elif id.begins_with("industrial_power_"):
		target["offered_industrial_power_building"] = str(action.get("building_id", ""))
	elif id.begins_with("alternate_recipe:") \
			or id.begins_with("alternate_recipe_4:"):
		var alternate_offers: Dictionary = target.get("alternate_recipe_offers", {})
		alternate_offers[str(action.id)] = str(action.get("building_id", ""))
		target["alternate_recipe_offers"] = alternate_offers
	elif id == "production_toggle":
		target["offered_production_toggle"] = str(action.get("intent", ""))
	# This is additional to any action-specific snapshot above.
	if id.begins_with("production_"):
		target["offered_production_building"] = str(action.get("building_id", ""))
