extends RefCounted

const Cycle := preload("res://scripts/world/work_cycle.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")


## A remembered resource can start a trip, but only a visible neighbor
## may be harvested. Both world operations write their own physical output.
static func _can_harvest(cycle: Cycle, source: Object, sight: Callable, resource: String) -> bool:
	if source == null or not sight.is_valid():
		cycle.fail("world unavailable")
		return false
	if not Cycle.adjacent(cycle.worker.call("world_tile"), cycle.tile):
		cycle.fail("not adjacent to the %s tile" % resource)
		return false
	if int(sight.call(cycle.tile)) != Grid.VISIBLE:
		cycle.fail("%s is no longer visible" % resource)
		return false
	return true


static func mine(cycle: Cycle, source: Object, sight: Callable) -> Dictionary:
	if not _can_harvest(cycle, source, sight, "ore"):
		return {}
	var result: Dictionary = source.call("mine_surface_ore", cycle.tile)
	if not bool(result.get("ok", false)):
		cycle.fail("ore target is no longer minable: " + str(result.get("reason", "")))
		return {}
	return result


static func chop(cycle: Cycle, source: Object, sight: Callable, now: float) -> bool:
	if not _can_harvest(cycle, source, sight, "tree"):
		return false
	var result: Dictionary = source.call("chop_tree", cycle.tile, now)
	if not bool(result.get("ok", false)):
		cycle.fail("tree target is not choppable: " + str(result.get("reason", "")))
		return false
	return true


static func hunt(cycle: Cycle, source: Object, sight: Callable, fauna: Callable, walkable: Callable) -> Dictionary:
	var key := str(cycle.jobs.manual_claims.get(cycle.id, ""))
	var result: Dictionary = {}
	if key.begins_with("hunt:") and cycle.manual() and cycle.scheduler != null \
			and str(cycle.scheduler.call("owner_of", key)) == cycle.id \
			and cycle.colony != null and bool(cycle.colony.call("is_alive", cycle.id)) \
			and Cycle.adjacent(cycle.worker.call("world_tile"), cycle.tile) and source != null:
		var here: Vector2i = cycle.worker.call("world_tile")
		var animal := key.trim_prefix("hunt:")
		# The ordered tile permits diagonals. A moved target must already
		# be in cardinal reach and visible from the current position.
		if sight.call(cycle.tile) == Grid.VISIBLE and fauna.call(cycle.tile).get("id", "") == animal:
			result = source.call("harvest_wild_game_at", cycle.tile, animal)
		else:
			for offset: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var current := here + offset
				if current != cycle.tile and sight.call(current) == Grid.VISIBLE \
						and walkable.call(current) and fauna.call(current).get("id", "") == animal:
					result = source.call("harvest_wild_game_at", current, animal)
					break
	cycle.release_manual()
	cycle.worker.call("cancel_work")
	return result
