extends RefCounted

## After-meal continuation for the shared first-day probe. This helper does not
## create a session, grant goods/needs, save, restart, or invoke an action directly.
const World := preload("res://scripts/world/exploration_state.gd")
const Architect := preload("res://scripts/dev/architect_input.gd")
const Rest := preload("res://scripts/world/rest_config.gd")
const BAD := Vector2i(32767, 32767)
const BED := "wood_bed"
const TIMBER := "wood.log"
const BUILD_LIMIT_MS := 125000
const REST_WAIT_NORMAL_MS := 15000

static func frames(driver: SceneTree, count: int) -> void:
	for _i in count:
		await driver.process_frame

static func keys(driver: SceneTree, code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		driver.root.push_input(event, true)
		await frames(driver, 2)

static func click(driver: SceneTree, point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	driver.root.push_input(motion, true)
	await driver.process_frame
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = button
		event.button_mask = (MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if down else 0
		event.pressed = down
		driver.root.push_input(event, true)
		await driver.process_frame

static func aim(driver: SceneTree, world: Node, target: Vector2) -> Vector2:
	var view := driver.root.get_visible_rect()
	var anchor := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var center: Vector2 = world.call("camera_position")
	var zoom: float = world.call("camera_zoom")
	if zoom <= 0.0:
		return Vector2(-1000, -1000)
	var point: Vector2 = driver.root.get_canvas_transform() * target
	world.call("pan_camera", (point - anchor) / zoom)
	await frames(driver, 5)
	return driver.root.get_canvas_transform() * target

static func select_actor(driver: SceneTree, world: Node, actor: Node2D, resident: String) -> bool:
	var point := await aim(driver, world, actor.global_position)
	await click(driver, point)
	return str(world.call("selected_colonist_id")) == resident

static func choose_site(world: Node, colony: Object, from: Vector2i) -> Vector2i:
	for radius in range(2, 6):
		for dx in range(-radius, radius + 1):
			for dy in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dy)) != radius:
					continue
				var tile := from + Vector2i(dx, dy)
				if world.call("tile_state", tile) != World.VISIBLE or not bool(world.call("is_tile_walkable", tile)):
					continue
				if not bool(colony.call("can_place", BED, tile).get("ok", false)):
					continue
				var plan: Dictionary = world.call("find_path", from, tile, 4096)
				if plan.get("ok", false):
					return tile
	return BAD

static func plan_bed(driver: SceneTree, world: Node, tile: Vector2i) -> String:
	await keys(driver, KEY_B)
	var send_key := func(code: Key) -> void:
		await keys(driver, code)
	var row: int = await Architect.find_row(world, BED, send_key)
	if row < 0:
		await keys(driver, KEY_B)
		return ""
	await Architect.choose(world, row, send_key)
	var point := await aim(driver, world, World.tile_center_world(tile))
	await click(driver, point)
	var state: Dictionary = world.call("architect_status")
	var id := str(state.get("last_placed_id", ""))
	await keys(driver, KEY_B)
	var record: Dictionary = world.call("building_record", id)
	return id if str(record.get("type", "")) == BED and str(record.get("state", "")) == "blueprint" \
		and Vector2i(int(record.get("x", 0)), int(record.get("y", 0))) == tile else ""

static func action(driver: SceneTree, world: Node, hud: Node, target: Vector2i, kind: String, id: String, verb: String) -> bool:
	var point := await aim(driver, world, World.tile_center_world(target))
	var hit: Dictionary = world.call("world_hit_at_screen", point)
	if str(hit.get("kind", "")) != kind or (not id.is_empty() and str(hit.get("id", "")) != id):
		return false
	await click(driver, point, MOUSE_BUTTON_RIGHT)
	var rows: Array = hud.call("context_menu_actions")
	for size_i in rows.size():
		if str(rows[size_i].get("id", "")) != verb:
			continue
		var rect: Rect2 = hud.call("context_menu_row_rect", size_i)
		if rect.size.x > 0 and rect.size.y > 0:
			await click(driver, rect.get_center())
			return true
	await keys(driver, KEY_ESCAPE)
	return false

static func physical_energy(colony: Object, resident: String) -> float:
	return float(colony.call("energy_value", resident))

static func fail(state: Dictionary, code: int) -> Dictionary:
	state["stage"] = code
	print("UF_FIRST_DAY_HOUSING_STAGE ", code, " diagnostic=", int(bool(state.get("diagnostic_wait_used", false))))
	return state

static func after_meal(driver: SceneTree, world: Node, handoff: Dictionary) -> Dictionary:
	var result := {"ok": false, "stage": 0, "diagnostic_wait_used": false}
	if world == null or bool(world.call("load_failed")) or str(world.call("session_slot")) != str(handoff.get("slot", "")):
		return fail(result, 10)
	var resident := str(handoff.get("eater", ""))
	var actor := world.call("_colonist_by_id", resident) as Node2D
	if actor == null or resident.is_empty() or float(handoff.get("food_after", 0.0)) <= float(handoff.get("food_before", 0.0)):
		return fail(result, 11)
	var colony: Object = world.call("colony_object")
	var hud := world.get_node("HUD")
	var from: Vector2i = actor.call("world_tile")
	var tile := choose_site(world, colony, from)
	if tile == BAD:
		return fail(result, 12)
	var bed := await plan_bed(driver, world, tile)
	if bed.is_empty() or int(colony.call("delivered_of", bed).get(TIMBER, 0)) != 0:
		return fail(result, 13)
	var bill := int(colony.call("build_materials", bed).get(TIMBER, 0))
	var seen_supply := false
	var cutoff := Time.get_ticks_msec() + BUILD_LIMIT_MS
	while Time.get_ticks_msec() < cutoff:
		seen_supply = seen_supply or bill > 0 and int(colony.call("delivered_of", bed).get(TIMBER, 0)) >= bill
		if world.call("is_building_complete", bed):
			break
		await driver.process_frame
	if not bool(world.call("is_building_complete", bed)) or not seen_supply:
		return fail(result, 14 if not seen_supply else 15)
	result["bed"] = bed
	result["resident"] = resident
	result["bed_energy"] = physical_energy(colony, resident)
	result["bed_time"] = float(world.call("simulation_time"))
	cutoff = Time.get_ticks_msec() + REST_WAIT_NORMAL_MS
	while Time.get_ticks_msec() < cutoff and physical_energy(colony, resident) >= Rest.REST_END_THRESHOLD:
		await driver.process_frame
	if physical_energy(colony, resident) >= Rest.REST_END_THRESHOLD:
		if not await select_actor(driver, world, actor, resident):
			return fail(result, 17)
		var point := await aim(driver, world, World.tile_center_world(tile))
		var hit: Dictionary = world.call("world_hit_at_screen", point)
		if hit.get("kind") != "building" or hit.get("id") != bed:
			return fail(result, 37)
		await click(driver, point, MOUSE_BUTTON_RIGHT)
		var rows: Array = hud.call("context_menu_actions")
		if not bool(hud.call("context_menu_open")) or rows.any(
				func(row: Dictionary) -> bool: return row.get("id") == "rest_at_bed"):
			return fail(result, 38)
		await keys(driver, KEY_ESCAPE)
		var energy := physical_energy(colony, resident)
		var speed := float(world.call("player_simulation_speed"))
		if energy < Rest.REST_END_THRESHOLD or speed <= 0.0 or not is_equal_approx(float(world.get("simulation_scale")), 1.0):
			return fail(result, 37)
		result["bed_energy"] = energy
		result["bed_time"] = float(world.call("simulation_time"))
		var remaining := maxf(0.0, energy - Rest.REST_END_THRESHOLD) / Rest.DRAIN_PER_SIMULATED_SECOND / speed
		print("UF_FIRST_DAY_REST_BLOCK energy_x100=", roundi(energy * 100.0), " minimum_wall_seconds=", ceili(remaining))
		return fail(result, 16)
	if bool(colony.call("should_seek_food", resident)):
		return fail(result, 39)
	if not await select_actor(driver, world, actor, resident):
		return fail(result, 17)
	if not await action(driver, world, hud, tile, "building", bed, "rest_at_bed"):
		return fail(result, 18)
	cutoff = Time.get_ticks_msec() + 35000
	while Time.get_ticks_msec() < cutoff and (actor.call("world_tile") != tile or not bool(actor.get("is_resting"))):
		await driver.process_frame
	if actor.call("world_tile") != tile or not bool(actor.get("is_resting")):
		return fail(result, 19)
	var started_energy := physical_energy(colony, resident)
	var recovered := false
	cutoff = Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < cutoff and actor.call("world_tile") == tile:
		if physical_energy(colony, resident) > started_energy + 0.005:
			recovered = true
			break
		await driver.process_frame
	if not recovered:
		return fail(result, 20)
	result["ok"] = true
	result["bed_energy"] = physical_energy(colony, resident)
	result["bed_time"] = float(world.call("simulation_time"))
	return fail(result, 21)

static func after_restart(driver: SceneTree, world: Node, handoff: Dictionary) -> Dictionary:
	var result := {"ok": false, "stage": 0, "diagnostic_wait_used": bool(handoff.get("diagnostic_wait_used", false))}
	if world == null or bool(world.call("load_failed")) or str(world.call("session_slot")) != str(handoff.get("slot", "")):
		return fail(result, 30)
	var bed := str(handoff.get("bed", ""))
	var resident := str(handoff.get("resident", ""))
	var actor := world.call("_colonist_by_id", resident) as Node2D
	var colony: Object = world.call("colony_object")
	var record: Dictionary = world.call("building_record", bed)
	var elapsed := float(world.call("simulation_time"))
	if actor == null or str(record.get("type", "")) != BED or str(record.get("state", "")) != "complete" \
			or elapsed < float(handoff.get("bed_time", INF)) \
			or absf(physical_energy(colony, resident) - float(handoff.get("bed_energy", INF))) > 2.0:
		return fail(result, 31)
	var hud := world.get_node("HUD")
	if not await select_actor(driver, world, actor, resident):
		return fail(result, 32)
	var memory: Object = world.call("map_memory")
	var candidates: Array[Vector2i] = []
	for raw in memory.call("visible_keys"):
		var tile := World.tile_from_key(str(raw))
		var tree: Dictionary = world.call("tree_info", tile)
		if bool(tree.get("mature", false)) and not bool(tree.get("corrupted", false)):
			candidates.append(tile)
	var here: Vector2i = actor.call("world_tile")
	candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.distance_squared_to(here) < b.distance_squared_to(here))
	for index in mini(8, candidates.size()):
		var tile := candidates[index]
		if not await action(driver, world, hud, tile, "tree", "", "chop_tree"):
			continue
		if str(actor.get("work_kind")) == "chop" and str(actor.get("work_source")) == "manual" \
				and actor.get("work_tile") == tile \
				and str(world.get("scheduler").call("owner_of", "chop:%d,%d" % [tile.x, tile.y])) == resident:
			result["ok"] = true
			return fail(result, 33)
	return fail(result, 34)
