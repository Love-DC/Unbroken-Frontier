extends RefCounted

## Commands recheck the original offer and live building before changing
## the ledger. The scene supplies visibility and tile access, never a UI node.
const Buildings := preload("res://scripts/world/building_types.gd")


static func storage(action: String, chosen: Dictionary, target: Dictionary,
		ledger: Object, managed: Callable) -> bool:
	var id := str(chosen.get("building_id", ""))
	match action:
		"wood_intake_both", "wood_intake_logs", "wood_intake_planks":
			var offered: Dictionary = target.get("offered_wood_intake", {}).get(action, {})
			return chosen == offered and managed.call(id, target.tile) 				and ledger.set_wood_intake_mode(id, str(chosen.get("intake", "")))
		"pantry_pause_intake", "pantry_resume_intake", "pantry_mixed", "pantry_meals_only":
			if id != str(target.get("offered_pantry", "")) or not managed.call(id, target.tile):
				return false
			if action in ["pantry_mixed", "pantry_meals_only"]:
				return ledger.set_pantry_meals_only(id, action == "pantry_meals_only")
			var pause := action == "pantry_pause_intake"
			return bool(ledger.pantry_intake_paused(id)) != pause and ledger.set_pantry_intake_paused(id, pause)
	return false


static func power(action: String, chosen: Dictionary, target: Dictionary,
		ledger: Object, building_at: Callable, visible: Callable) -> bool:
	if ledger == null:
		return false
	var id := str(chosen.get("building_id", ""))
	if id.is_empty():
		return false
	if action in ["industrial_power_on", "industrial_power_off"]:
		if id != str(target.get("offered_industrial_power_building", "")):
			return false
		var device: Dictionary = ledger.get_building(id)
		var type_id := str(device.get("type", ""))
		var disable := action == "industrial_power_off"
		return ledger.is_complete(id) and visible.call(device) 			and (Buildings.can_switch_power_consumer(type_id) or Buildings.can_switch_generator(type_id)) 			and bool(device.get("power_disabled", false)) != disable 			and ledger.set_industrial_power_disabled(id, disable)

	var live: Dictionary = building_at.call(target.get("tile", Vector2i.ZERO))
	if id != str(live.get("id", "")):
		return false
	match action:
		"circuit_open", "circuit_close":
			var offer: Dictionary = target.get("offered_isolator", {})
			var open := action == "circuit_open"
			return action == str(offer.get("id", "")) and id == str(offer.get("building_id", "")) 				and ledger.is_complete(id) and visible.call(live) 				and Buildings.is_power_isolator(str(live.get("type", ""))) 				and bool(live.get("power_disabled", false)) != open 				and ledger.set_industrial_power_disabled(id, open)
		"power_priority_high", "power_priority_normal":
			var offer: Dictionary = target.get("offered_power_priority", {})
			var enabled := action == "power_priority_high"
			return chosen == offer and id == str(offer.get("building_id", "")) 				and bool(offer.get("enabled", false)) == enabled 				and ledger.is_complete(id) and visible.call(live) 				and bool(live.get("power_priority", false)) != enabled 				and ledger.set_power_priority(id, enabled)
	return false
