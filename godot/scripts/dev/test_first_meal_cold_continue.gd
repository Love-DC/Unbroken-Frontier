extends SceneTree

## Optional independent continuation of the natural first-meal checkpoint.
## Read-only disk witness/observations; no item, hunger, or actor state writes.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Save := preload("res://scripts/world/world_save.gd")
const Food := preload("res://scripts/world/food_config.gd")
const CAPTURE_STOP_MARGIN: float = 0.7
const CAPTURE_WAIT_MS: int = 240000
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const WITNESS := "user://first-meal-witness.json"
const M := "food.meal"
const EXPECTED_NORMAL_CHECKS: int = 10
const EXPECTED_CAPTURE_CHECKS: int = 11
var expected_checks := EXPECTED_NORMAL_CHECKS
var checks := 0
var failures := 0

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
	var args := OS.get_cmdline_user_args()
	var capture_wait := args == PackedStringArray(["--uf-first-meal-cold", "--uf-test-clock-wait"])
	expected_checks = EXPECTED_CAPTURE_CHECKS if capture_wait else EXPECTED_NORMAL_CHECKS
	if (not capture_wait and args != PackedStringArray(["--uf-first-meal-cold"])) \
			or not isolated_rendered_profile() or not FileAccess.file_exists(WITNESS):
		print("UF_FIRST_MEAL_COLD_REFUSED")
		quit(2)
		return
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
	if not raw is Dictionary or str(raw.get("slot", "")) != "colony_1" or not raw.get("buildings") is Dictionary:
		quit(2)
		return
	var slot := str(raw.slot)
	var buildings: Dictionary = raw.buildings
	var bin := str(buildings.get("wood_food_bin", ""))
	var stove := str(buildings.get("wood_cookstove", ""))
	var meals := int(raw.get("meals", 0))
	var session := Save.new(slot)
	var path := session.save_path()
	var original := FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
	if not check(not bin.is_empty() and not stove.is_empty() and meals > 0 and not original.is_empty() \
			and _saved_item_count(path, bin, M) == meals, "original pantry has checkpoint meal on disk"):
		finish()
		return
	if not check(change_scene_to_file(MENU) == OK, "formal menu opens"):
		finish()
		return
	for _i in 18:
		await process_frame
	if not await click_button("ColoniesButton") or not await click_button("Load_" + slot):
		finish()
		return
	var expires := Time.get_ticks_msec() + 35000
	while Time.get_ticks_msec() < expires:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var world := current_scene
	if not check(world != null and world.has_method("session_slot") and str(world.call("session_slot")) == slot \
			and not bool(world.call("load_failed")), "normal Continue enters original slot"):
		finish()
		return
	var colony: Object = world.call("colony_object")
	if not check(colony != null and bool(colony.call("is_complete", bin)) and bool(colony.call("is_complete", stove)) \
			and int(colony.call("storage_total", bin, M)) == meals, "restored original pantry stock and both buildings"):
		finish()
		return
	if not check(FileAccess.get_sha256(path) == original, "opening does not rewrite the original checkpoint"):
		finish()
		return
	print("UF_FIRST_MEAL_COLD_RESTORED")
	if not await await_world_input_ready(world):
		print("UF_FIRST_MEAL_COLD_DETAIL phase=restore_input_not_ready")
		finish()
		return
	var hud := world.get_node("HUD")
	if hud.call("guide_visible"):
		hud.call("dismiss_guide")
	var speed: Rect2 = hud.call("time_control_button_rect", "3x")
	if not check(speed.has_area(), "visible normal 3x control"):
		print("UF_FIRST_MEAL_COLD_DETAIL phase=speed_control_missing")
		finish()
		return
	await _click(speed.get_center())
	if not check(is_equal_approx(float(world.call("player_simulation_speed")), 3.0)
			and not bool(world.call("is_simulation_paused")), "only normal 3x for observation"):
		print("UF_FIRST_MEAL_COLD_DETAIL phase=speed_not_running")
		finish()
		return
	if capture_wait and not check(await await_natural_hunger_window(world, colony, bin, path, original),
			"test-only clock wait restores normal speed before hunger"):
		finish()
		return
	if not check(await observe_meal(world, colony, bin, path, original, 150000 if capture_wait else 120000),
			"a colonist eats a meal from the original pantry"):
		finish()
		return
	print("UF_FIRST_MEAL_COLD_NORMAL_CONSUMED")
	print("UF_FIRST_MEAL_COLD_EATEN")
	finish()

