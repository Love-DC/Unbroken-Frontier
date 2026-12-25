extends SceneTree

## Same controller probe on main and on the extracted execution path.
const World := preload("res://scripts/dev/colony_exploration.gd")
const Scheduler := preload("res://scripts/world/work_scheduler.gd")
const Jobs := preload("res://scripts/world/work_settings.gd")
const Items := preload("res://scripts/world/item_types.gd")


class Worker extends RefCounted:
	var path_failure := "rejected"
	var auto_note := ""
	var accepted := false
	var calls := 0
	var command := []

	func command_work_path(path, _position, goal, kind, tile, building, tech, budget, source) -> bool:
		calls += 1
		command = [path, goal, kind, tile, building, tech, budget, source]
		return accepted


var failures := 0
var checks := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		print("[FAIL] ", label)
		failures += 1


func _initialize() -> void:
	var world := World.new()
	world.add_child(world._frontier_view)
	world.add_child(world._underground_view)
	var scheduler := Scheduler.new()
	world.scheduler = scheduler
	var worker := Worker.new()
	var sample := {"key": "produce:bench", "job": Jobs.JOB_PRODUCTION, "tile": Vector2i.RIGHT,
		"building": "bench", "work_kind": "produce_fetch", "ground_pickup": "pickup:1,0",
		"item": Items.ID_WOOD_LOG, "count": 1, "plan": {"ok": true, "goal": Vector2i.ZERO,
		"path": [Vector2i.ZERO]}}
	scheduler.claim(sample.key, "A")
	scheduler.claim(sample.ground_pickup, "B")
	check(not world._assign_work(worker, "A", sample), "source conflict")
	check(scheduler.owner_of(sample.key) == "A", "retain prior workshop claim on conflict")
	check(scheduler.owner_of(sample.ground_pickup) == "B" and worker.calls == 0, "untouched owner")
	scheduler.reset()
	scheduler.claim(sample.ground_pickup, "A")
	check(not world._assign_work(worker, "A", sample), "movement rejected")
	check(scheduler.owner_of(sample.ground_pickup) == "A", "retain prior source on rejection")
	check(scheduler.owner_of(sample.key).is_empty(), "release newly claimed workshop")
	check(world._auto_assignments.is_empty(), "no phantom assignment")
	scheduler.reset()
	worker.accepted = true
	check(world._assign_work(worker, "A", sample), "accept measured path")
	check(worker.command == [sample.plan.path, Vector2i.ZERO, "produce_fetch", Vector2i.RIGHT,
		"bench", "", World.WORK_PATH_BUDGET, "auto"], "preserve path, target and approach")
	check(world._auto_assignments.A.reserved == 1 and scheduler.claim_count() == 2, "one reservation")
	world.free()
	print("TRIP ", checks - failures, "/", checks)
	quit(int(failures > 0))
