extends "res://scripts/dev/test_fresh_first_meal.gd"

## Phase 1 starts a genuine fresh colony; phase 2 uses the same save.
const HousingTail := preload("res://scripts/dev/test_first_day_housing_tail.gd")
const DAY_HANDOFF := "user://first-day-play-handoff.json"
var trace_origin := Time.get_ticks_msec()
var ate_meal := false
var bridge_checkpoint := false
var housing_stage := 0


func _button_from(hud: Node, name: String) -> bool:
	var b := hud.find_child(name, true, false) as BaseButton
	if b == null or not b.is_visible_in_tree() or b.disabled:
		return false
	await _click(b.get_global_rect().get_center())
	return true


func _chosen_roster_resident(hud: Node, index: int, id: String) -> bool:
	if not await _button_from(hud, "ColonistsWorkButton") or not bool(hud.call("roster_visible")):
		return false
	var row: Rect2 = hud.call("roster_row_rect", index)
	if not row.has_area():
		return false
	await _click(row.get_center())
	return hud.call("roster_selection") == [id]


func _roster_jobs(world: Node, hud: Node, id: String, jobs: Dictionary) -> bool:
	for job: String in jobs:
		for _i in 10:
			if str(hud.call("marked_job")) == job:
				break
			if not await _button_from(hud, "WorkPriorityJob"):
				return false
		if str(hud.call("marked_job")) != job:
			return false
		var wanted := int(jobs[job])
		if int(world.call("work_priority_of", id, job)) != wanted:
			if not await _button_from(hud, "WorkPriority%d" % wanted):
				return false
		if int(world.call("work_priority_of", id, job)) != wanted:
			return false
	return true


func _first_work_assignments(world: Node) -> bool:
	var hud := world.get_node("HUD")
	var ids: Array = world.call("colonist_ids")
	var a := str(ids[0])
	var b := str(ids[1])
	var settings: Object = world.call("work_settings_object")
	if not _check(await _button_from(hud, "PauseButton") and bool(world.call("is_simulation_paused")), "normal pause for work setup"):
		return false
	if not _check(await _chosen_roster_resident(hud, 0, a), "real roster selects founder A"):
		return false
	if str(settings.call("profile_of", a)) == str(settings.call("profile_of", b)):
		if not _check(await _button_from(hud, "WorkPersonalCopy"), "copy identity only for A with actual mouse"):
			return false
	if not _check(str(settings.call("profile_of", a)) != str(settings.call("profile_of", b)) \
			and await _roster_jobs(world, hud, a, {"mining": 0, "research": 0, "construction": 1, "hauling": 1, "chopping": 3, "production": 0, "foraging": 0}), "A's wood/construction policy through UI"):
		return false
	await _key(KEY_ESCAPE)
	if not _check(await _chosen_roster_resident(hud, 1, b), "real roster selects founder B"):
		return false
	if not _check(await _roster_jobs(world, hud, b, {"mining": 0, "research": 0, "construction": 0, "hauling": 1, "chopping": 0, "production": 1, "foraging": 1}) \
			and int(world.call("work_priority_of", a, "production")) == 0 and int(world.call("work_priority_of", a, "construction")) == 1,
			"B's forage/cook policy is distinct from A"):
		return false
	await _key(KEY_ESCAPE)
	return _check(await _button_from(hud, "PauseButton") and not bool(world.call("is_simulation_paused")), "resume normal HUD after player-assigned work")


func _select_resident(world: Node, index: int) -> bool:
	var residents: Array = world.call("colonist_ids")
	var id := str(residents[index])
	if world.call("selected_colonist_ids") == [id]:
		return true
	var actor: Node2D = world.call("_colonist_by_id", id)
	if actor == null:
		return false
	return await HousingTail.select_actor(self, world, actor, id) and world.call("selected_colonist_ids") == [id]


func _select_first_worker(world: Node) -> bool:
	return await _select_resident(world, 0)


func _first_walk(world: Node, at: Vector2i) -> bool:
	var hud := world.get_node("HUD")
	if bool(hud.call("context_menu_open")):
		await _key(KEY_ESCAPE)
	var point := await HousingTail.aim(self, world, Memory.tile_center_world(at))
	await _click(point, MOUSE_BUTTON_RIGHT)
	if bool(hud.call("context_menu_open")):
		var rows: Array = hud.call("context_menu_actions")
		for i in rows.size():
			if rows[i].get("id") == "move_to_tile":
				await _click((hud.call("context_menu_row_rect", i) as Rect2).get_center())
				return true
		await _key(KEY_ESCAPE)
		return false
	var actor: Node = world.call("_colonist_by_id", str(world.call("selected_colonist_id")))
	return actor != null and actor.get("path_goal_tile") == at and bool(actor.get("has_move_target"))


