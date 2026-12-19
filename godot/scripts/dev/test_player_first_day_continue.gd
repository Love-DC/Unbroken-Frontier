extends "res://scripts/dev/test_first_meal_cold_restore.gd"

const HousingTail := preload("res://scripts/dev/test_first_day_housing_tail.gd")
const DAY_HANDOFF := "user://first-day-play-handoff.json"
var cold_stage := 0


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-first-meal-cold-restore-only"]) \
			or not isolated_rendered_profile() or not FileAccess.file_exists(DAY_HANDOFF):
		quit(2)
		return
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(DAY_HANDOFF))
	if not raw is Dictionary or str(raw.get("slot", "")) != "colony_1" or not raw.get("buildings") is Dictionary:
		quit(2)
		return
	var slot := str(raw.slot)
	var path := Save.new(slot).save_path()
	var same := FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
	if not check(not same.is_empty() and same == raw.get("checkpoint_sha") and int(raw.get("stage", 0)) in [16, 21],
			"read exactly the existing handoff after a built bed, never a replacement colony"):
		finish()
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await HousingTail.frames(self, 25)
	if not await click_button("ColoniesButton") or not await click_button("Load_" + slot):
		finish()
		return
	var deadline := Time.get_ticks_msec() + 35000
	var world: Node = null
	while Time.get_ticks_msec() < deadline:
		world = current_scene
		if world != null and world.has_method("session_slot") and str(world.call("session_slot")) == slot \
				and not bool(world.call("load_failed")) and not bool(world.call("actor_location_restore_pending")):
			break
		await process_frame
	if not check(world != null and world.has_method("session_slot") and str(world.call("session_slot")) == slot \
			and not bool(world.call("load_failed")) and not bool(world.call("actor_location_restore_pending")),
			"read the original saved world through the real Continue action"):
		finish()
		return
	var colony: Object = world.call("colony_object")
	var ids: Array = world.call("colonist_ids")
	var pantry := str(raw.buildings.wood_food_bin)
	var stove := str(raw.buildings.wood_cookstove)
	if not check(ids.size() == 2 and bool(colony.call("is_complete", pantry)) and bool(colony.call("is_complete", stove)) \
			and int(colony.call("storage_total", pantry, M)) == int(raw.meals) \
			and int(world.call("work_priority_of", str(ids[0]), "construction")) == 1 \
			and int(world.call("work_priority_of", str(ids[0]), "production")) == 0 \
			and int(world.call("work_priority_of", str(ids[1]), "construction")) == 0 \
			and int(world.call("work_priority_of", str(ids[1]), "production")) == 1,
			"same pantry, stove, meal count and the actual player role split persist"):
		finish()
		return
	var tail: Dictionary = await HousingTail.after_restart(self, world, raw)
	cold_stage = int(tail.get("stage", 0))
	check(FileAccess.get_sha256(path) == same and cold_stage == 33,
		"same saved bed and founder survive, the normal named command works, and original bytes are unchanged")
	finish()


func finish() -> void:
	print("UF_DAY_COLD stage=%d failed=%d" % [cold_stage, failures])
	quit(0 if cold_stage == 33 and failures == 0 else 1)
