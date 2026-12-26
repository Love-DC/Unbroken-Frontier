extends RefCounted

## Check decoded ledgers against the receiving scene. All migrations operate
## on the detached target. The active roster, claims, clock and fog stay live
## until the session accepts the entire slot.
const ResidentNeeds := preload("res://scripts/world/resident_needs.gd")

var _needs: ResidentNeeds
var _camera_chunk: Callable


func _init(residents: ResidentNeeds, camera_chunk: Callable) -> void:
	_needs = residents
	_camera_chunk = camera_chunk


static func extent(session: Object) -> Object:
	return session.call("world_extent_policy") if session != null and session.has_method("world_extent_policy") else null


## Decode a persisted world_time without touching the live clock. Returns -1
## for malformed values so a slot switch can abort before writing anything.
## Missing/null is a legal older save and means zero.
static func decode_time(value: Variant) -> float:
	if value == null:
		return 0.0
	var t: int = typeof(value)
	if t != TYPE_INT and t != TYPE_FLOAT:
		return -1.0
	var decoded: float = float(value)
	if not is_finite(decoded) or decoded < 0.0:
		return -1.0
	return decoded


## Preserve the current actors, rather than silently teleporting to this
## target. Cold starts use the real scene founders; same-process switches
## check their live positions before touching any current state.
func extent_error(session: Object) -> String:
	var bounds: Object = extent(session)
	if bounds == null:
		return ""
	for actor in _needs.actors:
		var tile: Vector2i = actor.call("world_tile")
		if not bounds.call("contains_tile", tile):
			return "finite world cannot adopt colonist '%s' at %s outside world bounds" % [
				str(actor.get("stable_id")), str(tile)]
	if not bounds.call("contains_chunk", _camera_chunk.call()):
		return "current camera is outside finite world bounds"
	return ""


## Brings a decoded settings object into a state that is legal to save and to
## schedule with. Two steps, in this order:
##
## 1. finalize_migration() turns anything older than v5 (per-colonist v2/v3/v4
##    priorities, a v1 index list, or an absent payload) into one identity per
##    current colonist. A real v5 payload is already finalized and this is a
##    no-op.
## 2. validate_against() proves the invariant the scheduler relies on: every
##    colonist in this scene owns exactly one identity that exists. A v5 file
##    that cannot describe everybody is corruption, and the load must fail
##    instead of quietly handing out a default policy.
func prepare_settings(settings: Object) -> bool:
	if settings == null or not settings.has_method("migration_pending"):
		return false
	var ids := _needs.stable_ids()
	return bool(settings.call("finalize_migration", ids)) and bool(settings.call("validate_against", ids))


func prepare_colony(loaded: Variant) -> String:
	if not (loaded is Object) or loaded == null:
		return "validated colony state was not returned by load_world"
	var holder_error := str(loaded.call("validate_cargo_holders", _needs.stable_ids()))
	if not holder_error.is_empty():
		return "colony cargo is invalid: " + holder_error
	return _needs.prepare(loaded)


func preflight(session: Object, result: Dictionary, fog_ready: bool) -> String:
	var error := extent_error(session)
	if not error.is_empty():
		return error
	if not fog_ready or not (result.get("exploration", {}) is Dictionary):
		return "validated exploration payload could not be applied after load_slot"
	error = prepare_colony(result.get("colony_state"))
	if not error.is_empty():
		return error
	var settings: Variant = result.get("work_settings")
	if not (settings is Object) or not prepare_settings(settings):
		return "validated work settings could not be applied after load_slot"
	if decode_time(result.get("world_time", 0.0)) < 0.0:
		return "save slot has an invalid world_time"
	return ""
