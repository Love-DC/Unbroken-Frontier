extends SceneTree
## Before/after natural bed construction on the same colony and work policies.
## Never creates timber, terrain, work/food state or worker locations.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")
const Arch := preload("res://scripts/dev/architect_input.gd")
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-bed-timber.") != ""
	if DisplayServer.get_name() != "Windows":
		return false
	# The Windows CI runner creates and supplies a fresh directory explicitly.
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_BED_TIMBER_PROFILE").replace("\\", "/").trim_suffix("/")
	var name := home.get_file()
	var suffix := name.trim_prefix("uf-ci-bed-timber-")
	if home.is_empty() or home != requested or not home.is_absolute_path() \
			or home != home.simplify_path() or not name.begins_with("uf-ci-bed-timber-") \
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

func player_blueprint(world: Node, type_id: String, tile: Vector2i) -> String:
	await key(KEY_B)
	var idx: int = await Arch.find_row(world, type_id, key)
	if idx < 0:
		return ""
	await Arch.choose(world, idx, key)
	var p: Vector2 = await screen_tile(world, tile)
	await click(p)
	var st: Dictionary = world.architect_status()
	var id: String = str(st.get("last_placed_id", ""))
	var record: Dictionary = world.building_record(id)
	await key(KEY_B)
	if record.get("type") == type_id and Vector2i(int(record.x), int(record.y)) == tile and record.get("state") == "blueprint":
		return id
	return ""

func timber(world: Node) -> Dictionary:
	var mem: Object = world.map_memory()
	var trees := 0
	var logs := 0
	for visible_key: String in mem.visible_keys():
		var tile := Memory.tile_from_key(visible_key)
		var tree: Dictionary = world.tree_info(tile)
		if tree.get("available", false) and int(tree.get("tree_id", 0)) != 0:
			trees += 1
		logs += int(world.ground_item_count(tile, "wood.log"))
	var colony: Object = world.colony_object()
	var carried := 0
	for id: String in world.colonist_ids():
		var cargo: Dictionary = colony.call("cargo_of", id)
		if cargo.get("item_type_id") == "wood.log":
			carried += int(cargo.get("count", 0))
	return {"visible_trees": trees, "ground_logs": logs, "carried_logs": carried,
		"stocked_logs": int(colony.call("storage_total_all", "wood.log"))}

func work_policy(world: Node) -> Dictionary:
	var result := {}
	for row: Dictionary in world.work_report():
		result[row.id] = [row.chopping, row.hauling, row.construction, row.mining]
	return result

