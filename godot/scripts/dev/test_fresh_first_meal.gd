extends SceneTree

## Real first meal in storage from a fresh normal-menu colony, at player 3x.
## Reuses #277's cooking route, not its emergency archive or witness.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const ArchitectInput = preload("res://scripts/dev/architect_input.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const WorldSave = preload("res://scripts/world/world_save.gd")
const BuildingTypes = preload("res://scripts/world/building_types.gd")
const WITNESS := "user://first-meal-witness.json"
const FoodConfig = preload("res://scripts/world/food_config.gd")
const STOVE := "wood_cookstove"
const BIN := "wood_food_bin"
const FOOD := "food.meal"
const BERRY := "food.berry"
var checks := 0
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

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


func _run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-first-meal"]) \
			or not isolated_rendered_profile() or DirAccess.dir_exists_absolute("user://saves") \
			or FileAccess.file_exists(WITNESS):
		printerr("UF_FIRST_MEAL_REFUSED")
		quit(2)
		return
	if not _check(change_scene_to_file(MENU) == OK, "official menu"):
		_finish()
		return
	for frame in 18:
		await process_frame
	if not await _click_new_colony_button("ColoniesButton") or not await _click_new_colony_button("CreateColony"):
		_finish()
		return
	if not _check(await _wait(func(): return current_scene != null and current_scene.name == "ColonyWorld", 45), "new colony enters world"):
		_finish()
		return
	var world := current_scene
	if not _check(await _wait(func(): return world.call("colony_object") != null and world.call("colonist_ids").size() == 2, 30) \
			and not bool(world.call("load_failed")), "live fresh two-founder map"):
		_finish()
		return
	var slot := str(world.call("session_slot"))
	if not _check(slot.begins_with("colony_") and slot.get_file() == slot, "normal new colony slot"):
		_finish()
		return
	await _cook(world, slot)
	_finish()

func _click_new_colony_button(name: String) -> bool:
	var button := current_scene.find_child(name, true, false) as BaseButton
	if not _check(button != null and button.is_visible_in_tree(), "formal menu button " + name):
		return false
	await _click(button.get_global_rect().get_center())
	return true

