extends SceneTree

# Controlled fatigue and a finished bed, but both orders use the production
# context menu and the normal path/job/rest simulation.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const WOOD := "wood.log"
var checks := 0
var passes := 0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var mode := args[1] if args.size() == 2 else "leave"
	if args.is_empty() or args.size() > 2 or args[0] != "--uf-bed-incumbent" or mode not in ["leave", "death"] \
			or Guard.exact_home("uf-bed-incumbent.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		quit(2)
		return
	for _i in 12:
		await process_frame
	var world := current_scene
	if world == null or not world.has_method("colonist_ids") or not world.call("start_new_world", "bed_incumbent"):
		quit(2)
		return
	for _i in 40:
		await process_frame
	await exercise(world, mode)
	print("UF_BED_INCUMBENT mode=", mode, " passed=", passes, " total=", checks)
	quit(0 if checks == 14 and passes == checks else 1)

func exercise(world: Node, mode: String) -> void:
	var colony: Object = world.call("colony_object")
	var actors: Node = world.get_node("Colonists")
	var later := actors.get_child(0)
	var prior := actors.get_child(1)
	var later_id := str(later.get("stable_id"))
	var prior_id := str(prior.get("stable_id"))
	for id in world.call("colonist_ids"):
		for job in ["construction", "hauling", "production", "foraging", "chopping", "mining"]:
			world.call("set_work_priority", id, job, 0)
	world.call("set_player_simulation_speed", 3.0)
	world.call("select_colonist", 0)
	var site: Dictionary = {}
	for point in [Vector2i(999,999), Vector2i(-3, 3), Vector2i(-6, 7), Vector2i(-7, 10)]:
		if point.x != 999:
			var menu := await open_context(world, point)
			var target: Dictionary = menu.get("target", {})
			if target.get("kind") != "tile" or not target.get("visible", false) \
					or not target.get("walkable", false) or not (menu.get("actions", []) as Array).is_empty():
				continue
			world.call("_right_click_at_screen", root.get_canvas_transform() * Memory.tile_center_world(point))
			if not await wait_for(func(): return later.call("world_tile") == point):
				continue
		site = find_bed_site(world, colony, later, prior)
		if not site.is_empty():
			break
	var bed_id := str(site.get("id", ""))
	var bed_tile: Vector2i = site.get("bed", Vector2i.ZERO)
	var selected_tree: Vector2i = site.get("tree", Vector2i.ZERO)
	if not check(bed_id != "" and world.call("is_building_complete", bed_id),
			"finished fixture bed on a real natural tree approach square"):
		return
	world.call("select_colonist", 1)
	if not check(bool(world.call("debug_set_energy", prior_id, 50.0))
			and await context(world, bed_tile, "rest_at_bed"), "resident 1 explicitly requests this bed"):
		return
	if not check(await wait_for(func(): return bool(prior.get("is_resting")) and prior.call("world_tile") == bed_tile),
			"resident 1 actually arrives and rests first"):
		return
	var first := float(colony.call("energy_value", prior_id))
	if not check((world.call("_bed_resting_ids") as Array) == [prior_id]
			and await wait_for(func(): return float(colony.call("energy_value", prior_id)) > first + 0.02),
			"prior sleeper receives actual bed recovery before overlap"):
		return
	world.call("select_colonist", 0)
	var menu: Dictionary = await open_context(world, selected_tree)
	var logs := int(world.call("ground_item_count", selected_tree, WOOD))
	if not check((menu.get("actions", []) as Array).any(func(a): return a.id == "chop_tree")
			and bool(world.call("debug_set_energy", later_id, 21.0))
			and bool(world.call("execute_context_action", "chop_tree").get("ok", false)),
			"later resident receives the visible natural tree order, not a command to occupy the bed"):
		return
	if not check(await wait_for(func(): return (int(world.call("ground_item_count", selected_tree, WOOD)) > logs
			and later.call("world_tile") == bed_tile and bool(later.get("is_resting"))
			and prior.call("world_tile") == bed_tile and bool(prior.get("is_resting")))),
			"later resident finishes chopping and starts ordinary rest on the occupied square"):
		return
	check((world.call("_bed_resting_ids") as Array) == [prior_id],
		"later regular rest cannot steal incumbent's bed recovery")
	world.call("set_simulation_paused", true)
	var frozen_clock := float(world.call("simulation_time"))
	var before_queries: Dictionary = (world.get("_bed_recovery_by_id") as Dictionary).duplicate()
	var readonly := true
	for _i in 18:
		world.call("work_report") # same row producer read by the HUD
		readonly = readonly and (world.call("_bed_resting_ids") as Array) == [prior_id]
		await process_frame
	check(readonly and before_queries == world.get("_bed_recovery_by_id")
		and is_equal_approx(float(world.call("simulation_time")), frozen_clock),
		"repeated HUD reads during actual pause neither transfer credit nor advance time")
	world.call("set_simulation_paused", false)
	var a := float(colony.call("energy_value", prior_id))
	var b := float(colony.call("energy_value", later_id))
	for _i in 30:
		await process_frame
	check(float(colony.call("energy_value", prior_id)) - a > float(colony.call("energy_value", later_id)) - b,
		"incumbent maintains the faster actual rate across the same simulation interval")
	if mode == "death":
		if not check(float(world.call("apply_colonist_damage", prior_id, 100.0)) > 0.0
				and not bool(colony.call("is_alive", prior_id)) and not bool(prior.get("is_resting")),
				"original sleeper dies through the actual damage entry"):
			return
	else:
		world.call("select_colonist", 1)
		var destination := Vector2i(999,999)
		for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var spot: Vector2i = bed_tile + offset
			var options := await open_context(world, spot)
			var target: Dictionary = options.get("target", {})
			if target.get("kind") == "tile" and target.get("visible", false) and target.get("walkable", false) \
					and (options.get("actions", []) as Array).is_empty():
				world.call("_right_click_at_screen", root.get_canvas_transform() * Memory.tile_center_world(spot))
				destination = spot
				break
		if not check(destination.x != 999 and await wait_for(func(): return prior.call("world_tile") == destination),
				"incumbent leaves via the ordinary empty-ground move action"):
			return
	check((world.call("_bed_resting_ids") as Array) == [later_id], "remaining resident can now benefit from the freed bed")
	check(bool(world.call("demolish_building", bed_id)) and (world.call("_bed_resting_ids") as Array).is_empty(),
		"normal demolition removes the bed benefit without stale occupancy")
	var rebuilt: Dictionary = world.call("place_building", "wood_bed", bed_tile)
	var new_bed := str(rebuilt.get("id", ""))
	check(bool(rebuilt.get("ok", false)) and new_bed != bed_id and await wait_for(func():
		var current: Dictionary = world.get("_bed_recovery_by_id")
		return current.get(new_bed, "") == later_id and not current.has(bed_id)),
		"rebuild at the same tile uses a new ID with no inherited claim")
	check(bool(world.call("start_new_world", "bed_incumbent_other"))
		and (world.get("_bed_recovery_by_id") as Dictionary).is_empty()
		and (world.call("_bed_resting_ids") as Array).is_empty(), "different colony starts without a stale runtime beneficiary")

func find_bed_site(world: Node, colony: Object, later: Node, prior: Node) -> Dictionary:
	var selected_tree := Vector2i(999,999)
	var bed_tile := Vector2i(999,999)
	var bed_id := ""
	var at: Vector2i = later.call("world_tile")
	for radius in range(2, 9):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := at + Vector2i(x, y)
				var offer: Dictionary = world.call("_tree_chop_offer", tile)
				if not offer.has("plan"):
					continue
				var spot: Vector2i = offer.plan.goal
				if spot == at or spot == prior.call("world_tile") or not bool(colony.call("can_place", "wood_bed", spot).get("ok", false)):
					continue
				if not bool(world.call("find_path", prior.call("world_tile"), spot, 1024).get("ok", false)):
					continue
				var placed: Dictionary = world.call("place_building", "wood_bed", spot)
				if not bool(placed.get("ok", false)):
					continue
				bed_id = str(placed.id)
				bed_tile = spot
				selected_tree = tile
				break
			if bed_id != "":
				break
		if bed_id != "":
			break

	return {"id":bed_id, "tree":selected_tree, "bed":bed_tile} if bed_id != "" else {}


func context(world: Node, tile: Vector2i, command: String) -> bool:
	var options := await open_context(world, tile)
	if not (options.get("actions", []) as Array).any(func(x): return x.id == command):
		return false
	return bool(world.call("execute_context_action", command).get("ok", false))

func open_context(world: Node, tile: Vector2i) -> Dictionary:
	var position := Memory.tile_center_world(tile)
	world.call("debug_move_camera", position)
	for _i in 4:
		await process_frame
	return world.call("context_actions_at_screen", root.get_canvas_transform() * position)

func wait_for(predicate: Callable, frames: int = 440) -> bool:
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
