extends SceneTree

# Pure actor diagnostic: no save, world generation, scheduler, or pathfinder.
# Playback traces supply the same simulated elapsed time in unequal partitions.
const Actor := preload("res://scripts/dev/colonist.gd")
const Tiles := preload("res://scripts/world/exploration_state.gd")
const START := Vector2i(4, 4)
const FIRST := Vector2i(5, 4)
const LAST := Vector2i(6, 4)

func _initialize() -> void:
	run.call_deferred()

func spawn_actor() -> Node2D:
	var actor: Node2D = Actor.new()
	root.add_child(actor)
	actor.global_position = Tiles.tile_center_world(START)
	actor.set("move_speed", 4.0 * Tiles.tile_center_world(START).distance_to(Tiles.tile_center_world(FIRST)))
	actor.call("set_work_period", 60.0)
	return actor

func simulate_frames(actor: Node2D, frames: Array[float]) -> void:
	for delta in frames:
		actor.call("simulate", delta)

func run() -> void:
	var fps_args := OS.get_cmdline_user_args()
	if fps_args == PackedStringArray(["--common-fps"]) or fps_args == PackedStringArray(["--expect-common-fps-invariant"]):
		run_common_fps(fps_args[0] == "--expect-common-fps-invariant")
		return
	var coarse := spawn_actor()
	var fine := spawn_actor()
	var work_coarse := spawn_actor()
	var work_fine := spawn_actor()
	for actor in [coarse, fine]:
		if not actor.call("command_path", [START, FIRST, LAST], Tiles.tile_center_world(LAST), LAST):
			quit(2)
			return
	for actor in [work_coarse, work_fine]:
		if not actor.call("command_work_path", [START, FIRST], Tiles.tile_center_world(FIRST), FIRST,
				"mine", FIRST, "", ""):
			quit(2)
			return
	simulate_frames(coarse, [0.5])
	simulate_frames(fine, [0.25, 0.25])
	simulate_frames(work_coarse, [0.25])
	simulate_frames(work_fine, [0.0625, 0.0625, 0.0625, 0.0625])
	var fine_reached := fine.global_position.is_equal_approx(Tiles.tile_center_world(LAST)) \
			and not bool(fine.get("has_move_target"))
	var coarse_reached := coarse.global_position.is_equal_approx(Tiles.tile_center_world(LAST)) \
			and not bool(coarse.get("has_move_target"))
	var work_arrived := [work_coarse, work_fine].all(func(actor: Node2D) -> bool:
		return actor.global_position.is_equal_approx(Tiles.tile_center_world(FIRST)) \
				and not bool(actor.get("has_move_target")) and bool(actor.get("has_work_target")))
	var coarse_work := float(work_coarse.get("work_progress"))
	var fine_work := float(work_fine.get("work_progress"))
	var baseline := not coarse_reached and coarse.global_position.is_equal_approx(Tiles.tile_center_world(FIRST)) \
			and is_equal_approx(coarse_work, 0.25) and is_equal_approx(fine_work, 0.0625)
	var invariant := coarse_reached and is_zero_approx(coarse_work) and is_zero_approx(fine_work)
	print("UF_MOVEMENT_DELTA fine_reached=%d work_arrived=%d baseline=%d invariant=%d" %
			[int(fine_reached), int(work_arrived), int(baseline), int(invariant)])
	var args := OS.get_cmdline_user_args()
	var expected := (args.is_empty() and baseline) or (args == PackedStringArray(["--expect-invariant"]) and invariant)
	quit(0 if fine_reached and work_arrived and expected else 1)

# Half a simulated second at 30/60/120 Hz. Select a deliberately non-divisible
# 7 tiles/s so rounding at cell boundaries cannot hide behind exact alignment.
const FPS_WORK_PERIOD := 0.36

func run_common_fps(require_invariant: bool) -> void:
	var walked: Array[float] = []
	var credited: Array[float] = []
	var completed: Array[int] = []
	var route_end := START + Vector2i(4, 0)
	var route: Array[Vector2i] = [START, FIRST, LAST, START + Vector2i(3, 0), route_end]
	var tile_length := Tiles.tile_center_world(START).distance_to(Tiles.tile_center_world(FIRST))
	for hz: int in [30, 60, 120]:
		var mover := spawn_actor()
		var worker := spawn_actor()
		mover.set("move_speed", tile_length * 7.0)
		worker.set("move_speed", tile_length * 7.0)
		worker.call("set_work_period", FPS_WORK_PERIOD)
		if not mover.call("command_path", route, Tiles.tile_center_world(route_end), route_end) \
				or not worker.call("command_work_path", [START, FIRST], Tiles.tile_center_world(FIRST), FIRST,
						"mine", FIRST, "", ""):
			quit(2)
			return
		var cycles := [0]
		worker.connect("work_cycle_finished", func(_actor: Object, _tile: Vector2i): cycles[0] += 1)
		for _frame in range(hz >> 1):
			mover.call("simulate", 1.0 / float(hz))
			worker.call("simulate", 1.0 / float(hz))
		if bool(worker.get("has_move_target")) or not bool(worker.get("has_work_target")):
			quit(2)
			return
		walked.append(mover.global_position.distance_to(Tiles.tile_center_world(START)) / tile_length)
		credited.append(float(worker.get("work_progress")) + int(cycles[0]) * FPS_WORK_PERIOD)
		completed.append(int(cycles[0]))
		print("UF_MOVEMENT_FPS hz=%d distance_millitiles=%d work_microseconds=%d cycles=%d" %
				[hz, roundi(walked.back() * 1000.0), roundi(credited.back() * 1000000.0), completed.back()])
	var reproduced := _close_to(walked, [3.0, 3.35, 3.35]) \
			and _close_to(credited, [11.0 / 30.0, 22.0 / 60.0, 43.0 / 120.0]) \
			and completed == [1, 1, 0]
	var remaining := 0.5 - 1.0 / 7.0
	var invariant := _close_to(walked, [3.5, 3.5, 3.5]) \
			and _close_to(credited, [remaining, remaining, remaining]) and completed == [0, 0, 0]
	print("UF_MOVEMENT_FPS baseline=%d invariant=%d" % [int(reproduced), int(invariant)])
	quit(0 if (invariant if require_invariant else reproduced) else 1)


func _close_to(actual: Array[float], expected: Array[float]) -> bool:
	for index in actual.size():
		if absf(actual[index] - expected[index]) > 0.001:
			return false
	return true
