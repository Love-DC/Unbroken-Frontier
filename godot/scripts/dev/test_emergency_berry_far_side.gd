extends SceneTree

# Controlled food shortage on the normal new-world seed. The test builds
# obstruction and reserves alternative bushes; the target naturally grows.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Food = preload("res://scripts/world/food_config.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const World = preload("res://scripts/dev/colony_exploration.gd")
const Navigation = preload("res://scripts/world/navigation_service.gd")
const BERRY := "food.berry"
var checks := 0
var passes := 0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var mode := args[1] if args.size() == 2 else "open"
	if args.is_empty() or args.size() > 2 or args[0] != "--uf-emergency-berry-far-side" \
			or mode not in ["open", "sealed", "reserved"] \
			or Guard.exact_home("uf-emergency-berry-far-side.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		quit(2)
		return
	for _i in 12:
		await process_frame
	var world := current_scene
	if world == null or not world.has_method("colonist_ids") or not world.call("start_new_world", "emergency_far_side"):
		quit(2)
		return
	for _i in 40:
		await process_frame
	await exercise(world, mode)
	print("UF_EMERGENCY_BERRY_FAR_SIDE mode=", mode, " passed=", passes, " total=", checks)
	quit(0 if checks == (9 if mode == "open" else 10) and passes == checks else 1)

func exercise(world: Node, mode: String) -> void:
	var denied := mode != "open"
	var actor := world.get_node("Colonists").get_child(0)
	var id := str(actor.get("stable_id"))
	var c: Object = world.call("colony_object")
	var scheduler: Object = world.get("scheduler")
	var other := str(world.call("colonist_ids")[1])
	for cid in world.call("colonist_ids"):
		for job in ["construction", "hauling", "production", "foraging", "chopping", "mining"]:
			world.call("set_work_priority", cid, job, 0)
	world.call("set_emergency_foraging", true)
	world.call("set_player_simulation_speed", 3.0)
	var target := Vector2i(-1, 2)
	if not check(await wait_for(func(): return float(world.call("_forage_info", target).get("biomass", 0.0)) >= 1.0, 160),
			"actual naturally grown berry bush is visible"):
		return
	var origin: Vector2i = actor.call("world_tile")
	var nav: Object = world.get("navigation")
	var choices: Array = []
	for y in [-1, 0, 1]:
		for x in [-1, 0, 1]:
			if x == 0 and y == 0:
				continue
			var tile := target + Vector2i(x, y)
			choices.append({"tile":tile, "estimate": float(nav.call("estimate_cost", origin, tile).get("cost", 0.0))})
	# Match the controller's exact tie-break: y before x, not Vector2i x before y.
	choices.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if absf(a.estimate - b.estimate) > 0.0001:
			return a.estimate < b.estimate
		return a.tile.y < b.tile.y if a.tile.y != b.tile.y else a.tile.x < b.tile.x
	)
	var placed := true
	for j in range(Food.FOOD_APPROACH_PROBES):
		var tile: Vector2i = choices[j].tile
		if bool(world.call("is_tile_walkable", tile)):
			placed = bool(world.call("place_building", "wood_wall", tile).get("ok", false)) and placed
	if not check(placed, "four nearest approaches naturally impassable or blocked by completed walls"):
		return
	var safe := World.SafeForageWalk.new()
	safe.world = world
	safe.origin = origin
	var safe_nav := Navigation.new()
	safe_nav.configure(safe)
	var valid: Array[Vector2i] = []
	for j in choices.size():
		var tile: Vector2i = choices[j].tile
		var path: Dictionary = safe_nav.find_path(origin, tile, Food.FOOD_PATH_BUDGET)
		if bool(path.get("ok", false)):
			if j < Food.FOOD_APPROACH_PROBES:
				check(false, "nearest blocked approach unexpectedly reachable")
				return
			valid.append(tile)
	if not check(not valid.is_empty(), "far side really reachable through the same safe nav predicate"):
		return
	if mode == "sealed":
		var closed := true
		for tile: Vector2i in valid:
			closed = bool(world.call("place_building", "wood_wall", tile).get("ok", false)) and closed
		for entry: Dictionary in choices:
			if bool(safe_nav.find_path(origin, entry.tile, Food.FOOD_PATH_BUDGET).get("ok", false)):
				closed = false
		if not check(closed and world.call("tile_state", target) == Memory.VISIBLE,
				"fully sealed bush still visible but no original safe route"):
			return
	var other_claims := 0
	var radius := int(world.get("fog").vision_radius)
	for y in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			var tile := origin + Vector2i(x, y)
			if tile != target and x*x+y*y<=radius*radius and float(world.call("_forage_info", tile).get("biomass", 0.0)) >= 1.0:
				var key := str(world.call("_berry_key", tile))
				if bool(scheduler.call("claim", key, other)):
					other_claims += 1
	if not check(other_claims > 0 and int(c.call("storage_total_all", BERRY)) == 0
			and int(c.call("storage_total_all", Food.MEAL_ITEM_ID)) == 0
			and (world.get_node("ChunkStreamer").call("active_ground_stacks", 16,
				Callable(world, "_accept_food_stack")) as Array).is_empty(), "zero stored/ground food and other visible bushes reserved"):
		return
	var target_key := str(world.call("_berry_key", target))
	if mode == "reserved" and not check(bool(scheduler.call("claim", target_key, other)),
			"other living resident owns the otherwise reachable bush"):
		return
	var starting_biomass := float(world.call("_forage_info", target).get("biomass", 0.0))
	if not check(bool(world.call("debug_set_food", id, 10.0))
			and bool(c.call("should_seek_food", id)), "controlled hunger enables normal emergency dispatch"):
		return
	var witness := {"work": false, "last_biomass": starting_biomass, "sampled_harvest": false}
	var fed := func() -> bool:
		if str(actor.get("work_kind")) == "emergency_forage" and actor.get("work_tile") == target:
			witness.work = true
		var biomass := float(world.call("_forage_info", target).get("biomass", 0.0))
		if biomass > 0.0 and biomass < float(witness.last_biomass) - 0.5:
			witness.sampled_harvest = true
		witness.last_biomass = biomass
		return not bool(c.call("should_seek_food", id))
	var recovered := await wait_for(fed, 170)
	check(bool(witness.work) != denied, "normal emergency task requires an actual safe route")
	check((not recovered and bool(c.call("should_seek_food", id))) if denied
		else (recovered and float(c.call("food_value", id)) > Food.SEEK_THRESHOLD
			and valid.has(actor.call("world_tile"))),
		"same actor actually arrives at a safe far-side stance and recovers only with permission")
	check(bool(witness.sampled_harvest) != denied and int(world.call("ground_item_count", target, BERRY)) == 0,
		"one real reachable berry harvested and consumed; the sealed bush untouched")
	check((c.call("cargo_of", id) as Dictionary).is_empty()
			and str(scheduler.call("owner_of", target_key)) == (other if mode == "reserved" else ""),
		"no cargo and no new claim; an existing reservation stays with its owner")

func wait_for(predicate: Callable, frames: int) -> bool:
	for _i in frames:
		if predicate.call():
			return true
		await process_frame
	return false

func check(ok: bool, label: String) -> bool:
	checks += 1
	if ok:
		passes += 1
	print("PASS " if ok else "FAIL ", label)
	return ok
