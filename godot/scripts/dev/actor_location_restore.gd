extends RefCounted

## Owns the pending placement for one slot adoption. The terrain provider
## receives temporary pins until an entire roster can be applied together.
const LocationPlan := preload("res://scripts/world/actor_location_adoption.gd")
const GIVE_UP_MS := 8000

var started_ms := 0
var failed := false
var _epoch := 0
var _plan: LocationPlan


static func capture(actors: Array, colony: Object) -> Dictionary:
	var locations: Dictionary = {}
	for actor in actors:
		if is_instance_valid(actor):
			var id: String = str(actor.get("stable_id"))
			if colony != null and bool(colony.call("is_alive", id)):
				locations[id] = actor.call("world_tile")
	return locations


func pending() -> bool:
	return _plan != null


func cancel() -> void:
	_epoch += 1
	_plan = null


func reset() -> void:
	cancel()
	failed = false


func begin(session: Object, slot: String, streamer: Object, actors: Array,
		founders: Dictionary, colony: Object, allows_tile: Callable) -> void:
	reset()
	if session == null or streamer == null or not streamer.has_method("is_chunk_active"):
		return
	var saved: Variant = session.call("actor_location_section")
	if saved == null:
		return # No new placement rule for legacy worlds.
	var defaults: Dictionary = {}
	for actor in actors:
		if not is_instance_valid(actor):
			continue
		var id: String = str(actor.get("stable_id"))
		if founders.has(id) and bool(colony.call("is_alive", id)):
			defaults[id] = founders[id]
	if defaults.is_empty():
		return
	started_ms = Time.get_ticks_msec()
	_plan = LocationPlan.new()
	_plan.begin(slot, _epoch, saved, defaults, allows_tile)


## Only return tiles from an acknowledged plan for the held slot and epoch.
## Remain blocked until the scene finishes applying every position.
func poll(slot: String, streamer: Object, walkable: Callable) -> Variant:
	if _plan == null:
		return null
	var elapsed := Time.get_ticks_msec() - started_ms
	var state := _plan.poll(slot, _epoch, Callable(streamer, "is_chunk_active"), walkable)
	if state.status == "waiting" and elapsed < GIVE_UP_MS:
		streamer.call("set_simulation_chunks", _plan.requested_chunks())
		return null
	if state.status == "ready" and _plan.acknowledge(slot, _epoch):
		return state.tiles
	# Unknown terrain must never replace saved positions with those of
	# another slot. Only an explicit reload or new world can recover.
	failed = true
	cancel()
	streamer.call("set_simulation_chunks", [])
	return null
