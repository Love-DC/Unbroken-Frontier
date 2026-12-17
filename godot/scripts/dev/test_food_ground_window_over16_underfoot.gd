extends SceneTree

# Controlled stock geometry and initial hunger, real visibility and dispatch.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const Food = preload("res://scripts/world/food_config.gd")
const BERRY := "food.berry"
const MEAL := "food.meal"
var checks := 0
var passes := 0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var profile := Guard.windows_exact_home("uf-ci-food-ground-window-", "UF_CI_FOOD_GROUND_WINDOW_PROFILE") \
		if OS.get_name() == "Windows" else Guard.exact_home("uf-food-ground-window.")
	var args := OS.get_cmdline_user_args()
	var mode := args[1] if args.size() == 2 else "later"
	if args.is_empty() or args.size() > 2 or args[0] != "--uf-food-ground-window" \
			or mode not in ["later", "first", "wrap", "underfoot"] \
			or profile == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		quit(2)
		return
	for _i in 12:
		await process_frame
	var world := current_scene
	if world == null or not world.has_method("colonist_ids") or not world.call("start_new_world", "food_ground_window"):
		quit(2)
		return
	for _i in 40:
		await process_frame
	await exercise(world, mode)
	var expected := 10 if mode == "later" else (13 if mode == "wrap" else 11)
	print("UF_FOOD_GROUND_WINDOW mode=", mode, " passed=", passes, " total=", checks)
	quit(0 if checks == expected and passes == checks else 1)