func scout(world: Node, hud: Node, actor: Node2D, hint: Vector2i) -> bool:
	var from: Vector2i = actor.call("world_tile")
	for offset in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.DOWN, Vector2i.RIGHT, Vector2i.UP]:
		var target: Vector2i = hint + offset
		if target == from or not world.map_memory().is_visible(target) or not world.is_tile_walkable(target) \
				or not world.find_path(from, target, 4096).get("ok", false):
			continue
		var point: Vector2 = await screen_tile(world, target)
		var hit: Dictionary = world.world_hit_at_screen(point)
		if hit.get("kind") not in ["tile", "plant"] or not hit.get("visible", false):
			continue
		await click(point, MOUSE_BUTTON_RIGHT)
		if hud.context_menu_open():
			var rows: Array = hud.context_menu_actions()
			var idx := rows.find_custom(func(a): return a.get("id") == "move_to_tile")
			if idx < 0:
				await key(KEY_ESCAPE)
				continue
			await click(hud.context_menu_row_rect(idx).get_center())
		var deadline := Time.get_ticks_msec() + 16000
		while Time.get_ticks_msec() < deadline:
			if actor.call("world_tile") == target:
				print("BED_TIMBER_WALK ", target, " ", timber(world))
				return true
			await process_frame
	return false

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
	TranslationServer.set_locale("en")
	var slot: String = world.session_slot()
	ck(world.building_ids().is_empty() and world.set_player_simulation_speed(3.0), "no prebuilt house, true 3x for actions")
	var colony: Object = world.colony_object()
	var ids: Array = world.colonist_ids()
	for id: String in ids:
		for job: String in ["foraging", "production", "mining", "research", "hauling", "construction", "chopping"]:
			world.set_work_priority(id, job, 1 if job in ["construction", "hauling"] else (3 if job == "chopping" else 0))
	var policy := work_policy(world)
	var bed := Vector2i.ZERO
	var found := false
	for r in range(2, 8):
		for x in range(-r, r + 1):
			for y in range(-r, r + 1):
				if maxi(absi(x), absi(y)) != r:
					continue
				var tile := Vector2i(x, y)
				if world.map_memory().is_visible(tile) and world.map_memory().is_visible(tile + Vector2i.DOWN) \
					and world.is_tile_walkable(tile) and bool(colony.call("can_place", "wood_bed", tile).get("ok", false)):
					bed = tile
					found = true
					break
			if found:
				break
		if found:
			break
	if not ck(found, "natural bed blueprint site"):
		finish()
		return
	var bed_id := await player_blueprint(world, "wood_bed", bed)
	if not ck(not bed_id.is_empty(), "actual B / architect / mouse blueprint"):
		finish()
		return
	var wait_end: float = world.simulation_time() + 180.0
	world.set("simulation_scale", 240.0)
	var until := Time.get_ticks_msec() + 12000
	while world.simulation_time() < wait_end and Time.get_ticks_msec() < until:
		await process_frame
	world.set("simulation_scale", 1.0)
	var before := timber(world)
	var delivery: Dictionary = colony.call("delivered_of", bed_id)
	var state: String = world.building_construction_status(bed_id)
	print("BED_TIMBER_BEFORE ", before, " site=", state, " delivered=", delivery, " policy=", policy)
	if not ck(state == "waiting for materials" and before.ground_logs == 0 and before.carried_logs == 0 \
			and before.stocked_logs == 0 and int(delivery.get("wood.log", 0)) == 0, "initially no real log supplies although hauling and construction are enabled"):
		finish()
		return
	ck(before.visible_trees == 0, "no trees are available in the initial visible work area")
	world.select_colonist(0)
	var actor := world.get_node("Colonists").get_child(0) as Node2D
	var opened := false
	for waypoint: Vector2i in [Vector2i(-3, 3), Vector2i(-6, 7), Vector2i(-7, 10), Vector2i(-10, 10)]:
		if not await scout(world, hud, actor, waypoint):
			break
		if int(timber(world).visible_trees) >= 2:
			opened = true
			break
	if not ck(opened, "the player actually scouts to a visible stand of ordinary trees"):
		finish()
		return
	ck(policy == work_policy(world) and world.session_slot() == slot, "same work priorities and same colony before/after scouting")
	var saw_chop := false
	var saw_haul := false
	var saw_build := false
	until = Time.get_ticks_msec() + 105000
	# Only observation wait is accelerated. All timber, delivery and build
	# commits are produced by the shipped work and simulation, not fixture writes.
	world.set("simulation_scale", 64.0)
	RenderingServer.set_render_loop_enabled(false)
	while Time.get_ticks_msec() < until:
		for row: Dictionary in world.work_report():
			saw_chop = saw_chop or row.get("job") == "chop"
			saw_haul = saw_haul or (row.get("job") in ["haul", "haul_fetch"] and row.get("building") == bed_id)
			saw_build = saw_build or (row.get("job") == "build" and row.get("building") == bed_id)
		if world.is_building_complete(bed_id):
			break
		await process_frame
	world.set("simulation_scale", 1.0)
	RenderingServer.set_render_loop_enabled(true)
	delivery = colony.call("delivered_of", bed_id)
	print("BED_TIMBER_AFTER ", timber(world), " site=", world.building_construction_status(bed_id),
		" delivered=", delivery, " sources=", [saw_chop, saw_haul, saw_build])
	ck(saw_chop, "real source trees are chopped by the existing job")
	ck(saw_haul and int(delivery.get("wood.log", 0)) == 6, "normal source and hauling routes deliver the real bed material bill")
	ck(saw_build and world.is_building_complete(bed_id), "same once-blocked bed is completed by the existing builder job")
	finish()

func finish() -> void:
	RenderingServer.set_render_loop_enabled(true)
	await frames(60)
	print("UF_BED_TIMBER %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)