## A loaded scene and ledger are visible before actor-location adoption ends.
## The controller correctly refuses world input during that interval.
func await_world_input_ready(world: Node) -> bool:
	var until := Time.get_ticks_msec() + 10000
	var loaded_time := float(world.call("simulation_time"))
	while Time.get_ticks_msec() < until:
		if bool(world.call("load_failed")):
			return false
		if not bool(world.call("actor_location_restore_pending")) and float(world.call("simulation_time")) > loaded_time:
			await RenderingServer.frame_post_draw
			return true
		await process_frame
	return false


## Only the existing capture multiplier is changed. The live world still runs
## the same clock/needs, hauling and work. No value in the save is replaced.
func await_natural_hunger_window(world: Node, colony: Object, bin: String, path: String, original: String) -> bool:
	if not is_equal_approx(float(world.get("simulation_scale")), 1.0) \
			or not is_equal_approx(float(world.call("player_simulation_speed")), 3.0) \
			or bool(world.call("is_simulation_paused")) or FileAccess.get_sha256(path) != original:
		print("UF_FIRST_MEAL_COLD_DETAIL phase=capture_initial_guard_refused")
		return false
	var ids: Array = world.call("colonist_ids")
	var deadline := Time.get_ticks_msec() + CAPTURE_WAIT_MS
	var minimum := _minimum_living_food(colony, ids)
	if not is_finite(minimum) or int(colony.call("storage_total", bin, M)) <= 0:
		print("UF_FIRST_MEAL_COLD_DETAIL phase=capture_actor_or_pantry_unavailable")
		return false
	var stop := Food.SEEK_THRESHOLD + CAPTURE_STOP_MARGIN
	# An already near-threshold real checkpoint needs no test acceleration.
	if minimum <= stop:
		print("UF_FIRST_MEAL_COLD_WAIT diagnostic=already_near_threshold")
		return true
	while minimum > stop and Time.get_ticks_msec() < deadline:
		if int(colony.call("storage_total", bin, M)) <= 0 or not is_finite(minimum):
			break
		var gap := minimum - Food.SEEK_THRESHOLD
		world.set("simulation_scale", 60.0 if gap > 7.0 else (12.0 if gap > 2.0 else 3.0))
		await process_frame
		minimum = _minimum_living_food(colony, ids)
	world.set("simulation_scale", 1.0)
	# Refuse an overshoot rather than let accelerated eating count.
	if not _normal_running_clock(world):
		print("UF_FIRST_MEAL_COLD_DETAIL phase=capture_normal_clock_not_restored")
		return false
	if FileAccess.get_sha256(path) != original or int(colony.call("storage_total", bin, M)) <= 0:
		print("UF_FIRST_MEAL_COLD_DETAIL phase=capture_pantry_or_checkpoint_changed")
		return false
	if not is_finite(minimum) or minimum > stop:
		print("UF_FIRST_MEAL_COLD_DETAIL phase=capture_threshold_not_reached")
		return false
	if minimum <= Food.SEEK_THRESHOLD:
		print("UF_FIRST_MEAL_COLD_DETAIL phase=capture_overshot_threshold")
		return false
	print("UF_FIRST_MEAL_COLD_WAIT diagnostic=accelerated_to_threshold")
	return true


func _normal_running_clock(world: Node) -> bool:
	return is_equal_approx(float(world.get("simulation_scale")), 1.0) \
		and is_equal_approx(float(world.call("player_simulation_speed")), 3.0) \
		and not bool(world.call("is_simulation_paused"))


