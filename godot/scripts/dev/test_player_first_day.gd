extends "res://scripts/dev/test_fresh_first_meal.gd"

## One evidence runner, with two process lanes sharing the exact isolated slot.
## The inherited new-game and cooking path is unchanged. No rate, hunger, energy,
## resource, staffing or world-time fixture writes are performed by this runner.
const Tail := preload("res://scripts/dev/test_first_day_housing_tail.gd")
const DAY_WITNESS := "user://first-day-housing-witness.json"
const COLD_ARG := "--uf-first-day-continue"
var _continuing := false

func _run() -> void:
	if OS.get_cmdline_user_args() == PackedStringArray([COLD_ARG]):
		_continuing = true
		await _cold()
		return
	await super._run()

func _finish() -> void:
	if _continuing:
		return
	if checks == 0 or failures > 0 or not FileAccess.file_exists(WITNESS):
		super._finish()
		return
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
	if not raw is Dictionary or not raw.get("buildings") is Dictionary or current_scene == null:
		_finish_day(1)
		return
	var saved: Dictionary = raw
	var world := current_scene
	var slot := str(saved.get("slot", ""))
	if not slot.begins_with("colony_") or slot.get_file() != slot or str(world.call("session_slot")) != slot:
		_finish_day(2)
		return
	var colony: Object = world.call("colony_object")
	var hud := world.get_node("HUD")
	var bin := str(saved.buildings.get(BIN, ""))
	if not bool(colony.call("is_complete", bin)):
		_finish_day(3)
		return
	var ordered := await _named_meal(world, colony, hud, bin)
	if not ordered.get("ok", false):
		_finish_day(int(ordered.get("stage", 4)))
		return
	saved.merge(ordered, true)
	var tail: Dictionary = await Tail.after_meal(self, world, saved)
	if not tail.has_all(["bed", "bed_time", "bed_energy", "resident"]):
		_finish_day(int(tail.get("stage", 15)))
		return
	saved["sleep_verified"] = bool(tail.get("ok", false))
	saved["housing_stage"] = int(tail.stage)
	for field in ["bed", "bed_time", "bed_energy", "resident"]:
		saved[field] = tail[field]
	if not await _normal_pause(world, hud, true):
		_finish_day(22)
		return
	var path := WorldSave.new(slot).save_path()
	var before := FileAccess.get_sha256(path)
	await _key(KEY_F5)
	if not await _wait(func(): return _same_slot_saved(world, slot, path, before), 20):
		_finish_day(23)
		return
	var count := _saved_item_count(path, bin, FOOD)
	if count < 0 or count != int(colony.call("storage_total", bin, FOOD)):
		_finish_day(24)
		return
	saved["checkpoint_meals"] = count
	saved["checkpoint_sha"] = FileAccess.get_sha256(path)
	var checkpoint := FileAccess.open(DAY_WITNESS, FileAccess.WRITE)
	if checkpoint == null:
		_finish_day(25)
		return
	checkpoint.store_string(JSON.stringify(saved))
	checkpoint.close()
	print("UF_FIRST_DAY_READY_FOR_COLD sleep=", int(saved.sleep_verified), " housing_stage=", saved.housing_stage)
	# Exit 0 permits the actual Continue proof even when sleep was not verified;
	# the runner must gate a COMPLETE claim on the second process's explicit marker.
	quit(0)

func _normal_pause(world: Node, hud: Node, paused: bool) -> bool:
	if bool(world.call("is_simulation_paused")) != paused:
		var rect: Rect2 = hud.call("time_control_button_rect", "pause")
		if not rect.has_area():
			return false
		await _click(rect.get_center())
	return bool(world.call("is_simulation_paused")) == paused \
		and is_equal_approx(float(world.get("simulation_scale")), 1.0)

