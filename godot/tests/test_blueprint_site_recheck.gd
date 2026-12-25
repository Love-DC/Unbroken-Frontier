extends SceneTree

const State = preload("res://scripts/world/colony_state.gd")
const Buildings = preload("res://scripts/world/building_types.gd")

class PlacementTerrain extends RefCounted:
	var unavailable := false

	func check(tile: Vector2i) -> Dictionary:
		return {"available": not (tile == Vector2i.ZERO and unavailable),
			"walkable": true, "terrain": -1, "reason": ""}


func _initialize() -> void:
	var state := State.new()
	var provider := PlacementTerrain.new()
	state.set_placement_provider(provider)
	var plan: Dictionary = state.place_blueprint(Buildings.TYPE_WOOD_WALL, Vector2i.ZERO)
	var id: String = str(plan.get("id", ""))
	var checks: Array[bool] = [bool(plan.get("ok", false)), state.recheck_blueprint_site(id)]
	var before: Dictionary = state.serialize()
	provider.unavailable = true
	checks.append(not state.recheck_blueprint_site(id))
	checks.append(before == state.serialize())
	provider.unavailable = false
	checks.append(state.recheck_blueprint_site(id))
	checks.append(not state.recheck_blueprint_site("building:999"))
	print("Blueprint site recheck: %s/6" % checks.count(true))
	quit(0 if checks.count(true) == checks.size() else 1)
