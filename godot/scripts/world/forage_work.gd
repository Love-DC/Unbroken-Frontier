extends RefCounted

## Harvest one serving for an emergency or the integral biomass for an
## ordinary harvest. Ecology reports success only after items are placed.
const Cycle := preload("res://scripts/world/work_cycle.gd")
const Food := preload("res://scripts/world/food_config.gd")
const FoodSearch := preload("res://scripts/world/food_search.gd")
const ForageSearch := preload("res://scripts/world/forage_search.gd")
const WorkSettings := preload("res://scripts/world/work_settings.gd")

var _info: Callable
var _safe: Callable
var _seed_free: Callable
var _refresh: Callable
var _cargo_changed: Callable


func _init(info: Callable, safe: Callable, seed_free: Callable,
		refresh: Callable, cargo_changed: Callable) -> void:
	_info = info
	_safe = safe
	_seed_free = seed_free
	_refresh = refresh
	_cargo_changed = cargo_changed


static func can_harvest(settings: Object, id: String, tile: Vector2i, manual: bool) -> bool:
	return settings.job_priority(id, WorkSettings.JOB_FORAGING) > 0 \
		or (manual and settings.farm_marks.has(tile))


## Only this harvest's surplus goes to the ground. Keep any original
## stack identities available for rollback if cargo acceptance changes.
static func _commit_carry(cycle: Cycle, source: Object, item: String, count: int) -> Dictionary:
	if item != Food.FOOD_ITEM_ID or count <= 0:
		return {"ok": false, "reason": "not a berry harvest"}
	var capacity: Dictionary = cycle.colony.call("can_accept_cargo", cycle.id, item, count)
	var carried := int(capacity.get("accepted", 0)) if bool(capacity.get("ok", false)) else 0
	var overflow := count - carried
	var ground: Dictionary = {"ok": true}
	var old: Dictionary = {}
	if overflow > 0:
		old = source.call("capture_ground_items_at", cycle.tile, item)
		if not old.get("ok", false):
			return {"ok": false, "reason": "ground stack unavailable"}
		if not source.has_method("add_ground_items_at"):
			return {"ok": false, "reason": "no streamer"}
		ground = source.call("add_ground_items_at", cycle.tile, item, overflow)
		if not ground.get("ok", false):
			return ground
	if carried > 0 and not bool(cycle.colony.call("add_cargo", cycle.id, item, carried).get("ok", false)):
		if overflow > 0:
			source.call("restore_ground_items_at", cycle.tile, item, old)
		return {"ok": false, "reason": "berry cargo refused"}
	return ground


func _permitted(cycle: Cycle, settings: Object, here: Vector2i, info: Dictionary, emergency: bool) -> bool:
	var tile := cycle.tile
	if emergency:
		var named := cycle.manual()
		return _safe.call(here, here, named) and _safe.call(tile, here, named) \
			and cycle.colony.should_seek_food(cycle.id) \
			and (not named or (info.get("mature", false) and _seed_free.call(tile)))
	return (cycle.manual() or settings.berry_marks.has(tile) or settings.farm_marks.has(tile)) \
		and can_harvest(settings, cycle.id, tile, cycle.manual()) and info.get("mature", false)


static func _reject(cycle: Cycle, reason: String) -> Dictionary:
	var manual := cycle.manual()
	cycle.fail(reason, false)
	if manual:
		cycle.release_manual()
	return {}


static func _harvest(cycle: Cycle, source: Object, amount: float, carry: bool, now: Callable) -> bool:
	if source == null or not source.has_method("harvest_plant"):
		return false
	var result: Dictionary
	if carry:
		var commit := func(_local: Vector2i, count: int, item: String) -> Dictionary:
			return _commit_carry(cycle, source, item, count)
		result = source.call("harvest_plant", cycle.tile, amount, now.call(), commit)
	else:
		result = source.call("harvest_plant", cycle.tile, amount, now.call())
	return bool(result.get("items_committed", false))


## Only a successful emergency pick returns a meal assignment. Interruption
## between the two actions leaves the serving on the ground.
func collect(cycle: Cycle, settings: Object, source: Object, now: Callable) -> Dictionary:
	var emergency: bool = cycle.worker.work_kind == "emergency_forage"
	var manual := cycle.manual()
	var tile := cycle.tile
	if not emergency and not manual and settings.farm_pause_active(tile, WorkSettings.FARM_PAUSE_HARVEST):
		cycle.worker.cancel_work()
		cycle.release_auto()
		return {}
	var assignment := cycle.assignment()
	var interrupted_rest := emergency and bool(assignment.get("resume_rest", false))
	var rest_bed := str(assignment.get("rest_bed", ""))
	var here: Vector2i = cycle.worker.world_tile()
	var key := ForageSearch.target_key(tile)
	_refresh.call()
	var info: Dictionary = _info.call(tile, not emergency and not manual and settings.berry_marks.has(tile))
	var permitted := _permitted(cycle, settings, here, info, emergency)
	var reserved := str(cycle.jobs.manual_claims.get(cycle.id, "")) if manual else cycle.jobs.key_of(cycle.worker)
	if not permitted or not Cycle.adjacent(here, tile) or reserved != key \
			or cycle.scheduler.owner_of(key) != cycle.id or info.get("biomass", 0.0) < 1.0:
		return _reject(cycle, "berry target is invalid")
	var amount := 1.0 if emergency else floorf(info.biomass)
	var carry: bool = manual and not emergency and cycle.jobs.manual_carry_harvest.get(cycle.id) == tile
	if carry and (source == null or not settings.farm_marks.has(tile)):
		return _reject(cycle, "berry target is invalid")
	if not _harvest(cycle, source, amount, carry, now):
		return _reject(cycle, "berry harvest failed")
	_refresh.call()
	cycle.worker.cancel_work()
	if manual:
		if carry:
			_cargo_changed.call()
		cycle.release_manual()
	else:
		cycle.release_auto()
	if not emergency:
		return {}
	return {"key": FoodSearch.target_key(tile), "tile": tile,
		"plan": {"ok": true, "goal": here, "path": [here]},
		"resume_rest": interrupted_rest, "rest_bed": rest_bed}
