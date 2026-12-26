extends RefCounted

const Jobs := preload("res://scripts/world/work_settings.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")

enum Start { UNAVAILABLE, REJECTED, ACCEPTED }


## The measured route is the route we issue. A failed attempt can only
## release claims acquired by this attempt, even if the worker owns others.
static func start(scheduler: Object, worker: String, sample: Dictionary, source: String,
		issue: Callable, budget: int) -> Start:
	var plan: Dictionary = sample.get("plan", {})
	if not plan.get("ok", false) or not issue.is_valid():
		return Start.UNAVAILABLE
	var target: Vector2i = sample.get("tile", Vector2i.ZERO)
	var approach: Vector2i = plan.get("goal", target)
	var building := str(sample.get("building", ""))
	var tech := ""
	var kind: String
	match sample.get("job", ""):
		Jobs.JOB_MINING:
			kind = "mine"
			building = ""
		Jobs.JOB_CHOPPING:
			kind = "chop"
			building = ""
		Jobs.JOB_FORAGING:
			kind = str(sample.get("work_kind", "forage"))
		"emergency_forage":
			kind = "emergency_forage"
		Jobs.JOB_CONSTRUCTION:
			kind = "build"
		Jobs.JOB_HAULING:
			kind = str(sample.get("work_kind", "haul"))
		Jobs.JOB_PRODUCTION:
			kind = str(sample.get("work_kind", "produce"))
		Jobs.JOB_RESEARCH:
			kind = "research"
			tech = str(sample.get("tech", ""))
		_:
			return Start.UNAVAILABLE
	var acquired: Array[String] = []
	if not scheduler.claim_trip(str(sample.get("key", "")), source, worker, acquired):
		return Start.UNAVAILABLE
	if not issue.call(plan.get("path", []), Grid.tile_center_world(approach), approach,
			kind, target, building, tech, budget, "auto"):
		scheduler.rollback_trip(acquired, worker)
		return Start.REJECTED
	return Start.ACCEPTED


## Record only the accepted trip, never the transient route or other offers.
static func assignment(sample: Dictionary, ground_pickup: String) -> Dictionary:
	var trip := {"key": sample.key, "job": sample.job, "tile": sample.get("tile", Vector2i.ZERO),
		"cost": float(sample.get("cost", 0.0))}
	if sample.has("delivery"):
		trip["delivery"] = sample.delivery
	# Ground haul candidates already choose a resource for their destination.
	# Keep that choice even when another resource shares the source tile.
	if str(sample.get("work_kind", "")) == "pickup":
		trip["item"] = str(sample.get("item", ""))
	if sample.has("stockpile_destination"):
		trip["stockpile_destination"] = sample.stockpile_destination
		trip["item"] = sample.item
	if ground_pickup != "":
		trip["ground_pickup"] = ground_pickup
		if sample.has("count"):
			trip["reserved"] = sample.count
		if sample.has("marked_input_recipe"):
			trip.merge({"marked_input_recipe": sample.marked_input_recipe,
				"marked_input_item": sample.item})
		if bool(sample.get("stockpile_plank_source", false)):
			trip["stockpile_plank_source"] = true
			trip["shared_stockpile_plank"] = bool(sample.get("shared_stockpile_plank", false))
			trip["loose_plank_source"] = bool(sample.get("loose_plank_source", false))
		if bool(sample.get("smelter_stockpile", false)):
			trip.merge({"smelter_stockpile": true, "item": sample.item,
				"ground_stacks": sample.ground_stacks})
	if sample.has("storage"):
		trip.merge({
			"storage": sample.storage, "item": sample.item, "reserved": sample.count})
	return trip


## The plot is encoded in the single sow claim, not in the pickup leg's tile.
## Return only the accepted onward leg fields so spent source reservations
## aren't counted as pantry stock or held as loose-item claims during travel.
static func seed_sow_continuation(trip: Dictionary) -> Dictionary:
	var key := str(trip.get("key", ""))
	if not key.begins_with("sow:") or trip.get("job", "") != Jobs.JOB_FORAGING:
		return {}
	var coords := key.substr(4).split(",")
	if coords.size() != 2 or not coords[0].is_valid_int() or not coords[1].is_valid_int():
		return {}
	return {"key": key, "job": trip.job, "tile": Grid.tile_from_key(key.substr(4)),
		"cost": trip.get("cost", 0.0), "work_kind": "sow"}
