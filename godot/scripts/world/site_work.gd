extends RefCounted

const Cycle := preload("res://scripts/world/work_cycle.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const CargoTransfer := preload("res://scripts/world/cargo_transfer.gd")
const Research := preload("res://scripts/world/research_tree.gd")
const FrontierRules := preload("res://scripts/world/frontier_threats.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")


## A nonempty return identifies a newly completed technology. Partial
## progress leaves the worker on the same assignment.
static func research(cycle: Cycle) -> String:
	if cycle.colony == null:
		cycle.fail("colony state unavailable")
		return ""
	var building_id: String = str(cycle.worker.get("work_building_id"))
	var tech_id: String = str(cycle.worker.get("work_tech"))
	var record: Dictionary = cycle.colony.call("get_building", building_id)
	if record.is_empty():
		cycle.fail("research bench was removed")
		return ""
	if str(record.get("type", "")) != Buildings.TYPE_RESEARCH_BENCH:
		cycle.fail("target is not a research bench")
		return ""
	if (cycle.colony.call("building_interact_tile", building_id) as Vector2i) != cycle.tile:
		cycle.fail("research bench moved")
		return ""
	# Research is credited only from the bench's own interaction cell. A colonist
	# that never arrived (for example because its path could not be re-planned)
	# must not submit seconds from a distance.
	if (cycle.worker.call("world_tile") as Vector2i) != cycle.tile:
		cycle.fail("not at the research bench interaction cell")
		return ""
	var work_period: float = float(cycle.worker.get("work_period"))
	if bool(cycle.colony.call("research_bench_is_sheltered", building_id)):
		work_period *= Research.SHELTERED_BENCH_FACTOR
	var result: Dictionary = cycle.colony.call("add_research_seconds", tech_id, work_period)
	if not bool(result.get("ok", false)):
		cycle.fail("research target is no longer available")
		return ""
	return tech_id if result.get("completed", false) else ""


static func _check_blueprint(cycle: Cycle, site: String, paused: Callable) -> bool:
	if bool(cycle.colony.call("recheck_blueprint_site", site)):
		return true
	cycle.colony.call("set_blueprint_auto_dispatch_paused", site, true)
	var reason := cycle.tr("Construction paused: the site is no longer suitable.")
	paused.call(reason)
	cycle.fail(reason, false)
	return false


static func build(cycle: Cycle, paused: Callable, advanced: Callable) -> void:
	if cycle.colony == null:
		cycle.fail("colony state unavailable")
		return
	var site: String = str(cycle.worker.get("work_building_id"))
	if site == "":
		cycle.fail("build target lost its site")
		return
	var record: Dictionary = cycle.colony.call("get_building", site)
	if record.is_empty():
		cycle.fail("build site was removed")
		return
	# The planned interaction cell can be outside a multi-tile footprint.
	if not cycle.in_reach(cycle.tile):
		cycle.fail("not standing at the build site")
		return
	if bool(cycle.colony.call("is_complete", site)):
		cycle.fail("build site is already finished")
		return
	if not bool(cycle.colony.call("is_supplied", site)):
		# Materials were removed from under the builder (a demolition elsewhere,
		# a hand-edited save). Stop instead of finishing out of thin air.
		cycle.fail("build site is missing materials")
		return
	if not _check_blueprint(cycle, site, paused):
		return
	var seconds: float = float(cycle.worker.get("work_period"))
	var result: Dictionary = cycle.colony.call("advance_construction", site, seconds)
	if not bool(result.get("ok", false)):
		cycle.fail("construction refused: " + str(result.get("error", "")))
		return
	var completed := bool(result.get("completed", false))
	advanced.call(completed)
	if completed:
		cycle.worker.call("cancel_work")
		cycle.release_auto("construction finished")
		cycle.release_manual()
		cycle.note("finished %s %s" % [str(record.get("type", "")), site])


static func deliver(cycle: Cycle, building_id: String, item: String, carried: int, manual: bool,
		paused: Callable, cargo_changed: Callable) -> void:
	var site: Vector2i = cycle.colony.call("building_interact_tile", building_id)
	if not cycle.in_reach(site):
		cycle.fail("not standing at the blueprint")
		return
	if bool(cycle.colony.call("is_complete", building_id)):
		cycle.fail("blueprint is already finished")
		return
	var missing: Dictionary = cycle.colony.call("missing_materials", building_id)
	if not missing.has(item):
		# Never destroy what the site no longer wants: the load stays carried and
		# the player can drop it somewhere useful.
		cycle.fail("site no longer needs %s" % item)
		return
	var take: int = mini(carried, int(missing[item]))
	if take <= 0:
		cycle.fail("nothing the site still needs")
		return
	if not _check_blueprint(cycle, building_id, paused):
		return
	var result := CargoTransfer.deliver(cycle.colony, cycle.id, building_id, item, take)
	if not result.ok:
		if result.get("restore_failed", false):
			cycle.note("delivery refused AND the load could not be restored")
		cycle.fail(result.error)
		return
	cargo_changed.call()
	cycle.worker.call("cancel_work")
	if manual:
		cycle.release_manual()
	else:
		cycle.release_auto("materials delivered")
	cycle.note("delivered %d %s to %s" % [take, item, building_id])


static func repair(cycle: Cycle, refresh: Callable, sight: Callable, idle: Callable,
		threat: Callable, cargo_changed: Callable) -> void:
	var actor := cycle.worker
	var tile := cycle.tile
	var id := cycle.id
	var wall := str(actor.get("work_building_id"))
	var key := "repair:" + wall
	var cargo_id := str(actor.get_meta("wood_wall_repair_cargo", ""))
	var wall_kind := str(actor.get_meta("wall_repair_type", ""))
	var profile := Buildings.repair_profile(wall_kind)
	var recheck_fog := wall_kind == Buildings.TYPE_WOOD_DOOR or bool(profile.get("needs_paused_production", false))
	if recheck_fog:
		refresh.call()
	var record: Dictionary = cycle.colony.call("building_at_tile", tile) if cycle.colony != null else {}
	if (recheck_fog and sight.call(tile) != Grid.VISIBLE) \
			or profile.is_empty() or not idle.call(wall, profile) \
			or str(record.get("type", "")) != wall_kind or str(cycle.jobs.manual_claims.get(id, "")) != key or str(cycle.scheduler.call("owner_of", key)) != id \
			or str(record.get("id", "")) != wall or not Cycle.adjacent(actor.call("world_tile"), tile) \
			or cargo_id.is_empty() or str(cycle.colony.call("cargo_id_of", id)) != cargo_id:
		cycle.fail("Wall repair is no longer available", false)
		cycle.release_manual()
		return
	var repeat := str(actor.get("work_tech")) == "repair_repeat"
	if repeat and (threat.call(actor.call("world_tile")) or threat.call(tile)):
		cycle.fail(cycle.tr("Repair stopped: a threat is nearby"), false)
		cycle.release_manual()
		return
	var spent := float(actor.get_meta("wood_wall_repair_seconds", 0.0)) + float(actor.get("work_period"))
	actor.set_meta("wood_wall_repair_seconds", spent)
	if spent + Colony.PROGRESS_EPSILON < float(profile.seconds):
		return
	var restored := int(cycle.colony.call("repair_wall_from_cargo", wall, id, cargo_id, wall_kind))
	if restored > 0:
		cargo_changed.call()
		if repeat:
			var left := int(actor.get_meta("repair_logs_left", 0)) - 1
			actor.set_meta("repair_logs_left", left)
			if left > 0 and str(cycle.colony.call("cargo_id_of", id)) == cargo_id \
					and int(cycle.colony.call("building_health", wall)) < FrontierRules.structure_max(wall_kind):
				actor.set_meta("wood_wall_repair_seconds", 0.0)
				return
		actor.call("cancel_work")
	else:
		cycle.fail("Wall repair is no longer available", false)
	cycle.release_manual()
