extends SceneTree

## Read-only mouse-driven menu check after the first-night phase, in a new process.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Save := preload("res://scripts/world/world_save.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const WITNESS := "user://first-night-bed-witness.json"
const MEAL := "food.meal"
const FARM_WITNESS := "user://berry-farm-replant-witness.json"
const RECOVERY_WITNESS := "user://berry-recovery-witness.json"
const Plant := preload("res://scripts/world/plant_types.gd")
const Food := preload("res://scripts/world/food_config.gd")

func _initialize() -> void:
	run.call_deferred()

func isolated_rendered_profile() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-first-meal.") != ""
	if DisplayServer.get_name() != "Windows":
		return false
	# The Windows CI runner creates and supplies a fresh directory explicitly.
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_FIRST_MEAL_PROFILE").replace("\\", "/").trim_suffix("/")
	var name := home.get_file()
	var suffix := name.trim_prefix("uf-ci-first-meal-")
	if home.is_empty() or home != requested or not home.is_absolute_path() \
			or home != home.simplify_path() or not name.begins_with("uf-ci-first-meal-") \
			or suffix.length() != 32 or not suffix.is_valid_hex_number(false):
		return false
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()



func run() -> void:
	var arguments := OS.get_cmdline_user_args()
	var final_day := arguments == PackedStringArray(["--uf-two-day-cold-resume-only"])
	if (not final_day and arguments != PackedStringArray(["--uf-first-night-cold-resume-only"])) \
			or not isolated_rendered_profile() or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not FileAccess.file_exists(WITNESS):
		finish("profile", final_day)
		return
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
	if not raw is Dictionary:
		finish("witness", final_day)
		return
	var slot := str(raw.get("slot", ""))
	var ordinal := slot.trim_prefix("colony_")
	var bin := str(raw.get("bin", ""))
	var bed := str(raw.get("bed", ""))
	var resident := str(raw.get("resident", ""))
	var sha := str(raw.get("sha", ""))
	var meals := int(raw.get("meals", -1))
	if not slot.begins_with("colony_") or not ordinal.is_valid_int() or str(int(ordinal)) != ordinal \
			or int(ordinal) < 1 or bin.is_empty() or bed.is_empty() or resident.is_empty() \
			or meals < 0 or sha.length() != 64 or not sha.is_valid_hex_number(false):
		finish("identity", final_day)
		return
	var first := Vector2i.ZERO
	var second := Vector2i.ZERO
	var berries := -1
	var carried_berries := -1
	var planter := ""
	if final_day:
		var farm: Variant = JSON.parse_string(FileAccess.get_file_as_string(FARM_WITNESS))
		var recovery: Variant = JSON.parse_string(FileAccess.get_file_as_string(RECOVERY_WITNESS))
		if not farm is Dictionary or not recovery is Dictionary \
				or farm.get("slot", "") != slot or recovery.get("slot", "") != slot \
				or farm.get("pantry", "") != bin or recovery.get("pantry", "") != bin \
				or not farm.get("first") is Array or not farm.get("second") is Array \
				or farm.first.size() != 2 or farm.second.size() != 2:
			finish("farm_witness", true)
			return
		first = Vector2i(int(farm.first[0]), int(farm.first[1]))
		second = Vector2i(int(farm.second[0]), int(farm.second[1]))
		var pantry_value: Variant = farm.get("pantry_berries")
		var carried_value: Variant = farm.get("carried_berries")
		var planter_value: Variant = farm.get("planter")
		if not valid_witness_count(pantry_value) or not valid_witness_count(carried_value) \
				or not planter_value is String or str(planter_value).strip_edges().is_empty():
			finish("farm_inventory_witness", true)
			return
		berries = int(pantry_value)
		carried_berries = int(carried_value)
		planter = str(planter_value)
		sha = str(farm.get("sha", ""))
		if first == second or berries < 0 or sha.length() != 64 or not sha.is_valid_hex_number(false):
			finish("farm_identity", true)
			return
	var path := Save.new(slot).save_path()
	if not FileAccess.file_exists(path) or FileAccess.get_sha256(path) != sha:
		finish("checkpoint", final_day)
		return
	if change_scene_to_file(MENU) != OK:
		finish("menu", final_day)
		return
	if not await click_button("ColoniesButton") or not await click_button("Load_" + slot):
		finish("slot_button", final_day)
		return
	var deadline := Time.get_ticks_msec() + 35000
	while Time.get_ticks_msec() < deadline:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var world := current_scene
	if world == null or not world.has_method("session_slot") or str(world.call("session_slot")) != slot \
			or bool(world.call("load_failed")):
		finish("continued_slot", final_day)
		return
	var colony: Object = world.call("colony_object")
	var live_bin: Dictionary = world.call("building_record", bin)
	var live_bed: Dictionary = world.call("building_record", bed)
	if colony == null or not bool(colony.call("is_complete", bin)) or not bool(colony.call("is_complete", bed)) \
			or live_bin.get("id") != bin or live_bin.get("type") != "wood_food_bin" \
			or live_bed.get("id") != bed or live_bed.get("type") != "wood_bed" \
			or not bool(colony.call("is_alive", resident)) \
			or (not final_day and int(colony.call("storage_total", bin, MEAL)) != meals):
		finish("restored_colony", final_day)
		return
	if final_day:
		var work: Object = world.call("work_settings_object")
		var marks: Dictionary = work.get("farm_marks") if work != null else {}
		var first_plant: Dictionary = world.call("plant_cell_anywhere", first)
		var second_plant: Dictionary = world.call("plant_cell_anywhere", second)
		var cargo: Dictionary = colony.call("cargo_of", planter)
		var carried := int(cargo.get("count", 0)) if cargo.get("item_type_id") == Food.FOOD_ITEM_ID else 0
		if not bool(colony.call("is_alive", planter)) or carried != carried_berries \
				or not marks.has(first) or not marks.has(second) \
				or int(first_plant.get("species", -1)) != Plant.BERRY_BUSH \
				or int(second_plant.get("species", -1)) != Plant.BERRY_BUSH \
				or int(colony.call("storage_total", bin, Food.FOOD_ITEM_ID)) != berries:
			finish("restored_farm", true)
			return
	finish("ok" if FileAccess.get_sha256(path) == sha else "checkpoint_modified", final_day)


func valid_witness_count(value: Variant) -> bool:
	# JSON numbers may deserialize to float; reject text, negative, fractional,
	# non-finite and out-of-range values before converting.
	return (value is float or value is int) and is_finite(float(value)) \
		and float(value) >= 0.0 and float(value) <= 2147483647.0 \
		and floorf(float(value)) == float(value)


func click_button(id: String) -> bool:
	var deadline := Time.get_ticks_msec() + 6000
	while Time.get_ticks_msec() < deadline:
		var button := current_scene.find_child(id, true, false) as BaseButton if current_scene != null else null
		if button != null and button.is_visible_in_tree() and not button.disabled:
			var point := button.get_global_rect().get_center()
			if root.get_visible_rect().has_point(point):
				await _click(point)
				return true
		await process_frame
	return false


func _click(point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion, true)
	await process_frame
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = button
		event.pressed = pressed
		if pressed:
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		root.push_input(event, true)
		await process_frame

func finish(stage: String, final_day: bool) -> void:
	var marker := "UF_TWO_DAY_COLD_RESUME" if final_day else "UF_FIRST_NIGHT_COLD_RESUME"
	print("%s stage=%s" % [marker, stage])
	quit(0 if stage == "ok" else 1)
