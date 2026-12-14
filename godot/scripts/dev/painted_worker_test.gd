extends SceneTree

const Worker = preload("res://scripts/dev/colonist.gd")
const Atlas = preload("res://assets/art/colonists/frontier_worker.png")
var failed := false


func _initialize() -> void:
	_run.call_deferred()


func _check(worker: Worker, frame: int) -> void:
	var state := worker.visual_state()
	if state.frame != frame or state.frames != (8 if worker.worker_atlas else 4):
		push_error("Expected pose %d, got %s" % [frame, state])
		failed = true


func _run() -> void:
	var worker := Worker.new()
	worker.worker_atlas = Atlas
	root.add_child(worker)
	_check(worker, 0)
	worker.set_selected(true)
	worker.command_move(Vector2(-120, 0))
	worker.simulate(.05)
	_check(worker, 1)
	worker.set_cargo_visual("ore.iron", 2)
	_check(worker, 5)
	if not worker._cargo_dot.visible or worker._cargo_dot.self_modulate != Worker.CARGO_COLORS["ore.iron"]:
		failed = true
	worker.simulate(0.)
	_check(worker, 5)
	worker.simulate(.16)
	_check(worker, 6)
	worker.set_cargo_visual("", 0)
	_check(worker, 2)
	if worker._cargo_dot.visible:
		failed = true
	worker.command_mine(Vector2i.ZERO, worker.position)
	worker.simulate(.01)
	_check(worker, 3)
	worker.set_cargo_visual("ore.copper", 1)
	_check(worker, 4)
	worker.start_rest()
	_check(worker, 7)
	worker.stop_rest()
	_check(worker, 4)
	worker.set_cargo_visual("", 0)
	_check(worker, 0)
	var original := Worker.new()
	root.add_child(original)
	original.set_cargo_visual("ore.iron", 1)
	_check(original, 0)
	if original._cargo_dot.texture != worker._cargo_dot.texture:
		failed = true
	print("WORKER RESULT ", not failed)
	quit(1 if failed else 0)
