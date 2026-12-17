extends SceneTree

## Controlled hunger fixture. No elapsed-time shortcut is claimed as natural
## fresh hunger: the actor follows the normal food scheduler and ground ledger.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const Food = preload("res://scripts/world/food_config.gd")
const MEAL := "food.meal"
var checks := 0
var passes := 0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var profile := Guard.windows_exact_home("uf-ci-food-underfoot-", "UF_CI_FOOD_UNDERFOOT_PROFILE") \
		if OS.get_name() == "Windows" else Guard.exact_home("uf-food-underfoot.")
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-food-underfoot"]) \
			or profile == "" \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		quit(2)
		return
	for _i in 12:
		await process_frame
	var world := current_scene
	if world == null or not world.has_method("colonist_ids") or not bool(world.call("start_new_world", "food_underfoot")):
		quit(2)
		return
	for _i in 40:
		await process_frame
	await prove(world)
	print("UF_FOOD_UNDERFOOT passed=", passes, " total=", checks)
	quit(0 if checks == 13 and passes == checks else 1)

func prove(world: Node) -> void:
	var actor := world.get_node("Colonists").get_child(0)
	var id := str(actor.get("stable_id"))
	var colony: Object = world.call("colony_object")
	for cid in world.call("colonist_ids"):
		for job in ["construction", "hauling", "production", "foraging", "chopping", "mining"]:
			world.call("set_work_priority", cid, job, 0)
	world.call("set_emergency_foraging", false)
	world.call("select_colonist", 0)
	world.call("set_player_simulation_speed", 3.0)
	var spot := Vector2i(999, 999)
	var here: Vector2i = actor.call("world_tile")
	for dy in range(-5, 6):
		for dx in range(-5, 6):
			if maxi(absi(dx), absi(dy)) < 3:
				continue
			var trial := here + Vector2i(dx, dy)
			if not bool(world.call("is_tile_walkable", trial)):
				continue
			var legal := true
			for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				if not bool(colony.call("can_place", "wood_wall", trial + offset).get("ok", false)):
					legal = false
			if legal and bool(world.call("command_selected_move", Memory.tile_center_world(trial))):
				spot = trial
				break
		if spot.x != 999:
			break
	if not check(spot.x != 999 and await wait_for(func(): return actor.call("world_tile") == spot),
			"selected colonist actually arrives at a normal walkable tile"):
		return
	for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var placed: Dictionary = world.call("place_building", "wood_wall", spot + offset)
		if not check(bool(placed.get("ok", false)), "placed blocking fixture " + str(offset)):
			return
	var surrounding := true
	for yy in [-1, 0, 1]:
		for xx in [-1, 0, 1]:
			if xx == 0 and yy == 0:
				continue
			var path: Dictionary = world.call("find_path", spot, spot + Vector2i(xx, yy), 256)
			surrounding = surrounding and not bool(path.get("ok", false))
	if not check(surrounding and actor.call("world_tile") == spot, "all neighboring terrain routes truly blocked"):
		return
	var seeded: Dictionary = world.call("debug_add_ground_items", spot, MEAL, 1)
	if not check(bool(seeded.get("ok", false)) and int(world.call("ground_item_count", spot, MEAL)) == 1
			and world.call("tile_state", spot) == Memory.VISIBLE, "visible prepared meal is on the actor's square"):
		return
	var before := Food.SEEK_THRESHOLD - 1
	if not check(bool(world.call("debug_set_food", id, before)) and bool(colony.call("should_seek_food", id)),
			"controlled hungry actor, ordinary seek now allowed"):
		return
	# An existing scheduler reservation is a different scenario: even food
	# beneath the colonist may not be taken while the other actor owns the key.
	var scheduler: Object = world.get("scheduler")
	var other := str(world.call("colonist_ids")[1])
	var key := str(world.call("_food_target_key", spot))
	if not check(bool(scheduler.call("claim", key, other)), "existing food reservation for a second resident"):
		return
	for _i in 45:
		await process_frame
	if not check(world.call("debug_claim_owner", key) == other and int(world.call("ground_item_count", spot, MEAL)) == 1 \
			and float(colony.call("food_value", id)) < before + 1.0, "underfoot meal cannot bypass the reservation"):
		return
	scheduler.call("release", key, other)
	var ate := await wait_for(func(): return int(world.call("ground_item_count", spot, MEAL)) == 0, 260)
	check(ate, "normal seek consumed grounded meal without leaving the square")
	check(float(colony.call("food_value", id)) > before + 30.0 and actor.call("world_tile") == spot,
		"same colonist actually restored food and never left enclosure")
	check((colony.call("cargo_of", id) as Dictionary).is_empty(), "no duplicate cargo created")

func wait_for(predicate: Callable, frames: int = 500) -> bool:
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