func _cook(world: Node, slot: String) -> void:
	var save_path := WorldSave.new(slot).save_path()
	var colony: Object = world.call("colony_object")
	var hud := world.get_node("HUD")
	var actor: Node = world.get_node("Colonists").get_child(0)
	if not _check(world.call("building_ids").is_empty()
			and int(colony.call("storage_total_all", FOOD)) == 0, "no prebuilt cooking stock"):
		return
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	for frame in 3:
		await process_frame
	await RenderingServer.frame_post_draw
	var speed: Rect2 = hud.call("time_control_button_rect", "3x")
	if not _check(speed.has_area(), "real displayed 3x control"):
		return
	await _click(speed.get_center())
	if not _check(is_equal_approx(float(world.call("player_simulation_speed")), 3.0), "real 3x selected"):
		return
	if not await _first_work_assignments(world):
		return
	var timber := _visible_timber(world)
	print("[COOK_PLAYER_TIMBER] before_scout=", timber,
		" sim=", world.call("simulation_time"), " frame=", Engine.get_process_frames())
	# A player first scouts the nearby south-west grove if starting sight has
	# insufficient timber; no movement or terrain teleport is used.
	if int(timber.trees) < 2 and int(timber.logs) < 10:
		if not await _select_first_worker(world):
			return
		for point in [Vector2i(-3, 3), Vector2i(-6, 7), Vector2i(-7, 10)]:
			if not _check(await _first_walk(world, point),
					"ordinary scout order " + str(point)):
				return
			if not _check(await _wait(func(): return actor.call("world_tile") == point, 35),
					"arrive while scouting " + str(point)):
				return

		print("[COOK_PLAYER_TIMBER] after_scout=", _visible_timber(world),
			" sim=", world.call("simulation_time"), " frame=", Engine.get_process_frames())
	var buildings := {}
	for type_id in [BIN, STOVE]:
		await _key(KEY_B)
		var index := await ArchitectInput.find_row(world, type_id, _key)
		if not _check(index >= 0, "architect entry " + type_id):
			return
		await ArchitectInput.choose(world, index, _key)
		var origin := _pick_origin(colony, type_id, actor.call("world_tile"))
		if not _check(origin != Vector2i(32767, 32767), "natural legal site " + type_id):
			return
		await _center(world, origin)
		await _click(_point(origin))
		var status: Dictionary = world.call("architect_status")
		var id := str(status.get("last_placed_id", ""))
		if not _check(not id.is_empty() and world.call("building_record", id).get("type") == type_id
				and world.call("building_state_of", id) == "blueprint", "real mouse blueprint " + type_id):
			return
		buildings[type_id] = id
		await _key(KEY_B)

	for type_id in [BIN, STOVE]:
		var id: String = buildings[type_id]
		if not _check(await _wait(func(): return world.call("is_building_complete", id), 140), "natural construction " + type_id):
			return

	var center: Vector2i = actor.call("world_tile")
	var possible := 0.0
	for radius in range(0, 12):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := center + Vector2i(x, y)
				var b: Dictionary = world.call("_forage_info", tile)
				if not bool(b.get("mature", false)):
					continue
				# Same designation action as player overlay; no plant/resource write.
				if await _first_mark_berry(world, tile):
					possible += float(b.get("biomass", 0.0))
			if possible >= 8.0:
				break
		if possible >= 8.0:
			break
	if not _check(possible >= 4.0, "naturally visible marked berries", str(possible)):
		return
	var bin: String = buildings[BIN]
	if not _check(await _wait(func(): return int(colony.call("storage_total", bin, BERRY)) >= 4, 150),
			"autonomous harvested berries reach bin"):
		return
	var stove: String = buildings[STOVE]
	var record: Dictionary = world.call("building_record", stove)
	if not _check(record.get("id", "") == stove and record.get("type", "") == STOVE \
			and record.get("state", "") == "complete" and record.has("x") and record.has("y"),
			"cookstove record matches completed order target"):
		print("UF_FIRST_MEAL_COOK_DETAIL phase=stove_record_invalid")
		return
	var origin := Vector2i(int(record["x"]), int(record["y"]))
	var footprint: Array = BuildingTypes.footprint_cells(STOVE, origin)
	if not _footprint_visible(world, footprint):
		var door: Vector2i = colony.call("building_interact_tile", stove)
		if not await _select_first_worker(world):
			return
		if not _check(await _first_walk(world, door), "scout returns to cooking door"):
			print("UF_FIRST_MEAL_COOK_DETAIL phase=return_rejected")
			return
		if not _check(await _wait(func(): return actor.call("world_tile") == door, 45), "scout reaches the cooking door"):
			print("UF_FIRST_MEAL_COOK_DETAIL phase=return_not_arrived")
			return
	if not _check(_footprint_visible(world, footprint), "real standing view covers the full recorded stove footprint"):
		print("UF_FIRST_MEAL_COOK_DETAIL phase=stove_not_visible_at_standing_view")
		return
	var pre_order_pause: Rect2 = hud.call("time_control_button_rect", "pause")
	if not _check(pre_order_pause.has_area(), "visible pause control before stove order"):
		return
	if not bool(world.call("is_simulation_paused")):
		await _click(pre_order_pause.get_center())
	if not _check(bool(world.call("is_simulation_paused")) and _footprint_visible(world, footprint),
			"normal HUD pause retains already visible stove footprint"):
		print("UF_FIRST_MEAL_COOK_DETAIL phase=stove_view_lost_before_checkpoint")
		return
	var baseline := FileAccess.get_sha256(save_path) if FileAccess.file_exists(save_path) else ""
	await _key(KEY_F5)
	if not _check(await _wait(func(): return _same_slot_saved(world, slot, save_path, baseline), 20),
			"F5 checkpoints actual pantry and stove before order"):
		return
	if not _check(bool(world.call("is_simulation_paused")) and _footprint_visible(world, footprint),
			"after F5 the paused stove footprint is still visible"):
		print("UF_FIRST_MEAL_COOK_DETAIL phase=stove_view_lost_after_checkpoint")
		return
	var menu_row := -1
	var saw_stove := false
	var saw_occlusion := false
	var saw_offer := false
	var world_points: Array[Vector2] = []
	for cell: Vector2i in footprint:
		world_points.append(Memory.tile_center_world(cell))
	for shift in [Vector2.ZERO, Vector2(-104, 64), Vector2(104, 64), Vector2(0, -96)]:
		if bool(hud.call("context_menu_open")):
			await _key(KEY_ESCAPE)
		# View only. The real colony, not the camera, determines visibility.
		world.call("debug_move_camera", Memory.tile_center_world(origin) + shift)
		for frame in 4:
			await process_frame
		if not _footprint_visible(world, footprint):
			break
		for sample: Vector2 in world_points:
			var point: Vector2 = root.get_canvas_transform() * sample
			if not root.get_visible_rect().has_point(point):
				continue
			var hit: Dictionary = world.call("world_hit_at_screen", point)
			if hit.get("kind") != "building" or hit.get("id") != stove or not bool(hit.get("visible", false)):
				saw_occlusion = saw_occlusion or hit.get("kind") == "colonist" or hit.get("kind") == "monster"
				continue
			saw_stove = true
			var offered: Dictionary = world.call("context_actions_for_target", hit)
			for action: Dictionary in offered.get("actions", []):
				saw_offer = saw_offer or (action.get("id") == _first_recipe_action() and action.get("building_id") == stove)
			await _click(point, MOUSE_BUTTON_RIGHT)
			var menu_target: Dictionary = world.call("context_target")
			if bool(hud.call("context_menu_open")) and menu_target.get("kind") == "building" and menu_target.get("id") == stove:
				var rows: Array = hud.call("context_menu_actions")
				for i in rows.size():
					if rows[i].get("id") == _first_recipe_action():
						menu_row = i
						break
			if menu_row >= 0:
				break
			if bool(hud.call("context_menu_open")):
				await _key(KEY_ESCAPE)
		if menu_row >= 0:
			break
	if not _check(saw_stove, "screen hit matches the visible recorded stove"):
		var state := "stove_not_hit"
		if not _footprint_visible(world, footprint):
			state = "stove_view_lost_during_menu"
		elif saw_occlusion:
			state = "stove_occluded"
		print("UF_FIRST_MEAL_COOK_DETAIL phase=", state)
		return
	if not _check(menu_row >= 0, "real stove order context action"):
		print("UF_FIRST_MEAL_COOK_DETAIL phase=", "menu_not_delivered" if saw_offer else "menu_not_offered")
		return

	await _click((hud.call("context_menu_row_rect", menu_row) as Rect2).get_center())
	if not _check(bool(colony.call("production_enabled", stove)), "real order enqueued"):
		print("UF_FIRST_MEAL_COOK_DETAIL phase=order_not_enabled")
		return
	var resume: Rect2 = hud.call("time_control_button_rect", "pause")
	if not _check(resume.has_area(), "visible resume control after stove order"):
		return
	await _click(resume.get_center())
	if not _check(not bool(world.call("is_simulation_paused"))
			and is_equal_approx(float(world.call("player_simulation_speed")), 3.0),
			"normal HUD resumes at original 3x before cooking"):
		return
	var observed := {"worker": false, "carried_input": false, "worked": false}
	var initial_remaining: int = int(colony.call("production_remaining", stove))
	var stocked := func() -> bool:
		_observe_cooking(world, colony, stove, initial_remaining, observed)
		return int(colony.call("storage_total", bin, FOOD)) > 0
	if not _check(await _wait(stocked, 180), "autonomous cooking puts a meal in the pantry"):
		var state := "no_worker_observed"
		if bool(observed.worked):
			state = "batch_advanced_not_stocked"
		elif bool(observed.carried_input):
			state = "input_carried_no_batch_progress"
		elif bool(observed.worker):
			state = "worker_observed_no_input"
		print("UF_FIRST_MEAL_COOK_DETAIL phase=", state)
		return
	var pause: Rect2 = hud.call("time_control_button_rect", "pause")
	if not _check(pause.has_area(), "visible pause control"):
		return
	if not bool(world.call("is_simulation_paused")):
		await _click(pause.get_center())
	if not _check(bool(world.call("is_simulation_paused")) and stocked.call(), "pause preserves the first stocked meal"):
		return
	print("[UF_FIRST_MEAL_MEAL] stock=", colony.call("storage_total", bin, FOOD),
		" work=", world.call("work_report"), " state=", world.call("food_state", world.call("colonist_ids")[0]),
		" energy=", colony.call("energy_value", world.call("colonist_ids")[0]),
		" hp=", colony.call("health_value", world.call("colonist_ids")[0]))

	var before_save := FileAccess.get_sha256(save_path) if FileAccess.file_exists(save_path) else ""
	await _key(KEY_F5)
	var changed := func() -> bool:
		return _same_slot_saved(world, slot, save_path, before_save)
	if not _check(await _wait(changed, 20), "real F5 writes world"):
		return
	var saved_count := _saved_item_count(save_path, bin, FOOD)
	if not _check(saved_count > 0 and saved_count == int(colony.call("storage_total", bin, FOOD)), "same pantry contains a meal on disk"):
		return
	print("UF_FIRST_MEAL_STOCKED")
	var witness := FileAccess.open(WITNESS, FileAccess.WRITE)
	if not _check(witness != null, "write test witness"):
		return
	witness.store_string(JSON.stringify({"slot": slot, "buildings": buildings, "meals": saved_count}))
	witness.close()

