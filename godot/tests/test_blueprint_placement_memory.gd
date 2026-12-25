extends SceneTree

const Architect = preload("res://scripts/world/architect_mode.gd")
const State = preload("res://scripts/world/colony_state.gd")
const Buildings = preload("res://scripts/world/building_types.gd")
const Terrain = preload("res://scripts/world/chunk_generator.gd")

class LiveTerrain extends RefCounted:
	var queried: int = 0
	var wet_origin: bool = false

	func check(tile: Vector2i) -> Dictionary:
		queried += 1
		var water := wet_origin and tile == Vector2i.ZERO
		return {"available": true, "walkable": not water, "reason": "",
			"terrain": 0 if water else 2}


func _session(state: RefCounted, remembered: int) -> RefCounted:
	var mode := Architect.new()
	mode.set_colony(state)
	mode.set_tile_exploration(func(_tile: Vector2i) -> bool: return true)
	mode.set_tile_visibility(func(_tile: Vector2i) -> bool: return false)
	mode.set_remembered_terrain(func(_tile: Vector2i) -> int: return remembered)
	mode.choose_type(Buildings.TYPE_WOOD_WALL)
	mode.set_origin(Vector2i.ZERO)
	return mode


func _initialize() -> void:
	var a := State.new()
	var b := State.new()
	var dry := LiveTerrain.new()
	var flooded := LiveTerrain.new()
	flooded.wet_origin = true
	a.set_placement_provider(dry)
	b.set_placement_provider(flooded)
	var first := _session(a, Terrain.TERRAIN_GRASS)
	var second := _session(b, Terrain.TERRAIN_GRASS)
	var preview_a: Dictionary = first.call("preview")
	var preview_b: Dictionary = second.call("preview")
	var result_a: Dictionary = first.call("commit")
	var result_b: Dictionary = second.call("commit")
	var checks: Array[bool] = [
		bool(preview_a.valid) and preview_a == preview_b,
		bool(result_a.ok) and result_a == result_b,
		dry.queried == 0 and flooded.queried == 0,
	]
	var id: String = str(result_a.id)
	checks.append(a.recheck_blueprint_site(id))
	checks.append(not b.recheck_blueprint_site(id))
	checks.append(dry.queried > 0 and flooded.queried > 0)
	var after := State.new()
	checks.append(after.deserialize(a.serialize()) and after.building_state(id) == State.STATE_BLUEPRINT)
	var known_water := _session(State.new(), Terrain.TERRAIN_OCEAN)
	checks.append(not bool((known_water.call("preview") as Dictionary).get("valid", true)))
	print("Blueprint placement memory: %s/8" % checks.count(true))
	quit(0 if checks.count(true) == checks.size() else 1)
