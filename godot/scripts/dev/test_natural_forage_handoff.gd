extends SceneTree
## Normal-menu rescue-to-marked-harvest handoff, no world/need injection.
## Accelerates only the wait for natural hunger, then uses real player 3×.
## The player adds a real G designation while rescue gathering is active.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")
const Plants := preload("res://scripts/world/plant_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, detail: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", detail)
	return ok

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func click(point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	root.warp_mouse(point)
	await frames(3)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.position = point
		e.global_position = point
		e.pressed = down
		root.push_input(e, true)
		await frames(3)

func click_button(name: String) -> bool:
	var button := current_scene.find_child(name, true, false) as BaseButton
	if not ck(button != null and button.is_visible_in_tree(), "formal menu button " + name):
		return false
	await click(button.get_global_rect().get_center())
	return true

func isolated_rendered_profile() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-forage-handoff.") != ""
	if DisplayServer.get_name() != "Windows":
		return false
	# The Windows CI runner creates and supplies a fresh directory explicitly.
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_FORAGE_HANDOFF_PROFILE").replace("\\", "/").trim_suffix("/")
	var name := home.get_file()
	var suffix := name.trim_prefix("uf-ci-forage-handoff-")
	if home.is_empty() or home != requested or not home.is_absolute_path() \
			or home != home.simplify_path() or not name.begins_with("uf-ci-forage-handoff-") \
			or suffix.length() != 32 or not suffix.is_valid_hex_number(false):
		return false
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func screen_tile(world: Node, tile: Vector2i) -> Vector2:
	var center: Vector2 = Memory.tile_center_world(tile)
	world.pan_camera(center - world.camera_position())
	await frames(8)
	return root.get_canvas_transform() * center

func key(code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = down
		root.push_input(e, true)
		await frames(2)

func mark_one(hud: Node, point: Vector2) -> void:
	hud.call("toggle_roster")
	await key(KEY_G)
	root.warp_mouse(point)
	await frames(3)
	# Dispatch the same-frame click through the real berry overlay, not the
	# model method. Phases between input events never mutate game data directly.
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = point
		e.global_position = point
		root.push_input(e, true)
	await frames(3)

func ground_berries(world: Node, tile: Vector2i) -> int:
	var count := 0
	for row: Dictionary in world.ground_items_at(tile).get("items", []):
		if row.get("item_type_id") == "food.berry":
			count += int(row.get("count", 0))
	return count

func run() -> void:
	if not isolated_rendered_profile() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	change_scene_to_file(MENU)
	await frames(18)
	if not await click_button("ColoniesButton") or not await click_button("CreateColony"):
		finish()
		return
	for _i in 200:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var world := current_scene
	if not ck(world != null and world.has_method("session_slot") and not world.load_failed(), "normal-menu fresh colony"):
		finish()
		return
	var hud := world.get_node("HUD")
	if hud.guide_visible():
		hud.dismiss_guide()
	var policy: Object = world.get("work_settings")
	var colony: Object = world.colony_object()
	var actors: Array = world.colonist_ids()
	ck(actors.size() == 2 and world.building_ids().is_empty() and policy.berry_marks.is_empty(),
		"ordinary two-founder map without injected structures or marks")
	for id: String in actors:
		ck(float(colony.call("food_value", id)) > 99.0, "founder begins naturally fed")
	ck(world.set_player_simulation_speed(3.0) and bool(policy.emergency_foraging), "emergency starts and stays enabled")
	world.set("simulation_scale", 7200.0)
	world.set_simulation_paused(false)
	RenderingServer.set_render_loop_enabled(false)
	var emergency_ids := {}
	var deadline := Time.get_ticks_msec() + 105000
	while Time.get_ticks_msec() < deadline:
		var elapsed: float = world.simulation_time()
		for row: Dictionary in world.work_report():
			if row.get("job") == "emergency_forage" and float(row.food) <= 25.0 and not str(row.claimed_key).is_empty():
				emergency_ids[row.id] = {"key": row.claimed_key, "food": row.food}
		if not emergency_ids.is_empty() or elapsed > 24000.0:
			break
		await process_frame
	world.set_simulation_paused(true)
	world.set("simulation_scale", 1.0)
	RenderingServer.set_render_loop_enabled(true)
	if not ck(not emergency_ids.is_empty(), "founder enters a real natural emergency trip"):
		finish()
		return
	var actor_id: String = str(emergency_ids.keys()[0])
	var participants: Array = world.colonist_ids()
	var actor := world.get_node("Colonists").get_child(participants.find(actor_id)) as Node2D
	var start: Vector2i = actor.world_tile()
	# Pick another real ripe berry bush, which is neither an emergency claim
	# nor a recalled fog fact. No crop is moved, planted, ripened or injected.
	var memory: Object = world.map_memory()
	var candidates: Array[Vector2i] = []
	for visible_key: String in memory.visible_keys():
		var tile := Memory.tile_from_key(visible_key)
		var info: Dictionary = world.plant_info(tile)
		if info.get("available", false) and not info.get("corrupted", true) and info.get("species", 0) == Plants.BERRY_BUSH \
				and info.get("mature", false) and tile.distance_squared_to(start) <= 100 \
				and world.debug_claim_owner("forage:%d,%d" % [tile.x, tile.y]) == "" and world.is_tile_walkable(tile):
			candidates.append(tile)
	candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.distance_squared_to(start) < b.distance_squared_to(start))
	var target: Vector2i
	var found := false
	for tile: Vector2i in candidates:
		if bool(world.find_path(start, tile, 1024).get("ok", false)):
			target = tile
			found = true
			break
	if not ck(found, "another naturally ripe unclaimed bush is reachable and visible"):
		finish()
		return
	# A player may set this role while emergency gathering has priority.
	for id: String in actors:
		for job: String in ["mining", "research", "chopping", "hauling", "construction", "production"]:
			world.set_work_priority(id, job, 0)
		world.set_work_priority(id, "foraging", 1)
	var before_ground := ground_berries(world, target)
	var point := await screen_tile(world, target)
	await mark_one(hud, point)
	if not ck(policy.berry_marks.has(target) and policy.berry_marks.size() == 1, "real G menu and drag add the independent normal harvest mark"):
		finish()
		return
	ck(bool(policy.emergency_foraging) and world.player_simulation_speed() == 3.0
		and world.debug_claim_owner(emergency_ids[actor_id].key) == actor_id,
		"ordinary role and designation did not cancel the urgent task or turn off automatic rescue")
	world.set_simulation_paused(false)
	deadline = Time.get_ticks_msec() + 50000
	var recovered := {}
	var handoff := ""
	while Time.get_ticks_msec() < deadline:
		for row: Dictionary in world.work_report():
			if emergency_ids.has(row.id) and float(row.food) > 25.0 \
					and world.debug_claim_owner(emergency_ids[row.id].key) != row.id:
				recovered[row.id] = true
			if recovered.has(row.id) and row.get("job") == "forage" and row.get("target") == target:
				handoff = str(row.id)
		if not handoff.is_empty() and ground_berries(world, target) >= before_ground + 2:
			break
		await process_frame
	world.set_simulation_paused(true)
	ck(not recovered.is_empty(), "a natural rescued founder eats above the urgent threshold and releases the old berry claim")
	ck(not handoff.is_empty(), "same rescued founder resumes the player-marked ordinary harvest")
	ck(ground_berries(world, target) >= before_ground + 2,
		"marked bush yields a real ordinary multi-berry harvest rather than a rescue nibble")
	ck(bool(policy.emergency_foraging), "emergency safety setting stays on throughout the handoff")
	finish()

func finish() -> void:
	RenderingServer.set_render_loop_enabled(true)
	await frames(60)
	print("UF_FORAGE_HANDOFF %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)
