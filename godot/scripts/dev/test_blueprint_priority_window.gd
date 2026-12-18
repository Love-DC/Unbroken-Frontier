extends SceneTree

## Run with an isolated uf-real-cooking-* profile and `-- --uf-cooking-priority-build`.
## Normal mouse/UI entry, physical deliveries, and real stove construction.
const ArchitectInput = preload("res://scripts/dev/architect_input.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const BuildingTypes = preload("res://scripts/world/building_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const SAVE := "user://saves/default/world.json"
const STOVE := "wood_cookstove"
const BIN := "wood_food_bin"
const FOOD := "food.meal"
const BERRY := "food.berry"
var checks := 0
var failures := 0
var build_only := false
var built_once := false
var focused_stage := "startup"

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var profile := OS.get_environment("UF_REAL_COOK_ROOT").replace("\\", "/").simplify_path()
	var env := "APPDATA" if OS.get_name() == "Windows" else "XDG_DATA_HOME"
	build_only = OS.get_cmdline_user_args() == PackedStringArray(["--uf-build-once-only"])
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path()
	if DisplayServer.get_name() == "headless" or (not build_only and OS.get_cmdline_user_args() != PackedStringArray(["--uf-cooking-priority-build"])) 			or not profile.is_absolute_path() or not profile.get_file().begins_with("uf-real-cooking-") 			or OS.get_environment(env).replace("\\", "/").simplify_path() != profile 			or not actual.begins_with(profile + "/") or FileAccess.file_exists(SAVE):
		printerr("UF_BUILD_PRIORITY requires a fresh isolated rendered profile")
		quit(2)
		return
	if not _check(change_scene_to_file(MENU) == OK, "official menu entry"):
		_finish()
		return
	for frame in 6:
		await process_frame
	var start := current_scene.get_node_or_null("%NewGameButton") as Button
	if not _check(start != null and start.is_visible_in_tree(), "real start/continue button"):
		_finish()
		return
	await _click(start.get_global_rect().get_center())
	if not _check(await _wait(func(): return current_scene != null and current_scene.name == "ColonyWorld", 45), "actual colony enters"):
		_finish()
		return
	var world := current_scene
	if not _check(await _wait(func(): return world.call("colony_object") != null, 30)
			and str(world.call("session_slot")) == "default", "live default colony"):
		_finish()
		return
	for frame in 16:
		await process_frame
	focused_stage = "blueprint"
	await _cook(world)
	_finish()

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
	var setup_types: Array = [STOVE] if build_only else [BIN, STOVE]
	for type_id in setup_types:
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
	# Hold the freshly placed stove in sight while inspecting the unsupplied
	# order. Resume only when ready to watch workers deliver real materials.
	world.call("set_simulation_paused", true)
	await _capture("blueprints")
	focused_stage = "select_actor"
	if not await _prioritize_stove(world, actor, origins[STOVE], buildings[STOVE]):
		return
	if build_only:
		built_once = true
		return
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
	# Use the normal pause control to hold sight and menu positioning while
	# queueing the meal; this test is not about chasing a moving fog boundary.
	var pause: Rect2 = hud.call("time_control_button_rect", "pause")
	await _click(pause.get_center())
	if not _check(bool(world.call("is_simulation_paused")), "normal pause control holds the kitchen in sight"):
		return
	await _center(world, origin)
	await _click(_point(origin), MOUSE_BUTTON_RIGHT)
	var rows: Array = hud.call("context_menu_actions")
	var menu_row := -1
	for i in rows.size():
		if rows[i].get("id") == "production_1":
			menu_row = i
			break
	if not _check(menu_row >= 0, "real cook-one context action", JSON.stringify(rows)):
		return
	await _capture("order")
	await _click((hud.call("context_menu_row_rect", menu_row) as Rect2).get_center())
	if not _check(bool(colony.call("production_enabled", stove)), "real meal order enqueued",
			str(hud.call("_toast_or_hint"))):
		return
	# As in the Work panel, stop cutting more timber and prioritize cooking.
	for id in world.call("colonist_ids"):
		world.call("set_work_priority", id, "chopping", 0)
		world.call("set_work_priority", id, "foraging", 0)
		world.call("set_work_priority", id, "production", 3)
	await _click(pause.get_center())
	var tasted := func() -> bool:
		return (int(colony.call("storage_total", bin, FOOD)) >= 1
			or int(world.call("ground_item_count", colony.call("building_interact_tile", stove), FOOD)) >= 1) 			and not bool(colony.call("production_enabled", stove))
	if not _check(await _wait(tasted, 160), "one real cooked meal reaches the pantry or stove output"):
		return
	await _capture("stocked")
	if not _check(not FileAccess.file_exists(SAVE), "a cooked batch never implicitly saves"):
		return


func _prioritize_stove(world: Node, actor: Node, origin: Vector2i, stove: String) -> bool:
	var hud := world.get_node("HUD")
	var actor_id := str(actor.get("stable_id"))
	await _center(world, actor.call("world_tile"))
	await _click(_point(actor.call("world_tile")))
	if not _check(str(world.call("selected_colonist_id")) == actor_id, "mouse selected the builder"):
		return false
	await _center(world, origin)
	await _click(_point(origin), MOUSE_BUTTON_RIGHT)
	var rows: Array = hud.call("context_menu_actions")
	var before := FileAccess.get_sha256(SAVE) if FileAccess.file_exists(SAVE) else ""
	var right_click := world.call("world_hit_at_screen", _point(origin)) as Dictionary
	focused_stage = "unsupplied_gate"
	var notes: Array = hud.call("context_menu_notes")
	if not _check(str(right_click.get("id", "")) == stove and rows.any(func(row): return row.get("id") == "demolish")
			and not rows.any(func(row): return row.get("id") == "prioritize_build")
			and notes.has(tr("Deliver all materials before prioritizing construction")),
			"unsupplied blueprint refuses order and explains delivery",
			str({"hit": right_click, "rows": rows, "notes": notes})):
		return false
	await _key(KEY_ESCAPE)
	focused_stage = "work_roster"
	if build_only and not await _turn_off_auto_construction(world, hud, actor_id):
		return _check(false, "actual Work panel turns off auto construction before material delivery")
	world.call("set_simulation_paused", false)
	focused_stage = "material_delivery"
	if not _check(await _wait(func(): return world.call("is_building_supplied", stove), 135),
			"natural material deliveries satisfy the build order"):
		return false
	world.call("set_simulation_paused", true)
	if not build_only and not await _turn_off_auto_construction(world, hud, actor_id):
		return _check(false, "actual Work panel can turn off automatic construction")
	await _center(world, actor.call("world_tile"))
	await _click(_point(actor.call("world_tile")))
	await _center(world, origin)
	focused_stage = "find_site"
	var target := _stove_point(world, origin, stove)
	if not _check(target != Vector2.INF, "visible stove footprint hit from the current camera",
			str(world.call("world_hit_at_screen", _point(origin)))):
		return false
	await _click(target, MOUSE_BUTTON_RIGHT)
	rows = hud.call("context_menu_actions")
	var action := -1
	for i in rows.size():
		if rows[i].get("id") == "prioritize_build":
			action = i
			break
	focused_stage = "order_offer"
	if not _check(action >= 0, "mouse menu offers prioritize on actual supplied stove",
			str({"rows": rows, "notes": hud.call("context_menu_notes"),
				"hit": world.call("world_hit_at_screen", target)})):
		return false
	await _click((hud.call("context_menu_row_rect", action) as Rect2).get_center())
	focused_stage = "named_claim"
	if not _check(str(actor.get("work_source")) == "manual"
			and str(actor.get("work_building_id")) == stove
			and world.call("work_claims").get("build:" + stove) == actor_id,
			"manual builder holds the existing site claim", str(world.call("work_claims"))):
		return false
	world.call("set_simulation_paused", false)
	focused_stage = "site_completion"
	if not _check(await _wait(func(): return world.call("is_building_complete", stove), 35),
			"selected builder completes the actual stove"):
		return false
	focused_stage = "release_and_policy"
	return _check(not world.call("work_claims").has("build:" + stove)
			and int(world.call("work_priority_of", actor_id, "construction")) == 0
			and (FileAccess.get_sha256(SAVE) if FileAccess.file_exists(SAVE) else "") == before,
			"explicit completion releases site claim, leaves automatic construction off and does not save")

func _turn_off_auto_construction(world: Node, hud: Node, id: String) -> bool:
	var work := hud.find_child("ColonistsWorkButton", true, false) as Button
	if work == null or not work.is_visible_in_tree():
		return false
	await _click(work.get_global_rect().get_center())
	var index := int(world.call("colonist_index_by_id", id))
	if index < 0 or not hud.call("roster_visible"):
		return false
	var row: Rect2 = hud.call("roster_row_rect", index)
	var clip: Rect2 = hud.call("roster_view_rect")
	if not clip.has_point(row.get_center()):
		return false
	await _click(row.get_center())
	if hud.call("roster_selection") != [id]:
		return false
	for attempt in 20:
		if str(hud.call("marked_job")) == "construction":
			break
		var job := hud.find_child("WorkPriorityJob", true, false) as Button
		if job == null or not job.is_visible_in_tree() or job.disabled:
			return false
		await _click(job.get_global_rect().get_center())
	var off := hud.find_child("WorkPriority0", true, false) as Button
	if str(hud.call("marked_job")) != "construction" or off == null or not off.is_visible_in_tree() or off.disabled:
		return false
	await _click(off.get_global_rect().get_center())
	await _click(work.get_global_rect().get_center())
	return int(world.call("work_priority_of", id, "construction")) == 0 and not hud.call("roster_visible")


## A worker can stand over one edge of a building; click an actually visible
## portion of the two-tile stove rather than treating the origin as its button.
func _stove_point(world: Node, origin: Vector2i, stove: String) -> Vector2:
	for tile: Vector2i in BuildingTypes.footprint_cells(STOVE, origin):
		for delta: Vector2 in [Vector2.ZERO, Vector2(-4, 0), Vector2(4, 0)]:
			var screen := root.get_canvas_transform() * (Memory.tile_center_world(tile) + delta)
			var hit: Dictionary = world.call("world_hit_at_screen", screen)
			if str(hit.get("id", "")) == stove and bool(hit.get("visible", false)):
				return screen
	return Vector2.INF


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
	if build_only:
		return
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

func _finish() -> void:
	print("UF_BUILD_PRIORITY passed=%d total=%d failed=%d" % [checks - failures, checks, failures])
	if build_only:
		print("UF_ONE_TIME_BUILD_STAGE stage=%s" % focused_stage)
		print("UF_ONE_TIME_BUILD result=%s" % ("passed" if built_once and failures == 0 else "failed"))
	quit(0 if failures == 0 and (not build_only or built_once) else 1)
