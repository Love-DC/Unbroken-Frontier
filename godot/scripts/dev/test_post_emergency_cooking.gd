extends SceneTree

## Real player entry and stocked cooking regression on main's built-in recipe.
## Continue a disposable copy of the authentic natural-emergency F5 save.
## No fixture resources or need writes; uses the ordinary 3x speed only.
const ArchitectInput = preload("res://scripts/dev/architect_input.gd")
const ProfileGuard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const SAVE := "user://saves/default/world.json"
const WITNESS := "user://cooking-player-witness.json"
const EMERGENCY_WITNESS := "user://natural-emergency-witness.json"
const FoodConfig = preload("res://scripts/world/food_config.gd")
const HealthConfig = preload("res://scripts/world/health_config.gd")
const STOVE := "wood_cookstove"
const BIN := "wood_food_bin"
const FOOD := "food.meal"
const BERRY := "food.berry"
var checks := 0
var failures := 0
var continue_only := false

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	continue_only = args == PackedStringArray(["--uf-post-emergency-continue-only"])
	var host := OS.get_name()
	var root_var := "APPDATA" if host == "Windows" else "XDG_DATA_HOME"
	var profile := OS.get_environment(root_var).replace("\\", "/").simplify_path()
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path()
	if host == "Windows":
		profile = profile.to_lower()
		actual = actual.to_lower()
	if host not in ["Linux", "Windows"] or DisplayServer.get_name() == "headless" \
			or (not continue_only and args != PackedStringArray(["--uf-post-emergency-cook"])) \
			or (host == "Linux" and (ProfileGuard.exact_home("uf-post-emergency-").is_empty()
				or not ProfileGuard.safe_tree(actual.trim_suffix("/")))) \
			or not profile.is_absolute_path() or not profile.get_file().begins_with("uf-post-emergency-") \
			or not actual.begins_with(profile + "/") or not FileAccess.file_exists(SAVE) \
			or not FileAccess.file_exists(EMERGENCY_WITNESS) or FileAccess.file_exists(WITNESS):
		printerr("[POST_EMERGENCY_REFUSED] requires rendered isolated copy of authentic emergency F5")
		quit(2)
		return
	var provenance: Variant = JSON.parse_string(FileAccess.get_file_as_string(EMERGENCY_WITNESS))
	if not _check(provenance is Dictionary and str(provenance.get("sha", "")) == FileAccess.get_sha256(SAVE), "copy matches emergency save hash"):
		_finish(true)
		return
	if not _check(change_scene_to_file(MENU) == OK, "official menu"):
		_finish(true)
		return
	for frame in 8:
		await process_frame
	var colonies := current_scene.find_child("ColoniesButton", true, false) as Button
	if not _check(colonies != null and colonies.is_visible_in_tree(), "real Colonies control"):
		_finish(true)
		return
	await _click(colonies.get_global_rect().get_center())
	var resume := current_scene.find_child("Load_default", true, false) as Button
	if not _check(resume != null and resume.is_visible_in_tree(), "real default Continue control"):
		_finish(true)
		return
	await _click(resume.get_global_rect().get_center())
	if not _check(await _wait(func(): return current_scene != null and current_scene.name == "ColonyWorld", 45), "Continue enters ColonyWorld"):
		_finish(true)
		return
	var world := current_scene
	if not _check(await _wait(func(): return world.call("colony_object") != null, 30)
			and str(world.call("session_slot")) == "default", "live default colony"):
		_finish(true)
		return
	var ledger: Object = world.call("colony_object")
	var id: String = str(provenance.get("id", ""))
	if not _check(float(ledger.call("health_value", id)) < 100.0
			and absf(float(ledger.call("health_value", id)) - float(provenance.get("hp", 0.0))) < 0.1,
			"loaded authentic injured colonist", str(ledger.call("health_value", id))):
		_finish(true)
		return
	# This mode deliberately ends without building, writing a new witness, or
	# treating older cooking results as current-main gameplay evidence.
	if continue_only:
		_check(FileAccess.get_sha256(SAVE) == str(provenance.get("sha", ""))
			and not FileAccess.file_exists(WITNESS), "entry-only leaves evidence and save unchanged")
	else:
		await _cook(world)
	_finish(true)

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
				var b: Dictionary = world.call("_forage_info", tile)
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
	var baseline := FileAccess.get_sha256(SAVE)
	await _key(KEY_F5)
	if not _check(await _wait(func(): return FileAccess.get_sha256(SAVE) != baseline, 20),
			"F5 checkpoints actual pantry and stove before order"):
		return
	var menu_row := -1
	for shift in [Vector2.ZERO, Vector2(-104, 64), Vector2(104, 64), Vector2(0, -96)]:
		if bool(hud.call("context_menu_open")):
			await _key(KEY_ESCAPE)
		world.call("debug_move_camera", Memory.tile_center_world(origin) + shift)
		for frame in 4:
			await process_frame
		var p := _point(origin)
		var target: Dictionary = world.call("world_hit_at_screen", p)
		var offered: Dictionary = world.call("context_actions_for_target", target)
		print("[POST_EMERGENCY_COOK_CLICK] ", p, " target=", target, " available=", offered.get("actions", []),
			" architect=", (world.call("architect_status") as Dictionary).get("state", ""))
		if str(target.get("id", "")) != stove:
			continue
		await _click(p, MOUSE_BUTTON_RIGHT)
		var rows: Array = hud.call("context_menu_actions")
		print("[POST_EMERGENCY_MENU] open=", hud.call("context_menu_open"), " rows=", rows)
		for i in rows.size():
			if rows[i].get("id") == "production_4":
				menu_row = i
				break
		if menu_row >= 0:
			break
	if not _check(menu_row >= 0, "real cook four context action"):
		await _capture("menu-blocked")
		return
	await _capture("order")
	await _click((hud.call("context_menu_row_rect", menu_row) as Rect2).get_center())
	if not _check(bool(colony.call("production_enabled", stove)), "real order enqueued"):
		return
	var stocked := func() -> bool:
		return int(colony.call("storage_total", bin, FOOD)) > 0
	if not _check(await _wait(stocked, 180), "autonomous cooking puts a meal in the pantry"):
		return
	print("[POST_EMERGENCY_MEAL] stock=", colony.call("storage_total", bin, FOOD),
		" work=", world.call("work_report"), " state=", world.call("food_state", world.call("colonist_ids")[0]),
		" energy=", colony.call("energy_value", world.call("colonist_ids")[0]),
		" hp=", colony.call("health_value", world.call("colonist_ids")[0]))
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
	witness.store_string(JSON.stringify({"buildings": buildings, "meals": int(colony.call("storage_total", bin, FOOD))}))
	witness.close()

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
			print("[POST_EMERGENCY_PROGRESS] sim=", current_scene.call("simulation_time"),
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
		print("[POST_EMERGENCY_PASS] ", label, " ", detail)
	else:
		failures += 1
		printerr("[POST_EMERGENCY_FAILED] ", label, " ", detail)
	return ok

func _finish(reload: bool) -> void:
	print("[POST_EMERGENCY_RESULT] phase=", "continue_only" if continue_only else ("reload" if reload else "create"),
		" passed=", checks - failures, " total=", checks, " failed=", failures)
	quit(0 if checks > 0 and failures == 0 else 1)

