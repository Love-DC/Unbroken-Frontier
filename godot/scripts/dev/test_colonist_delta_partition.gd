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