func _minimum_living_food(colony: Object, ids: Array) -> float:
	var minimum := INF
	for id: String in ids:
		if bool(colony.call("is_alive", id)):
			minimum = minf(minimum, float(colony.call("food_value", id)))
	return minimum


func observe_meal(world: Node, colony: Object, bin: String, path: String, original: String, max_ms: int) -> bool:
	var ids: Array = world.call("colonist_ids")
	var deadline := Time.get_ticks_msec() + max_ms
	var pending: Dictionary = {}
	var saw_hunger := false
	var saw_pantry_target := false
	var pantry_tile: Vector2i = colony.call("building_interact_tile", bin)
	while Time.get_ticks_msec() < deadline:
		if not _normal_running_clock(world):
			print("UF_FIRST_MEAL_COLD_DETAIL phase=normal_clock_lost")
			return false
		var at := float(world.call("simulation_time"))
		var stock := int(colony.call("storage_total", bin, M))
		pending.clear()
		for id: String in ids:
			var food: Dictionary = world.call("food_state", id)
			var target: Dictionary = food.get("target", {})
			if bool(colony.call("is_alive", id)) and bool(food.get("seeking", false)):
				saw_hunger = true
			if food.get("work_kind", "") == "eat" and target.get("storage", "") == bin \
					and target.get("food_item", "") == M and not target.get("carried", false) and stock > 0:
				saw_pantry_target = true
				pending[id] = float(food.food)
		await process_frame
		if pending.is_empty() or int(colony.call("storage_total", bin, M)) != stock - 1:
			continue
		for id: String in pending:
			if not bool(colony.call("is_alive", id)) or float(colony.call("food_value", id)) <= float(pending[id]):
				continue
			var actor: Node = world.get_node("Colonists").get_node_or_null(NodePath(id))
			if actor == null:
				for child in world.get_node("Colonists").get_children():
					if str(child.get("stable_id")) == id:
						actor = child
						break
			if actor == null or actor.call("world_tile") != pantry_tile:
				continue
			var notes: Array = world.call("work_note_history", id)
			if notes.any(func(note: Dictionary) -> bool:
					return note.get("text", "") == "meal eaten" and float(note.get("t", -1.0)) >= at):
				if FileAccess.get_sha256(path) != original:
					print("UF_FIRST_MEAL_COLD_DETAIL phase=consumption_checkpoint_changed")
					return false
				if not _normal_running_clock(world):
					print("UF_FIRST_MEAL_COLD_DETAIL phase=normal_clock_lost")
					return false
				return true
	var phase := "no_hunger_within_window"
	if saw_pantry_target:
		phase = "pantry_target_without_confirmed_consumption"
	elif saw_hunger:
		phase = "hungry_without_original_pantry_target"
	print("UF_FIRST_MEAL_COLD_DETAIL phase=", phase)
	return false

func click_button(id: String) -> bool:
	var button := current_scene.find_child(id, true, false) as BaseButton
	if not check(button != null and button.is_visible_in_tree() and not button.disabled, "normal menu button " + id):
		return false
	await _click(button.get_global_rect().get_center())
	return true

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

func _saved_item_count(path: String, building_id: String, item_id: String) -> int:
	var root_save: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not root_save is Dictionary:
		return -1
	var payload: Variant = root_save.get("colony_state")
	if not payload is Dictionary:
		return -1
	var storage: Variant = payload.get("storage")
	if not storage is Dictionary:
		return -1
	var entries: Variant = storage.get("entries")
	if not entries is Array:
		return -1
	for row: Variant in entries:
		if not row is Array or row.size() != 2 or row[0] != building_id or not row[1] is Array:
			continue
		for stack: Variant in row[1]:
			if stack is Array and stack.size() == 2 and stack[0] == item_id \
					and (stack[1] is int or stack[1] is float):
				return int(stack[1])
		return 0
	return -1



func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)
	return ok

func finish() -> void:
	print("UF_FIRST_MEAL_COLD_RESULT passed=%d total=%d failed=%d" % [checks - failures, checks, failures])
	quit(0 if failures == 0 and checks == expected_checks else 1)