func exercise(world: Node, mode: String) -> void:
	var actor := world.get_node("Colonists").get_child(0)
	var id := str(actor.get("stable_id"))
	var colony: Object = world.call("colony_object")
	var streamer: Object = world.get_node("ChunkStreamer")
	for cid in world.call("colonist_ids"):
		for job in ["construction", "hauling", "production", "foraging", "chopping", "mining"]:
			world.call("set_work_priority", cid, job, 0)
	world.call("set_emergency_foraging", false)
	world.call("set_player_simulation_speed", 3.0)
	var origin: Vector2i = actor.call("world_tile")
	var wall: Array[Vector2i] = []
	var blocked: Array[Vector2i] = []
	# Eight enclosed original squares, with two food stack types per square.
	for top in range(-6, -3):
		for left in range(-5, 1):
			wall.clear()
			blocked.clear()
			var legal := true
			for y in 4:
				for x in 6:
					var v := origin + Vector2i(left + x, top + y)
					if world.call("tile_state", v) != Memory.VISIBLE:
						legal = false
					if y == 0 or y == 3 or x == 0 or x == 5:
						legal = legal and bool(colony.call("can_place", "wood_wall", v).get("ok", false))
						wall.append(v)
					else:
						blocked.append(v)
			if legal:
				break
			wall.clear()
			blocked.clear()
		if not wall.is_empty():
			break
	if not check(wall.size() == 16 and blocked.size() == 8, "found a naturally legal visible enclosure"):
		return
	var placed := true
	for v in wall:
		placed = bool(world.call("place_building", "wood_wall", v).get("ok", false)) and placed
	if not check(placed, "all test walls are actually present"):
		return
	var locked := true
	var supplied := true
	for v in blocked:
		for item in [MEAL, BERRY]:
			supplied = bool(world.call("debug_add_ground_items", v, item, 1).get("ok", false)) and supplied
		for dy in [-1, 0, 1]:
			for dx in [-1, 0, 1]:
				var goal := v + Vector2i(dx, dy)
				if bool(world.call("find_path", origin, goal, Food.FOOD_PATH_BUDGET).get("ok", false)):
					locked = false
	if not check(supplied and locked, "sixteen fixture stacks and every legal approach really fenced off"):
		return
	var accessible := Vector2i(999, 999)
	for offset in [Vector2i(0, 2), Vector2i(2, 2), Vector2i(-2, 2), Vector2i(3, 1), Vector2i(0, 4)]:
		var v: Vector2i = origin + offset
		if world.call("tile_state", v) == Memory.VISIBLE and bool(world.call("find_path", origin, v + Vector2i.DOWN, Food.FOOD_PATH_BUDGET).get("ok", false)):
			accessible = v
			break
	if mode == "underfoot":
		accessible = origin
	if not check(accessible.x != 999 and world.call("debug_add_ground_items", accessible, MEAL, 1).get("ok", false),
			"another real visible meal with independently verified path"):
		return
	var accept := Callable(world, "_accept_food_stack")
	var all: Array = streamer.call("active_ground_stacks", 17, accept)
	var prefix: Array = streamer.call("active_ground_stacks", 16, accept)
	if not check(all.size() == 17 and prefix == all.slice(0, 16) and all[16].tile == accessible
			and prefix.all(func(x): return blocked.has(x.tile)), "seventeenth visible stack is the only reachable one"):
		return
	if mode == "first":
		# Replace one fenced-off berry with a berry sharing the later meal's
		# reachable tile. The stable order puts berry 16th and meal 17th, so
		# both arms must choose the same type without fixture-dependent A* ties.
		var old_berry: Dictionary = {}
		for stack: Dictionary in prefix:
			if stack.item_type_id == BERRY:
				old_berry = stack
				break
		var transfer := not old_berry.is_empty() and bool(streamer.call("remove_ground_items_at",
			old_berry.tile, BERRY, 1).get("ok", false)) \
			and bool(world.call("debug_add_ground_items", accessible, BERRY, 1).get("ok", false))
		prefix = streamer.call("active_ground_stacks", 16, accept)
		if not check(transfer and prefix.size() == 16 and prefix.back().tile == accessible
				and prefix.back().item_type_id == BERRY and int(world.call("ground_item_count", accessible, MEAL)) == 1,
				"first-page berry and next-page meal share the single reachable square"):
			return
	if not check(bool(world.call("debug_set_food", id, Food.SEEK_THRESHOLD - 2.0)) and bool(colony.call("should_seek_food", id)),
			"initial hunger fixture and normal seek eligibility"):
		return
	if mode == "wrap":
		if not check(await wait_for(func(): return (world.get("_food_ground_after") as Dictionary).has(id), 180),
				"this resident alone advanced its completed first window"):
			return
		if not check(bool(streamer.call("remove_ground_items_at", accessible, MEAL, 1).get("ok", false)),
				"last page's only pile disappears before next dispatch"):
			return
		if not check(open_enclosure(world, colony, origin, wall, blocked),
				"unblocked a previously fenced first-window source"):
			return
	var observed := {"own_food_target": false, "left_square": false}
	var fed := func() -> bool:
		observed.left_square = bool(observed.left_square) or actor.call("world_tile") != origin
		if str(actor.get("work_kind")) == "eat" and actor.get("work_tile") == origin:
			observed.own_food_target = true
		return float(colony.call("food_value", id)) > Food.SEEK_THRESHOLD + 15.0
	var consumed := await wait_for(fed, 180)
	check(consumed, "normal dispatch restored the same resident's satiety with a real item")
	if mode == "underfoot":
		check(bool(observed.own_food_target) and not bool(observed.left_square) and actor.call("world_tile") == origin,
			"assigned the seventeenth pile at the standing cell and never left it")
	if mode in ["later", "underfoot"]:
		check(int(world.call("ground_item_count", accessible, MEAL)) == 0, "only the seventeenth source was eaten")
		check(prefix.all(func(x): return int(world.call("ground_item_count", x.tile, x.item_type_id)) == 1),
			"all sixteen inaccessible stacks stay untouched")
	else:
		var missing: Array = prefix.filter(func(x): return int(world.call("ground_item_count", x.tile, x.item_type_id)) == 0)
		check(missing.size() == 1 and (mode != "first" or (missing[0].tile == accessible
				and missing[0].item_type_id == BERRY)), "ate exactly one first-window item " + str(missing))
		check(int(world.call("ground_item_count", accessible, MEAL)) == (1 if mode == "first" else 0),
			"unneeded later meal remains, or is never recreated after fixture removal")
	check((colony.call("cargo_of", id) as Dictionary).is_empty(), "no duplicate food was created")


func open_enclosure(world: Node, colony: Object, here: Vector2i,
		wall: Array[Vector2i], food_tiles: Array[Vector2i]) -> bool:
	# Remove the southern edge only; route checks still use live walkability.
	var bottom: int = wall.back().y
	for v in wall:
		if v.y != bottom:
			continue
		var record: Dictionary = colony.call("building_at_tile", v)
		if not record.is_empty():
			world.call("demolish_building", str(record.id))
	for v in food_tiles:
		for offset in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			if bool(world.call("find_path", here, v + offset, Food.FOOD_PATH_BUDGET).get("ok", false)):
				return true
	return false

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