func _first_work_assignments(world: Node) -> bool:
	# Player settings actions; no fabricated jobs, timers or resources.
	for id in world.call("colonist_ids"):
		for job in ["construction", "hauling", "production", "foraging", "chopping", "mining"]:
			world.call("set_work_priority", id, job, 3 if job == "chopping" else (0 if job == "mining" else 1))
	return true


func _select_first_worker(world: Node) -> bool:
	world.call("select_colonist", 0)
	return true


func _first_walk(world: Node, at: Vector2i) -> bool:
	return bool(world.call("command_selected_move", Memory.tile_center_world(at)))


func _first_mark_berry(world: Node, at: Vector2i) -> bool:
	return int(world.call("mark_berry_rect", at, at, false)) == 1


func _first_recipe_action() -> String:
	return "production_4"


func _footprint_visible(world: Node, footprint: Array) -> bool:
	if footprint.is_empty():
		return false
	for cell: Vector2i in footprint:
		if int(world.call("tile_state", cell)) != Memory.VISIBLE:
			return false
	return true


func _observe_cooking(world: Node, colony: Object, stove: String, initial_remaining: int, observed: Dictionary) -> void:
	if initial_remaining > 0 and int(colony.call("production_remaining", stove)) < initial_remaining:
		observed.worked = true
	for worker: Node in world.get_node("Colonists").get_children():
		if str(worker.get("work_building_id")) != stove or not bool(worker.get("has_work_target")):
			continue
		var kind := str(worker.get("work_kind"))
		if kind != "produce" and kind != "produce_fetch":
			continue
		observed.worker = true
		var cargo: Dictionary = colony.call("cargo_of", str(worker.get("stable_id")))
		if str(cargo.get("item_type_id", "")) == BERRY and int(cargo.get("count", 0)) > 0:
			observed.carried_input = true


