extends SceneTree

## Isolated two-stage satiety recovery. Geometry, damaged/need values and
## stocked pantry are controlled; eating, food deduction and resting are live.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const Food = preload("res://scripts/world/food_config.gd")
const Rest = preload("res://scripts/world/rest_config.gd")
const BERRY := "food.berry"
const MEAL := "food.meal"
var checks := 0
var passes := 0
var world: Node

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var profile := Guard.windows_exact_home("uf-ci-rest-after-two-", "UF_CI_REST_AFTER_TWO_PROFILE") \
		if OS.get_name() == "Windows" else Guard.exact_home("uf-rest-after-two.")
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or args[0] != "--uf-rest-after-two" or args[1] not in ["chain", "single", "cancel", "bed_removed"] \
			or profile == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		quit(2)
		return
	for _i in 12:
		await process_frame
	world = current_scene
	if world == null or not world.has_method("colonist_ids") or not world.call("start_new_world", "rest_after_two"):
		quit(2)
		return
	for _i in 40:
		await process_frame
	await exercise(args[1])
	print("UF_REST_AFTER_TWO mode=", args[1], " passed=", passes, " total=", checks)
	quit(0 if checks >= 5 and passes == checks else 1)

func exercise(mode: String) -> void:
	var actor := world.get_node("Colonists").get_child(0)
	var id := str(actor.get("stable_id"))
	var c: Object = world.call("colony_object")
	for cid in world.call("colonist_ids"):
		for job in ["construction", "hauling", "production", "foraging", "chopping", "mining"]:
			world.call("set_work_priority", cid, job, 0)
	world.call("set_emergency_foraging", false)
	world.call("select_colonist", 0)
	world.call("set_player_simulation_speed", 3.0)
	var origin: Vector2i = actor.call("world_tile")
	var bed := place("wood_bed", origin, 2)
	var pantry := place("wood_food_bin", origin, 4)
	if not check(bed != "" and pantry != "", "visible completed bed and separate pantry"):
		return
	var bed_tile: Vector2i = c.call("building_origin", bed)
	var food := MEAL if mode == "single" else BERRY
	if not check(bool(c.call("add_storage", pantry, food, 1).get("ok")) and world.call("debug_set_energy", id, 55.0),
			"stock and mid-hysteresis energy fixture"):
		return
	var spot := Memory.tile_center_world(bed_tile)
	world.call("debug_move_camera", spot)
	for _i in 4:
		await process_frame
	world.call("context_actions_at_screen", root.get_canvas_transform() * spot)
	if not check(bool(world.call("execute_context_action", "rest_at_bed").get("ok"))
			and await wait_for(func(): return bool(actor.get("is_resting")) and actor.call("world_tile") == bed_tile),
			"real selected-bed menu order and travel"):
		return
	if not check(world.call("debug_set_food", id, 0.0)
			and await wait_for(func(): return (int(c.call("storage_total", pantry, food)) == 0
				and float(c.call("food_value", id)) > 12.0 and str(actor.get("work_kind")) != "eat")),
			"first actual food consumed, from same pantry"):
		return
	if mode != "single":
		if not check(bool(c.call("should_seek_food", id)) and not bool(actor.get("is_resting"))
				and not bool(c.call("should_rest", id)), "one berry leaves hunger, and actor is in rest hysteresis gap"):
			return
		if mode == "cancel":
			var from: Vector2i = actor.call("world_tile")
			var moved := false
			for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var goal: Vector2i = from + offset
				if goal != bed_tile and bool(world.call("command_selected_move", Memory.tile_center_world(goal))):
					moved = await wait_for(func(): return actor.call("world_tile") == goal and not bool(actor.get("has_move_target")))
					if moved:
						break
			if not check(moved, "player redirect really completes between meals"):
				return
		if mode == "bed_removed":
			if not check(bool(world.call("demolish_building", bed)), "original rest bed removed between meals"):
				return
		if not check(bool(c.call("add_storage", pantry, MEAL, 1).get("ok"))
				and await wait_for(func(): return (int(c.call("storage_total", pantry, MEAL)) == 0
					and not bool(c.call("should_seek_food", id)) and str(actor.get("work_kind")) != "eat")),
				"second real meal clears hunger"):
			return
	if mode in ["cancel", "bed_removed"]:
		for _i in 40:
			await process_frame
		check(not bool(actor.get("is_resting")) and str(actor.get("work_source")) not in ["rest_travel", "chosen_bed_travel"],
			"invalidated rest intention is not resurrected")
	else:
		if check(await wait_for(func(): return bool(actor.get("is_resting")) and actor.call("world_tile") == bed_tile, 220),
				"returns to the same bed and resumes rest"):
			var recovered := float(c.call("energy_value", id))
			check(await wait_for(func(): return float(c.call("energy_value", id)) > recovered + 0.01, 120),
				"same resident actually recovers energy on bed")

func place(type: String, from: Vector2i, radius: int) -> String:
	for delta in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN, Vector2i(1, 1), Vector2i(-1, -1)]:
		var point: Vector2i = from + delta * radius
		if world.call("tile_state", point) != Memory.VISIBLE:
			continue
		var result: Dictionary = world.call("place_building", type, point)
		if bool(result.get("ok", false)):
			return str(result.id)
	return ""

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
