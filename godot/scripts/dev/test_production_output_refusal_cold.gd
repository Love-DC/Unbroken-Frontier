extends "res://scripts/dev/test_fresh_plank_and_cold.gd"

## Controlled isolated output-write refusal and formal cold retry.
## Use a fresh /tmp/uf-fresh-plank.XXXXXXXX XDG_DATA_HOME, with --prepare-pending
## and then --verify-pending in a separate Godot 4.7.2 process. Two facilities
## and one raw log are staged; cargo, fault handling, output and saves are genuine.
## godot --headless --path godot --script res://scripts/dev/test_production_output_refusal_cold.gd -- --prepare-pending
## Repeat with --verify-pending in a new process sharing the disposable profile.
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Policy := preload("res://scripts/world/work_settings.gd")


func _produce(world: Node) -> void:
	# Do not let unrecognized arguments silently select the completed mode.
	if not _check(pending_order, "pending checkpoint mode required"):
		return
	world.call("set_simulation_paused", true)
	world.call("debug_split_profiles")
	var colony: Object = world.call("colony_object")
	var worker: Node = world.get_node("Colonists").get_child(0)
	var actor := str(worker.get("stable_id"))
	var colony_spawn: Vector2i = worker.call("world_tile")
	var source := Vector2i.ZERO
	var target := Vector2i.ZERO
	var found := false
	var boundary := Coords.world_to_chunk(colony_spawn).x * Coords.CHUNK_SIZE
	for y in range(colony_spawn.y - 20, colony_spawn.y + 21):
		var a := Vector2i(boundary - 5, y)
		var b := Vector2i(boundary + 4, y)
		if colony.call("can_place", STORE, a).get("ok", false) \
				and colony.call("can_place", WORKSHOP, b).get("ok", false) \
				and world.call("find_path", a, b, 4096).get("ok", false):
			source = a
			target = b
			found = true
			break
	if not _check(found, "legal sites on opposite sides of a chunk boundary"):
		return
	var storage := str(world.call("place_building", STORE, source).get("id", ""))
	var workshop := str(world.call("place_building", WORKSHOP, target).get("id", ""))
	if not _check(not storage.is_empty() and not workshop.is_empty(), "controlled storage and workshop exist"):
		return
	var source_door: Vector2i = colony.call("building_interact_tile", storage)
	var target_door: Vector2i = colony.call("building_interact_tile", workshop)
	var start_chunk := Coords.world_to_chunk(source_door)
	var target_chunk := Coords.world_to_chunk(target_door)
	if not _check(start_chunk != target_chunk, "interaction doors lie in distinct chunks"):
		return
	for id in world.call("colonist_ids"):
		for job in Policy.KNOWN_JOBS:
			world.call("set_work_priority", str(id), str(job), 0)
	world.call("debug_move_colonist_keep_work", 0, Memory.tile_center_world(source_door))
	world.get("fog").call("refresh_visible")
	colony.call("add_storage", storage, LOG, 1)
	world.call("set_work_priority", actor, Policy.JOB_PRODUCTION, 3)
	world.call("set_work_priority", actor, Policy.JOB_HAULING, 2)
	if not _check(world.call("command_set_production", workshop, true, 1).get("ok", false), "finite order entered"):
		return
	world.call("set_simulation_paused", false)
	if not _check(await _wait(func(): return int(colony.call("cargo_of", actor).get("count", 0)) == 1 \
			and colony.call("cargo_of", actor).get("item_type_id") == LOG, 60), "genuine acquisition by assigned worker"):
		return
	var picked_cargo: Dictionary = colony.call("cargo_of", actor)
	var exact_id := str(picked_cargo.get("cargo_id", ""))
	world.call("debug_inject_transfer_fault", "produce_output")
	if not _check(await _wait(func(): return world.call("work_note_contains", actor,
			"injected output write failure"), 75), "production reaches an actual output-write refusal"):
		return
	world.call("set_simulation_paused", true)
	var held: Dictionary = colony.call("cargo_of", actor)
	var progress := float(colony.call("production_progress", workshop))
	if not _check(not exact_id.is_empty() and held.get("cargo_id") == exact_id and int(held.get("count", 0)) == 1 \
			and progress > 0.0 and int(colony.call("production_remaining", workshop)) == 1 \
			and int(colony.call("storage_total", storage, LOG)) == 0 and _no_planks(world, colony, target_door),
			"failed output keeps same input, pending bill and no output"):
		return
	var save_path := WorldSave.new("colony_1").save_path()
	var prior := FileAccess.get_sha256(save_path) if FileAccess.file_exists(save_path) else ""
	await _key(KEY_F5)
	if not _check(await _wait(func(): return FileAccess.file_exists(save_path) \
			and FileAccess.get_sha256(save_path) != prior, 20), "F5 saves actual carried cargo"):
		return
	var file := FileAccess.open(WITNESS, FileAccess.WRITE)
	if _check(file != null, "write independent checkpoint witness"):
		file.store_string(JSON.stringify({"pid": OS.get_process_id(), "slot": "colony_1",
			"pending_order": true, "storage": storage, "workshop": workshop, "actor": actor,
			"cargo_id": exact_id, "progress": progress, "save_sha": FileAccess.get_sha256(save_path)}))
		file.close()