func _first_mark_berry(world: Node, at: Vector2i) -> bool:
	return await _context_action(world, at, "mark_berry_harvest")


func _first_recipe_action() -> String:
	return "production_1"


func _context_action(world: Node, at: Vector2i, action: String) -> bool:
	var hud := world.get_node("HUD")
	if bool(hud.call("context_menu_open")):
		await _key(KEY_ESCAPE)
	await _center(world, at)
	await _click(_point(at), MOUSE_BUTTON_RIGHT)
	if not bool(hud.call("context_menu_open")):
		return false
	var rows: Array = hud.call("context_menu_actions")
	for i in rows.size():
		if rows[i].get("id") == action:
			await _click((hud.call("context_menu_row_rect", i) as Rect2).get_center())
			return true
	await _key(KEY_ESCAPE)
	return false


func _cook(world: Node, slot: String) -> void:
	await super._cook(world, slot)
	if failures > 0 or not FileAccess.file_exists(WITNESS):
		return
	var handoff: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
	var hud := world.get_node("HUD")
	var colony: Object = world.call("colony_object")
	var pantry := str(handoff.buildings[BIN])
	var stash := int(colony.call("storage_total", pantry, FOOD))
	var record: Dictionary = world.call("building_record", pantry)
	var pantry_tile := Vector2i(int(record.x), int(record.y))
	var actors: Array = world.call("colonist_ids")
	var eater := ""
	var before := 0.0
	var ready_at := float(world.call("simulation_time"))
	for index in [1, 0]:
		if not await _select_resident(world, index):
			continue
		var proposed := str(actors[index])
		before = float(colony.call("food_value", proposed))
		if await _context_action(world, pantry_tile, "eat_from_pantry"):
			var scheduler: Object = world.get("scheduler")
			if str(scheduler.call("owner_of", "eat:storage:" + pantry)) == proposed:
				eater = proposed
				break
	print("UF_DAY_PREP real_s=%d world_s=%d ordered=%d" % [int((Time.get_ticks_msec() - trace_origin) / 1000.0), int(ready_at), int(not eater.is_empty())])
	if not _check(not eater.is_empty() and stash == 1 and before < FoodConfig.MAX_FOOD, "name a real recipient and reserve the first stocked cooked meal"):
		return
	if not _check(await _button_from(hud, "PauseButton") and not bool(world.call("is_simulation_paused")), "resume via HUD after the order"):
		return
	var ate := func() -> bool:
		return int(colony.call("storage_total", pantry, FOOD)) == stash - 1 and float(colony.call("food_value", eater)) > before
	if not _check(await _wait(ate, 24), "same chosen founder actually consumes one job-produced meal"):
		return
	ate_meal = true
	handoff.merge({"eater": eater, "food_before": before, "food_after": float(colony.call("food_value", eater)),
		"energy": float(colony.call("energy_value", eater)), "simulation_time": float(world.call("simulation_time")),
		"real_seconds": (Time.get_ticks_msec() - trace_origin) / 1000.0, "meals": stash - 1, "diagnostic_wait": false}, true)
	print("UF_DAY_EAT real_s=%d world_s=%d food_before_x100=%d food_after_x100=%d energy_x100=%d" % [int(handoff.real_seconds),
		int(handoff.simulation_time), roundi(float(handoff.food_before) * 100.0), roundi(float(handoff.food_after) * 100.0), roundi(float(handoff.energy) * 100.0)])
	var tail: Dictionary = await HousingTail.after_meal(self, world, handoff)
	housing_stage = int(tail.get("stage", 0))
	handoff.merge(tail, true)
	var path := WorldSave.new(slot).save_path()
	if not bool(world.call("is_simulation_paused")):
		if not _check(await _button_from(hud, "PauseButton") and bool(world.call("is_simulation_paused")), "pause current world before same-slot F5"):
			return
	var old := FileAccess.get_sha256(path)
	await _key(KEY_F5)
	if not _check(await _wait(func(): return _same_slot_saved(world, slot, path, old), 20), "real F5 writes shared same-slot checkpoint"):
		return
	handoff["meals"] = int(colony.call("storage_total", pantry, FOOD))
	handoff["checkpoint_sha"] = FileAccess.get_sha256(path)
	var witness := FileAccess.open(DAY_HANDOFF, FileAccess.WRITE)
	if not _check(witness != null, "write the isolated shared handoff"):
		return
	witness.store_string(JSON.stringify(handoff))
	witness.close()
	bridge_checkpoint = true


func _finish() -> void:
	print("UF_DAY_BRIDGE eaten=%d checkpoint=%d housing_stage=%d failed=%d" % [int(ate_meal), int(bridge_checkpoint), housing_stage, failures])
	quit(0 if ate_meal and bridge_checkpoint and failures == 0 else 1)
