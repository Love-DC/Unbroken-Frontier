extends SceneTree

## Exercise work settlement without loading a scene controller or a save slot.
const Actor := preload("res://scripts/dev/colonist.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")
const Chunk := preload("res://scripts/world/chunk_data.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Streamer := preload("res://scripts/world/chunk_streamer.gd")
const Ore := preload("res://scripts/world/surface_ore.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const Scheduler := preload("res://scripts/world/work_scheduler.gd")
const Lifecycle := preload("res://scripts/world/work_lifecycle.gd")
const Cycle := preload("res://scripts/world/work_cycle.gd")
const Transfer := preload("res://scripts/world/cargo_transfer.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Pickup := preload("res://scripts/world/ground_pickup_work.gd")
const Field := preload("res://scripts/world/field_work.gd")
const Meals := preload("res://scripts/world/meal_work.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Search := preload("res://scripts/world/food_search.gd")
const Routes := preload("res://scripts/world/work_routes.gd")

const HERE := Vector2i(3, 3)
const VEIN := HERE + Vector2i.ONE
const MINE := "mine:4,4"
const BERRY := Food.FOOD_ITEM_ID

var actor := Actor.new()
var colony := Colony.new()
var scheduler := Scheduler.new()
var jobs := Lifecycle.new(_worker, func(): return 0.0, _refresh)
var chunk := Chunk.new()
var ground := Streamer.new(false)
var visible := Grid.VISIBLE
var seed_owner := ""
var refreshes := 0
var meals := Meals.new(Routes.new(Callable(), Callable()), _sight, Callable(), _seed_owner, Callable())
var total := 0
var failures := 0


func _worker(_id: String) -> Object:
	return actor


func _refresh() -> void:
	refreshes += 1


func _sight(_tile: Vector2i) -> int:
	return visible


func _seed_owner(_tile: Vector2i) -> String:
	return seed_owner


func _check(value: bool, label: String) -> void:
	total += 1
	if not value:
		failures += 1
		push_error(label)


func _initialize() -> void:
	actor.stable_id = "A"
	actor.global_position = Grid.tile_center_world(HERE)
	ground._active[Coords.chunk_key(Vector2i.ZERO)] = chunk
	colony.ensure_founder_identity("A", "Resident")
	colony.ensure_health_values(["A"])
	_mining()
	_ground_meal()
	_carried_meal()
	_manual_pickup()
	_storage_commit()
	actor.free()
	ground.free()
	print("[WORK_CYCLE] passed=%d/%d" % [total - failures, total])
	quit(1 if failures else 0)


func _start(kind: String, tile: Vector2i, key: String) -> Cycle:
	actor.work_kind = kind
	actor.work_source = "auto"
	actor.has_work_target = true
	actor.work_tile = tile
	scheduler.claim(key, "A")
	jobs.assignments.A = {"key": key, "tile": tile, "job": kind}
	return Cycle.new(actor, tile, colony, scheduler, jobs)


func _mining() -> void:
	_check(chunk.set_surface_ore(VEIN, Ore.ORE_IRON, 2), "set up a real ore vein")
	var cycle := _start("mine", VEIN, MINE)
	_check(Cycle.accepts(actor, VEIN) and not Cycle.accepts(null, VEIN)
		and not Cycle.accepts(actor, HERE), "ignore a delayed completion for a different tile")
	visible = Grid.EXPLORED
	_check(Field.mine(cycle, ground, _sight).is_empty(), "remembered ore needs current sight")
	_check(not Cycle.accepts(actor, VEIN) and scheduler.owner_of(MINE).is_empty()
		and jobs.assignments.is_empty(), "failed target stops the worker and frees the claim")
	_check(jobs.failed_targets.get(MINE) == 1 and refreshes == 1, "refresh memory and charge once")
	visible = Grid.VISIBLE
	actor.global_position = Grid.tile_center_world(Vector2i.ZERO)
	_check(Field.mine(_start("mine", VEIN, MINE), ground, _sight).is_empty(), "refuse a distant vein")
	_check(chunk.get_surface_ore_remaining(VEIN) == 2 and chunk.get_ground_ore_count(VEIN) == 0,
		"failed cycles do not mine or spawn output")
	actor.global_position = Grid.tile_center_world(HERE)
	cycle = _start("mine", VEIN, MINE)
	_check(Field.mine(cycle, ground, _sight).get("ok", false), "a visible diagonal is in reach")
	_check(chunk.get_surface_ore_remaining(VEIN) == 1 and chunk.get_ground_ore_count(VEIN) == 1
		and scheduler.owner_of(MINE) == "A", "one output, one debit, ongoing claim")
	actor.stop()
	cycle.release_auto()


func _eat(target: Dictionary) -> Dictionary:
	var cycle := _start("eat", HERE, target.key)
	jobs.food_targets.A = target
	return meals.eat(cycle, ground, _sight)


func _ground_meal() -> void:
	var key := Search.target_key(HERE)
	_check(ground.add_ground_items_at(HERE, BERRY, 1).ok, "place a single physical serving")
	var before := ground.capture_ground_items_at(HERE, BERRY)
	# This ledger has no food holder yet. Consumption will refuse the credit
	# after removal, forcing a rollback of the actual last stack.
	_check(not colony.has_food_value("A") and _eat({"key": key}).is_empty(), "refuse a missing food holder")
	_check(ground.capture_ground_items_at(HERE, BERRY) == before and jobs.food_targets.is_empty()
		and scheduler.owner_of(key).is_empty(), "restore original stack ID, count and next ordinal")
	colony.ensure_food_values(["A"])
	colony.set_food_value("A", 10.0)
	seed_owner = "B"
	_check(_eat({"key": key}).is_empty() and ground.capture_ground_items_at(HERE, BERRY) == before,
		"another resident's sowing reservation survives an eat attempt")
	seed_owner = ""
	ground.remove_ground_items_at(HERE, BERRY, 1)
	ground.add_ground_items_at(HERE, BERRY, 1)
	var after := ground.capture_ground_items_at(HERE, BERRY)
	_check(before.stacks != after.stacks, "replacement berries have a different identity")
	_check(_eat({"key": key, "ordered_ground_food": before.stacks}).is_empty()
		and ground.capture_ground_items_at(HERE, BERRY) == after and colony.food_value("A") == 10.0,
		"a stale meal order cannot consume an equal-sized replacement")
	_check(jobs.failed_targets.get(key) == 1 and scheduler.owner_of(key).is_empty(),
		"reservation conflicts release without charging the target again")
	var result := _eat({"key": key, "ordered_ground_food": after.stacks})
	_check(result.get("reason") == "berry eaten" and ground.capture_ground_items_at(HERE, BERRY).stacks.is_empty()
		and is_equal_approx(colony.food_value("A"), 10.0 + Food.restore_for(BERRY)), "one serving for one credit")
	actor.stop()
	jobs.release_auto(colony, scheduler, actor)


func _carried_meal() -> void:
	var first := colony.add_cargo("A", BERRY, 1)
	colony.remove_cargo("A", 1)
	var second := colony.add_cargo("A", BERRY, 1)
	var before := colony.food_value("A")
	var target := {"key": "eat:cargo:A", "carried": true, "food_item": BERRY, "cargo_identity": first.cargo_id}
	_check(first.cargo_id != second.cargo_id and _eat(target).is_empty(), "refuse a replacement in cargo")
	_check(colony.cargo_id_of("A") == second.cargo_id and colony.food_value("A") == before
		and scheduler.claims_snapshot().is_empty(), "preserve replacement and clear the obsolete trip")
	target.cargo_identity = second.cargo_id
	_check(_eat(target).get("cargo_changed", false) and colony.cargo_of("A").is_empty()
		and is_equal_approx(colony.food_value("A"), before + Food.restore_for(BERRY)), "eat only the selected cargo")
	actor.stop()
	jobs.release_auto(colony, scheduler, actor)


func _manual_pickup() -> void:
	var key := Cycle.pickup_key(HERE)
	var cycle := Cycle.new(actor, HERE, colony, scheduler, jobs)
	var offer := {"tile": HERE, "stacks": [{"count": 2}]}
	var plan := {"path": [HERE], "goal": HERE}
	var declined := Pickup.start_manual(cycle, {"path": []}, 32, true, false, {})
	_check(not declined.ok and scheduler.owner_of(key) == "" and not jobs.manual_claims.has("A")
		and not jobs.manual_meal_pickups.has("A"), "refused path retains neither claim nor order")
	scheduler.claim(key, "B")
	jobs.manual_claims.B = key
	declined = Pickup.start_manual(cycle, plan, 32, false, false, offer)
	_check(not declined.ok and scheduler.owner_of(key) == "B" and jobs.manual_claims.B == key
		and not jobs.manual_ingredient_pickups.has("A"), "another manual claim cannot be preempted")
	jobs.release_manual(scheduler, "B")
	var accepted := Pickup.start_manual(cycle, plan, 32, false, false, offer)
	offer.stacks[0].count = 9
	_check(accepted.ok and scheduler.owner_of(key) == "A"
		and jobs.manual_ingredient_pickups.get("A", {}).get("stacks", []) == [{"count": 2}],
		"the order owns its original stack snapshot")
	actor.stop()
	cycle.release_manual()
	_check(scheduler.owner_of(key) == "" and jobs.manual_ingredient_pickups.is_empty(),
		"stopping a pickup releases its source and offer together")


func _storage_commit() -> void:
	var site: String = colony.place_building(Buildings.TYPE_WOOD_STORAGE, Vector2i(7, 7)).id
	var wood := Items.ID_WOOD_LOG
	var capacity: int = colony.storage_remaining(site)
	colony.add_storage(site, wood, capacity - 2)
	colony.add_cargo("A", wood, 5)
	var cargo: Dictionary = colony.cargo_of("A")
	var storage: Dictionary = colony.storage_of(site)
	var next_id: int = colony.next_cargo_id
	_check(not Transfer.store(colony, "A", site, wood, 5).ok and colony.storage_of(site) == storage,
		"a partial warehouse acceptance is rolled back before returning")
	_check(not Transfer.store(colony, "A", site, Items.ID_WOOD_PLANK, 2).ok and colony.storage_of(site) == storage,
		"a different item cannot be deposited in place of the carried stack")
	for fault in ["cargo_remove", "storage_add"]:
		var refused := Transfer.store(colony, "A", site, wood, 2, fault)
		_check(not refused.ok and colony.storage_of(site) == storage and colony.cargo_of("A") == cargo
			and colony.next_cargo_id == next_id, "rollback keeps both ledgers and ids: " + fault)
	var committed := Transfer.store(colony, "A", site, wood, 2)
	_check(committed.ok and colony.storage_total(site, wood) == capacity and colony.carried_count("A") == 3
		and colony.cargo_id_of("A") == cargo.cargo_id, "commit only the agreed amount and retain the remainder")