func _verify_pending(world: Node, witness: Dictionary) -> void:
	world.call("set_simulation_paused", true)
	if not _check(await _wait(func(): return not world.call("actor_location_restore_pending"), 55) \
			and not world.call("save_blocked"), "cold location adoption finishes before checking worker"):
		return
	var colony: Object = world.call("colony_object")
	var actor := str(witness.get("actor", ""))
	var worker: Node
	for found in world.get_node("Colonists").get_children():
		if str(found.get("stable_id")) == actor:
			worker = found
			break
	var storage := str(witness.get("storage", ""))
	var workshop := str(witness.get("workshop", ""))
	var save_path := WorldSave.new("colony_1").save_path()
	_check(FileAccess.get_sha256(save_path) == str(witness.get("save_sha", "")), "Continue did not rewrite saved checkpoint")
	if not _check(world.call("is_building_complete", storage) and world.call("is_building_complete", workshop),
			"same completed facilities by stable identity"):
		return
	var cargo: Dictionary = colony.call("cargo_of", actor)
	var door: Vector2i = colony.call("building_interact_tile", workshop)
	if not _check(worker != null and cargo.get("cargo_id") == witness.get("cargo_id") and cargo.get("item_type_id") == LOG \
			and int(cargo.get("count", 0)) == 1 and int(colony.call("cargo_total", LOG)) == 1,
			"cold Continue still owns exactly the original input"):
		return
	if not _check(colony.call("production_enabled", workshop) and int(colony.call("production_remaining", workshop)) == 1 \
			and is_equal_approx(float(colony.call("production_progress", workshop)), float(witness.get("progress", -1.0))) \
			and int(colony.call("storage_total", storage, LOG)) == 0 and _no_planks(world, colony, door),
			"same pending order, progress and no output after cold Continue"):
		return
	world.call("set_simulation_paused", false)
	if not _check(await _wait(func(): return _closed_with_one_plank(colony, workshop, storage), 90),
			"same bill produces and stores exactly one plank"):
		return
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		await process_frame
	_check(_closed_with_one_plank(colony, workshop, storage) and int(colony.call("cargo_total", LOG)) == 0 \
		and int(colony.call("storage_total", storage, LOG)) == 0 \
		and int(colony.call("cargo_total", PLANK)) == 0 and _nearby_ground_planks(world, door) == 0,
		"no duplicate settlement or remaining original log")


func _no_planks(world: Node, colony: Object, center: Vector2i) -> bool:
	return int(colony.call("storage_total_all", PLANK)) == 0 and int(colony.call("cargo_total", PLANK)) == 0 \
		and _nearby_ground_planks(world, center) == 0


func _nearby_ground_planks(world: Node, center: Vector2i) -> int:
	var total := 0
	for y in range(-3, 4):
		for x in range(-3, 4):
			total += maxi(0, int(world.call("ground_item_count", center + Vector2i(x, y), PLANK)))
	return total
