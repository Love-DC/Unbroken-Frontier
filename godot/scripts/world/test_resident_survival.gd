extends SceneTree

const Needs := preload("res://scripts/world/resident_needs.gd")
const Rest := preload("res://scripts/world/resident_rest.gd")
const Routes := preload("res://scripts/world/work_routes.gd")
const Scheduler := preload("res://scripts/world/work_scheduler.gd")
const Lifecycle := preload("res://scripts/world/work_lifecycle.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")
const Actor := preload("res://scripts/dev/colonist.gd")

var resident := Actor.new()
var ledger := Colony.new()
var scheduler := Scheduler.new()
var orders := Lifecycle.new(_lookup, func(): return 0.0, Callable())
var needs := Needs.new([resident], orders)
var routes := Routes.new(Callable(), Callable())
var rest := Rest.new(needs, orders, routes, 512, func(_tile): return false, func(_actor, _tile): return true)
var deaths := 0
var total := 0
var failures := 0


func _lookup(_id: String) -> Object:
	return resident


func _died(id: String) -> void:
	deaths += 1
	needs.incapacitate(ledger, scheduler, id)


func _check(ok: bool, label: String) -> void:
	total += 1
	if not ok:
		failures += 1
		push_error(label)


func _initialize() -> void:
	resident.stable_id = "A"
	resident.global_position = Grid.tile_center_world(Vector2i.ZERO)
	_check(needs.prepare(ledger).is_empty(), "register founder")
	_check(ledger.has_food_value("A") and ledger.has_energy_value("A") and ledger.is_alive("A"),
		"initialize all needs together")
	var other := Colony.new()
	other.ensure_founder_identity("B", "Other")
	_check(not needs.prepare(other).is_empty() and not resident.incapacitated, "reject foreign roster before adoption")
	_hunger_interrupt()
	_rest_after_meal()
	_recovery()
	_death()
	resident.free()
	print("[RESIDENT_SURVIVAL] passed=%d/%d" % [total - failures, total])
	quit(1 if failures else 0)


func _hunger_interrupt() -> void:
	ledger.set_food_value("A", 1.0)
	ledger.set_energy_value("A", 1.0)
	resident.work_source = "manual"
	resident.has_work_target = true
	resident.work_kind = "mine"
	needs.advance_food(ledger, scheduler, 0.01, _died)
	rest.evaluate(ledger, scheduler, {}, Callable())
	_check(resident.has_work_target and not resident.is_resting, "fatigue and hunger respect a manual order")
	resident.work_source = "auto"
	orders.assignments.A = {"key": "mine:0,1"}
	scheduler.claim("mine:0,1", "A")
	needs.advance_food(ledger, scheduler, 0.01, _died)
	_check(not resident.has_work_target and scheduler.claims_snapshot().is_empty(), "hunger releases auto work")
	_check(orders.notes.A == "looking for food", "preserve interruption reason")


func _rest_after_meal() -> void:
	var bed: String = ledger.place_building(Buildings.TYPE_WOOD_BED, Vector2i.ZERO).id
	_check(not bed.is_empty(), "place a completed bed")
	orders.food_targets.A = {"resume_rest": true, "rest_bed": bed}
	rest.finish_meal(ledger, scheduler, {}, resident, "A", "")
	_check(rest.resume_after_food.get("A") == bed and not resident.is_resting, "another meal is still needed")
	ledger.set_food_value("A", 95.0)
	rest.finish_meal(ledger, scheduler, {}, resident, "A", "")
	_check(resident.is_resting and rest.resume_after_food.is_empty(), "resume the chosen bed once fed")
	rest.advance_energy(ledger, scheduler, 0.1, {}, Callable())
	_check(rest.recovering_by_bed.get(bed) == "A", "record the live bed occupant")
	rest.reset()
	_check(rest.recovering_by_bed.is_empty(), "forget the previous world's bed")


func _recovery() -> void:
	ledger.set_energy_value("A", 100.0)
	needs.damage(ledger, "A", 10.0, _died)
	var bed: String = ledger.buildings_of_type(Buildings.TYPE_WOOD_BED)[0]
	var plan := {"path": [], "tile": Vector2i.ZERO}
	_check(rest.start_chosen(ledger, scheduler, resident, "A", bed, plan, true), "begin injury recovery")
	rest.evaluate(ledger, scheduler, {}, Callable())
	_check(resident.work_source == Rest.RECOVERY_BED_REST, "full energy does not end injury recovery")
	ledger.recover_health("A", 10.0)
	rest.evaluate(ledger, scheduler, {}, Callable())
	_check(not resident.has_meta("selected_recovery_bed"), "end injury recovery at full health")


func _death() -> void:
	orders.claim_manual(ledger, scheduler, "A", "mine:0,1")
	needs.damage(ledger, "A", 1000.0, _died)
	needs.damage(ledger, "A", 1000.0, _died)
	_check(deaths == 1 and resident.incapacitated and not resident.is_resting, "one death transition")
	_check(needs.living_ids(ledger).is_empty() and scheduler.claims_snapshot().is_empty(),
		"death clears reservations and removes the actor from survival ticks")
