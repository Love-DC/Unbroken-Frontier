extends SceneTree

## Real player entry and stocked cooking regression on main's built-in recipe.
## Rendered window, fresh isolated user://, natural wood and berries.
## In separate processes use -- --uf-cooking-create, then -- --uf-cooking-reload.
const ArchitectInput = preload("res://scripts/dev/architect_input.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const SAVE := "user://saves/default/world.json"
const WITNESS := "user://cooking-player-witness.json"
const STOVE := "wood_cookstove"
const BIN := "wood_food_bin"
const FOOD := "food.meal"
const BERRY := "food.berry"
var checks := 0
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var reload := args.size() == 1 and args[0] == "--uf-cooking-reload"
	var create := args.size() == 1 and args[0] == "--uf-cooking-create"
	var profile := OS.get_environment("UF_REAL_COOK_ROOT").replace("\\", "/").simplify_path()
	var env := "APPDATA" if OS.get_name() == "Windows" else "XDG_DATA_HOME"
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path()
	if DisplayServer.get_name() == "headless" or not (reload or create) \
			or not profile.is_absolute_path() or not profile.get_file().begins_with("uf-real-cooking-") \
			or OS.get_environment(env).replace("\\", "/").simplify_path() != profile \
			or not actual.begins_with(profile + "/") or FileAccess.file_exists(SAVE) != reload \
			or FileAccess.file_exists(WITNESS) != reload:
		printerr("[COOK_PLAYER_FAILED] requires correct isolated rendered create/reload profile")
		quit(2)
		return
	if not _check(change_scene_to_file(MENU) == OK, "official menu entry"):
		_finish(reload)
		return
	for frame in 6:
		await process_frame
	var start := current_scene.get_node_or_null("%NewGameButton") as Button
	if not _check(start != null and start.is_visible_in_tree(), "real start/continue button"):
		_finish(reload)
		return
	await _click(start.get_global_rect().get_center())
	if not _check(await _wait(func(): return current_scene != null and current_scene.name == "ColonyWorld", 45), "actual colony enters"):
		_finish(reload)
		return
	var world := current_scene
	if not _check(await _wait(func(): return world.call("colony_object") != null, 30)
			and str(world.call("session_slot")) == "default", "live default colony"):
		_finish(reload)
		return
	for frame in 16:
		await process_frame
	if reload:
		_check_reload(world)
		await _capture("reload")
	else:
		await _cook(world)
	_finish(reload)

func _cook(world: Node) -> void:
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
	# Player settings actions; no fabricated jobs, timers or resources.
	for id in world.call("colonist_ids"):
		for job in ["construction", "hauling", "production", "foraging", "chopping", "mining"]:
			world.call("set_work_priority", id, job, 3 if job == "chopping" else (0 if job == "mining" else 1))
	var timber := _visible_timber(world)
	print("[COOK_PLAYER_TIMBER] before_scout=", timber,
		" sim=", world.call("simulation_time"), " frame=", Engine.get_process_frames())
	# A player first scouts the nearby south-west grove if starting sight has
	# insufficient timber; no movement or terrain teleport is used.
	if int(timber.trees) < 2 and int(timber.logs) < 10:
		world.call("select_colonist", 0)
		for point in [Vector2i(-3, 3), Vector2i(-6, 7), Vector2i(-7, 10)]:
			if not _check(bool(world.call("command_selected_move", Memory.tile_center_world(point))),
					"ordinary scout order " + str(point)):
				return
			if not _check(await _wait(func(): return actor.call("world_tile") == point, 35),
					"arrive while scouting " + str(point)):
				return
		await _capture("scouted")
		print("[COOK_PLAYER_TIMBER] after_scout=", _visible_timber(world),
			" sim=", world.call("simulation_time"), " frame=", Engine.get_process_frames())
	var buildings := {}
	var origins := {}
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
		origins[type_id] = origin
		await _key(KEY_B)
	await _capture("blueprints")
	for type_id in [BIN, STOVE]:
		var id: String = buildings[type_id]
		if not _check(await _wait(func(): return world.call("is_building_complete", id), 140), "natural construction " + type_id):
			return
	await _capture("built")
	var center: Vector2i = actor.call("world_tile")
	var possible := 0.0
	for radius in range(0, 12):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := center + Vector2i(x, y)
				var b: Dictionary = world.call("_berry_info", tile)
				if not bool(b.get("mature", false)):
					continue
				# Same designation action as player overlay; no plant/resource write.
				if world.call("mark_berry_rect", tile, tile, false) == 1:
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
	var origin: Vector2i = origins[STOVE]
	var stove: String = buildings[STOVE]
	await _center(world, origin)
	var hit: Dictionary = world.call("world_hit_at_screen", _point(origin))
	if str(hit.get("id", "")) != stove:
		var door: Vector2i = colony.call("building_interact_tile", stove)
		world.call("select_colonist", 0)
		if not _check(world.call("command_selected_move", Memory.tile_center_world(door)), "scout returns to cooking door"):
			return
		if not _check(await _wait(func(): return actor.call("world_tile") == door, 45), "cookstove back in sight"):
			return
	await _center(world, origin)
	await _click(_point(origin), MOUSE_BUTTON_RIGHT)
	var rows: Array = hud.call("context_menu_actions")
	var menu_row := -1
	for i in rows.size():
		if rows[i].get("id") == "production_4":
			menu_row = i
			break
	if not _check(menu_row >= 0, "real cook four context action", JSON.stringify(rows)):
		return
	await _capture("order")
	await _click((hud.call("context_menu_row_rect", menu_row) as Rect2).get_center())
	if not _check(bool(colony.call("production_enabled", stove)), "real order enqueued"):
		return
	var stocked := func() -> bool:
		return int(colony.call("storage_total", bin, FOOD)) == 4 and not bool(colony.call("production_enabled", stove))
	if not _check(await _wait(stocked, 180), "four cooked meals enter pantry"):
		return
	await _capture("stocked")
	var before_save := FileAccess.get_sha256(SAVE) if FileAccess.file_exists(SAVE) else ""
	await _key(KEY_F5)
	var changed := func() -> bool:
		return FileAccess.file_exists(SAVE) and FileAccess.get_sha256(SAVE) != before_save
	if not _check(await _wait(changed, 20), "real F5 writes world"):
		return
	var witness := FileAccess.open(WITNESS, FileAccess.WRITE)
	if not _check(witness != null, "write test witness"):
		return
	witness.store_string(JSON.stringify({"buildings": buildings, "meals": 4}))
	witness.close()

func _check_reload(world: Node) -> void:
	var witness: Variant = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
	var result: Variant = world.get("session_autoload_result")
	if not _check(witness is Dictionary and result is Dictionary and bool(result.get("ok")), "independent menu loaded saved slot"):
		return
	var colony: Object = world.call("colony_object")
	for type_id in [BIN, STOVE]:
		var id: String = witness.buildings[type_id]
		_check(bool(world.call("is_building_complete", id))
			and world.call("building_record", id).get("type") == type_id, "reload building " + type_id)
	_check(int(colony.call("storage_total", witness.buildings[BIN], FOOD)) == int(witness.meals),
		"reload retains four cooked meals")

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
		logs += int(world.call("ground_item_count", tile, "wood.log"))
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
			print("[COOK_PLAYER_PROGRESS] sim=", current_scene.call("simulation_time"),
				" speed=", current_scene.call("player_simulation_speed"), " frame=", Engine.get_process_frames(),
				" work=", current_scene.call("work_report"))
			report = now + 15000
		await process_frame
	return false

func _capture(tag: String) -> void:
	await RenderingServer.frame_post_draw
	_check(root.get_texture().get_image().save_png("user://cook-player-" + tag + ".png") == OK, "capture " + tag)

func _check(ok: bool, label: String, detail: String = "") -> bool:
	checks += 1
	if ok:
		print("[COOK_PLAYER_PASS] ", label, " ", detail)
	else:
		failures += 1
		printerr("[COOK_PLAYER_FAILED] ", label, " ", detail)
	return ok

func _finish(reload: bool) -> void:
	print("[COOK_PLAYER_RESULT] phase=", "reload" if reload else "create",
		" passed=", checks - failures, " total=", checks, " failed=", failures)
	quit(0 if checks > 0 and failures == 0 else 1)

