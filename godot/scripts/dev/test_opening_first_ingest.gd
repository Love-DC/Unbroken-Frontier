extends SceneTree

## Follow-on for the real 26/5 opening candidate. Uses the same isolate and the
## saved actual cooked meal. No food/stock/resource setters.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Food := preload("res://scripts/world/food_config.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const OPENING := "user://stockpile-test-witness.json"
const RECEIPT := "user://selected-first-meal-witness.json"
var game: Node
var hud: Node
var passed := 0
var total := 0
var read_only := false

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	if pressed:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if dragging else 0
	root.push_input(event, true)
	await process_frame

func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, shift := false) -> void:
	await motion(at, at)
	await button(at, which, true, shift)
	await button(at, which, false, shift)

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true

func point(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world

func menu_action(id: String) -> Button:
	var item := hud.find_child("Action_" + id, true, false) as Button
	return item if item != null and item.is_visible_in_tree() else null

func reselect(actor: Node2D) -> void:
	game.call("debug_move_camera", actor.global_position)
	await frames(5)
	await click(point(actor.global_position))


func move_camera(tile: Vector2i, usable := false) -> void:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(4)
	if usable:
		var view := root.get_visible_rect()
		var goal := view.get_center() + Vector2(view.size.x * 0.18, 0)
		var zoom: float = game.call("camera_zoom")
		var camera: Vector2 = game.call("camera_position")
		game.call("debug_move_camera", camera + (point(World.tile_center_world(tile)) - goal) / zoom)
		await frames(4)

func ground_amount(tile: Vector2i, item: String) -> int:
	return maxi(0, int(game.call("ground_item_count", tile, item)))

func target_menu(at: Vector2i, id: String) -> bool:
	await click(point(World.tile_center_world(at)), MOUSE_BUTTON_RIGHT)
	var rows: Array = hud.call("context_menu_actions")
	for i in rows.size():
		if rows[i].get("id") == id:
			await click((hud.call("context_menu_row_rect", i) as Rect2).get_center())
			return true
	return false


static func exact_native_window(prefix: String) -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home(prefix + ".") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with(prefix + "-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("FIRST_INGEST %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_FIRST_INGEST passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == (4 if read_only else 9) else 1)

func private_receipt(path: String) -> Dictionary:
	var entry := FileAccess.open(path, FileAccess.READ)
	if entry == null:
		return {}
	var value: Variant = JSON.parse_string(entry.get_as_text())
	return value if value is Dictionary else {}

func live_food(colony: Object, id: String) -> float:
	return float(colony.call("food_value", id))

func meal_in_cargo(colony: Object, id: String) -> int:
	var cargo: Dictionary = colony.call("cargo_of", id)
	return int(cargo.get("count", 0)) if cargo.get("item_type_id", "") == Food.MEAL_ITEM_ID else 0

func run() -> void:
	read_only = "--verify-eaten" in OS.get_cmdline_user_args()
	if not exact_native_window("uf-stockpile-zone") or not DirAccess.dir_exists_absolute("user://saves") \
			or not FileAccess.file_exists(OPENING) or FileAccess.file_exists(RECEIPT) != read_only:
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(20)
	if not await menu_button("NewGameButton"):
		finish()
		return
	await frames(8)
	if not check(await menu_button("Load_colony_1"), "official Continue opens the same real opening slot"):
		finish()
		return
	for _i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	# Keep normal world requests and interactions at ordinary scale.
	game.call("set_simulation_paused", true)
	game.set("simulation_scale", 1.0)
	hud = game.get_node("HUD")
	await frames(115)
	if bool(hud.call("guide_visible")):
		var start := hud.find_child("GuideStartButton", true, false) as Button
		if start == null or not start.is_visible_in_tree():
			finish()
			return
		await click(start.get_global_rect().get_center())
		await frames(5)
	var opening := private_receipt(OPENING)
	var dish := Vector2i(int(opening.get("dx", 0)), int(opening.get("dy", 0)))
	var stove := str(opening.get("stove", ""))
	var colony: Object = game.call("colony_object")
	if not check(opening.has("dx") and opening.has("dy") and not stove.is_empty()
			and bool(game.call("is_building_complete", stove)), "same actual finished stove restored"):
		finish()
		return
	if read_only:
		var recorded := private_receipt(RECEIPT)
		var worker := str(recorded.get("id", ""))
		var saved_food := float(recorded.get("food", -1.0))
		check(not worker.is_empty() and bool(colony.call("has_food_value", worker))
			and saved_food > Food.SEEK_THRESHOLD and absf(live_food(colony, worker) - saved_food) < 0.1,
			"new process restores the same eater and resulting satiety")
		check(ground_amount(dish, Food.MEAL_ITEM_ID) == 0 and meal_in_cargo(colony, worker) == 0,
			"consumed cooked meal did not reappear on the ground or in cargo")
		finish()
		return
	if not check(ground_amount(dish, Food.MEAL_ITEM_ID) == 1, "the unique real cooked meal is still at output"):
		finish()
		return
	var actor: Node2D = null
	var id := ""
	for value in (game.call("_living_ids") as Array):
		var candidate_id := str(value)
		var candidate := game.call("_colonist_by_id", candidate_id) as Node2D
		if candidate == null or not (colony.call("cargo_of", candidate_id) as Dictionary).is_empty() \
				or live_food(colony, candidate_id) < Food.SEEK_THRESHOLD + 2.0:
			continue
		await reselect(candidate)
		if str(game.call("selected_colonist_id")) == candidate_id:
			actor = candidate
			id = candidate_id
			break
	if not check(actor != null and await target_menu(dish, "pickup"), "same selected resident clicks genuine Pickup at the cooked meal"):
		finish()
		return
	var food_before := live_food(colony, id)
	game.call("set_player_simulation_speed", 1.0)
	game.call("set_simulation_paused", false)
	for _i in 900:
		if meal_in_cargo(colony, id) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not check(ground_amount(dish, Food.MEAL_ITEM_ID) == 0 and meal_in_cargo(colony, id) == 1
			and live_food(colony, id) > Food.SEEK_THRESHOLD and live_food(colony, id) <= food_before,
			"actual meal entered this resident's cargo without feeding early"):
		finish()
		return
	# Suspend drawing only during passive capture; the full game scene keeps
	# delivering ordinary simulation systems. At fixed 60, scale 690 gives
	# 11.5 simulated sec/frame (0.04 food points, below the 0.7 margin).
	var before_wait := live_food(colony, id)
	var sim_start := float(game.call("simulation_time"))
	var wall_start := Time.get_ticks_msec()
	var wait_reason := "near_threshold"
	var eta := "not_sampled"
	var watch_wall := wall_start
	var watch_sim := sim_start
	var watch_food := before_wait
	var render_was_enabled := RenderingServer.is_render_loop_enabled()
	game.set("simulation_scale", 690.0)
	RenderingServer.set_render_loop_enabled(false)
	game.call("set_simulation_paused", false)
	while live_food(colony, id) > Food.SEEK_THRESHOLD + 0.7:
		if not bool(colony.call("is_alive", id)):
			wait_reason = "resident_dead"
			break
		if meal_in_cargo(colony, id) != 1:
			wait_reason = "meal_not_held"
			break
		var now := Time.get_ticks_msec()
		var sim := float(game.call("simulation_time"))
		if sim - sim_start > 22000.0:
			wait_reason = "sim_limit"
			break
		if now - wall_start > 595000:
			wait_reason = "wall_limit"
			break
		if now - watch_wall >= 30000:
			if sim - watch_sim < 6.0 or live_food(colony, id) >= watch_food:
				wait_reason = "no_clock_progress"
				break
			watch_wall = now
			watch_sim = sim
			watch_food = live_food(colony, id)
		if eta == "not_sampled" and now - wall_start >= 55000:
			var rate := (sim - sim_start) / (float(now - wall_start) / 1000.0)
			var remaining_sim := maxf(0.0,
				(live_food(colony, id) - Food.SEEK_THRESHOLD - 0.7) / Food.DRAIN_PER_SIMULATED_SECOND)
			eta = "fit" if rate > 0.0 and remaining_sim / rate <= 540.0 else "too_slow"
			if eta == "too_slow":
				wait_reason = "projected_wall_limit"
				break
		await process_frame
		if float(game.call("simulation_delta")) > 12.0:
			wait_reason = "step_too_large"
			break
	# Every bounded-loop exit converges here, before checking/entering hunger.
	game.call("set_simulation_paused", true)
	game.set("simulation_scale", 1.0)
	RenderingServer.set_render_loop_enabled(render_was_enabled)
	var near := live_food(colony, id)
	if near <= Food.SEEK_THRESHOLD:
		wait_reason = "threshold_overshoot"
	var expected_sim := maxf(1.0, (before_wait - Food.SEEK_THRESHOLD - 0.7) / Food.DRAIN_PER_SIMULATED_SECOND)
	var travelled_sim := maxf(0.0, float(game.call("simulation_time")) - sim_start)
	var sim_bucket := clampi(int(travelled_sim * 10.0 / expected_sim), 0, 10)
	var restored := is_equal_approx(float(game.get("simulation_scale")), 1.0) \
		and RenderingServer.is_render_loop_enabled() == render_was_enabled
	print("UF_FIRST_INGEST_WAIT reason=%s sim_bucket=%d/10 restored=%d eta=%s" % [wait_reason, sim_bucket, int(restored), eta])
	if not check(wait_reason == "near_threshold" and restored and near > Food.SEEK_THRESHOLD
			and near <= Food.SEEK_THRESHOLD + 0.7 and before_wait > near and meal_in_cargo(colony, id) == 1,
			"natural needs advance to above threshold without stat injection; ordinary clock and rendering restored"):
		finish()
		return

	# Speed 3x is a normal player setting, at scale 1, to cross the final
	# threshold and complete navigation/execution at ordinary per-frame deltas.
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	var saw_seek := false
	var seek_time := -1.0
	var saw_exact_meal := false
	var jump := 0.0
	wall_start = Time.get_ticks_msec()
	var previous := live_food(colony, id)
	while Time.get_ticks_msec() - wall_start <= 60000:
		var current := live_food(colony, id)
		var state: Dictionary = game.call("food_state", id)
		var target: Dictionary = state.get("target", {})
		if bool(state.get("seeking", false)):
			saw_seek = true
			if seek_time < 0.0:
				seek_time = float(game.call("simulation_time"))
		if saw_seek and bool(target.get("carried", false)) and target.get("food_item", "") == Food.MEAL_ITEM_ID:
			saw_exact_meal = true
		if current > previous and meal_in_cargo(colony, id) == 0:
			jump = current - previous
			break
		if seek_time >= 0.0 and float(game.call("simulation_time")) - seek_time > 600.0:
			break
		previous = current
		await process_frame
	game.call("set_simulation_paused", true)
	if not check(saw_seek and saw_exact_meal, "ordinary threshold produced an exact carried cooked meal target"):
		finish()
		return
	if not check(absf(jump - Food.MEAL_RESTORE) < 0.1 and meal_in_cargo(colony, id) == 0
			and ground_amount(dish, Food.MEAL_ITEM_ID) == 0, "one cooked meal really eaten and restores forty points"):
		finish()
		return
	await key(KEY_F5)
	await frames(20)
	var written := FileAccess.open(RECEIPT, FileAccess.WRITE)
	if written != null:
		written.store_string(JSON.stringify({"id": id, "food": live_food(colony, id)}))
		written.close()
	check(written != null and FileAccess.file_exists("user://saves/colony_1/world.json"), "ordinary F5 and private post-consumption receipt")
	finish()