func _named_meal(world: Node, colony: Object, hud: Node, pantry: String) -> Dictionary:
	var before_stock := int(colony.call("storage_total", pantry, FOOD))
	var pantry_origin: Vector2i = colony.call("building_origin", pantry)
	var pantry_access: Vector2i = colony.call("building_interact_tile", pantry)
	for resident: String in world.call("colonist_ids"):
		var actor := world.call("_colonist_by_id", resident) as Node2D
		if actor == null or not bool(colony.call("is_alive", resident)):
			continue
		if not await Tail.select_actor(self, world, actor, resident):
			continue
		var before_food := float(colony.call("food_value", resident))
		var ordered_at := float(world.call("simulation_time"))
		if not await Tail.action(self, world, hud, pantry_origin, "building", pantry, "eat_from_pantry"):
			continue
		var state: Dictionary = world.call("food_state", resident)
		var target: Dictionary = state.get("target", {})
		if str(target.get("storage", "")) != pantry or str(target.get("food_item", "")) != FOOD:
			return {"ok": false, "stage": 5}
		if not await _normal_pause(world, hud, false):
			return {"ok": false, "stage": 6}
		var deadline := Time.get_ticks_msec() + 40000
		while Time.get_ticks_msec() < deadline:
			if int(colony.call("storage_total", pantry, FOOD)) == before_stock - 1:
				var after_food := float(colony.call("food_value", resident))
				var notes: Array = world.call("work_note_history", resident)
				if after_food > before_food and actor.call("world_tile") == pantry_access and notes.any(
						func(note: Dictionary) -> bool: return note.get("text", "") == "meal eaten" and float(note.get("t", -1.0)) >= ordered_at):
					return {"ok": true, "eater": resident, "food_before": before_food, "food_after": after_food,
						"energy": float(colony.call("energy_value", resident)), "simulation_time": float(world.call("simulation_time"))}
			await process_frame
		return {"ok": false, "stage": 7}
	return {"ok": false, "stage": 4}

func _cold() -> void:
	if not isolated_rendered_profile() or not FileAccess.file_exists(DAY_WITNESS):
		quit(2)
		return
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(DAY_WITNESS))
	if not raw is Dictionary or not raw.get("buildings") is Dictionary:
		quit(2)
		return
	var saved: Dictionary = raw
	var slot := str(saved.get("slot", ""))
	if not slot.begins_with("colony_") or slot.get_file() != slot:
		quit(2)
		return
	var path := WorldSave.new(slot).save_path()
	var before := str(saved.get("checkpoint_sha", ""))
	if before.is_empty() or not FileAccess.file_exists(path) or FileAccess.get_sha256(path) != before:
		_finish_day(26)
		return
	if change_scene_to_file(MENU) != OK:
		_finish_day(27)
		return
	await Tail.frames(self, 18)
	if not await _click_new_colony_button("ColoniesButton") or not await _click_new_colony_button("Load_" + slot):
		_finish_day(28)
		return
	if not await _wait(func(): return current_scene != null and current_scene.name == "ColonyWorld", 45):
		_finish_day(29)
		return
	var world := current_scene
	var colony: Object = world.call("colony_object")
	var hud := world.get_node("HUD")
	if not await _normal_pause(world, hud, true):
		_finish_day(35)
		return
	var bin := str(saved.buildings.get(BIN, ""))
	var stove := str(saved.buildings.get(STOVE, ""))
	if str(world.call("session_slot")) != slot or not bool(colony.call("is_complete", bin)) \
			or not bool(colony.call("is_complete", stove)) or FileAccess.get_sha256(path) != before \
			or int(colony.call("storage_total", bin, FOOD)) != int(saved.get("checkpoint_meals", -1)):
		_finish_day(36)
		return
	var result: Dictionary = await Tail.after_restart(self, world, saved)
	if not result.get("ok", false):
		_finish_day(int(result.get("stage", 34)))
		return
	print("UF_FIRST_DAY_COLD_WORK_VERIFIED")
	if bool(saved.get("sleep_verified", false)):
		print("UF_FIRST_DAY_COMPLETE")
		quit(0)
		return
	print("UF_FIRST_DAY_PARTIAL housing_stage=", int(saved.get("housing_stage", -1)))
	quit(1)

func _finish_day(stage: int) -> void:
	print("UF_FIRST_DAY_STOP stage=", stage)
	quit(1)