func _same_slot_saved(world: Node, slot: String, path: String, previous_sha: String) -> bool:
	if str(world.call("session_slot")) != slot or not bool(world.call("last_save_ok")) or not FileAccess.file_exists(path):
		return false
	var actual_sha := FileAccess.get_sha256(path)
	return not actual_sha.is_empty() and actual_sha != previous_sha


# Read only the active checkpoint's exact pantry ledger, never another storage or cargo.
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


func _pick_origin(colony: Object, type_id: String, center: Vector2i) -> Vector2i:
	for radius in range(2, 11):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := center + Vector2i(x, y)
				if bool(colony.call("can_place", type_id, tile).get("ok", false)):
					return tile
	return Vector2i(32767, 32767)

func _visible_timber(world: Node) -> Dictionary:
	var fog: Object = world.get("fog")
	var trees := 0
	var logs := 0
	for key in fog.state.visible_keys():
		var tile := Memory.tile_from_key(key)
		var tree: Dictionary = world.call("tree_info", tile)
		if tree.get("mature", false) and not tree.get("corrupted", true):
			trees += 1
		logs += maxi(0, int(world.call("ground_item_count", tile, "wood.log")))
	return {"trees": trees, "logs": logs}

func _point(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * Memory.tile_center_world(tile)

func _center(world: Node, tile: Vector2i) -> void:
	# Camera only; workers traverse normally.
	world.call("debug_move_camera", Memory.tile_center_world(tile))
	for _n in 4:
		await process_frame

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

func _key(code: int) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		Input.parse_input_event(event)
		await process_frame

func _wait(predicate: Callable, seconds: int) -> bool:
	var deadline := Time.get_ticks_msec() + seconds * 1000
	var report := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		if predicate.call():
			return true
		var now := Time.get_ticks_msec()
		if now >= report and current_scene != null and current_scene.has_method("work_report"):
			print("[UF_FIRST_MEAL_PROGRESS] sim=", current_scene.call("simulation_time"),
				" speed=", current_scene.call("player_simulation_speed"), " frame=", Engine.get_process_frames(),
				" work=", current_scene.call("work_report"))
			report = now + 15000
		await process_frame
	return false

func _check(ok: bool, label: String, detail: String = "") -> bool:
	checks += 1
	if ok:
		print("[UF_FIRST_MEAL_PASS] ", label, " ", detail)
	else:
		failures += 1
		printerr("[UF_FIRST_MEAL_FAILED] ", label, " ", detail)
	return ok

func _finish() -> void:
	print("UF_FIRST_MEAL_RESULT passed=", checks - failures, " total=", checks, " failed=", failures)
	quit(0 if checks > 0 and failures == 0 else 1)
