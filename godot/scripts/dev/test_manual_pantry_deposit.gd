extends SceneTree

# Focused controller regression; it uses the real world generator, harvest, pickup,
# context dispatcher and walker. Only the empty finished pantry is a fixture.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const PANTRY := "wood_food_bin"
const BERRY := "food.berry"
const CARRIER := "Colonist0"
const COMMAND := "store_carried_food"
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var profile := Guard.windows_exact_home("uf-ci-manual-pantry-", "UF_CI_MANUAL_PANTRY_PROFILE") \
		if OS.get_name() == "Windows" else Guard.exact_home("uf-manual-pantry.")
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-manual-pantry"]) \
			or profile == "" \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file("res://scenes/game/colony_world.tscn") != OK \
			or not await wait_for(func(): return current_scene != null and current_scene.has_method("colonist_ids") and current_scene.call("colonist_ids").size() > 0):
		quit(2)
		return
	if not bool(current_scene.call("start_new_world", "manual_pantry")):
		quit(2)
		return
	for _i in 40:
		await process_frame
	await exercise(current_scene)
	print("UF_MANUAL_PANTRY passed=", checks - failures, " total=", checks)
	quit(0 if failures == 0 and checks == 25 else 1)

func exercise(world: Node) -> void:
	var c: Object = world.call("colony_object")
	var actor := world.get_node("Colonists").get_child(0)
	for id in world.call("colonist_ids"):
		for job in ["construction", "hauling", "production", "foraging", "chopping", "mining"]:
			world.call("set_work_priority", id, job, 1 if job == "foraging" else 0)
	world.call("select_colonist", 0)
	print("UF_MANUAL_PANTRY_READY")
	var berry := Vector2i(-1, 2) # naturally ripe in the unmodified default seed
	world.call("set_player_simulation_speed", 3.0)
	var seen := await wait_for(func(): return bool(world.call("_forage_info", berry).get("mature", false)), 120)
	var marked: bool = seen and world.call("mark_berry_rect", berry, berry, false) == 1
	if not check(marked
			and await wait_for(func(): return int(world.call("ground_item_count", berry, BERRY)) > 0, 480),
			"natural berries actually harvested onto ground"):
		return
	for id in world.call("colonist_ids"):
		world.call("set_work_priority", id, "foraging", 0)
	var before := int(world.call("ground_item_count", berry, BERRY))
	var pickup: Dictionary = await open_context(world, berry)
	if not check(has_action(pickup, "pickup") and bool(world.call("execute_context_action", "pickup").get("ok")), "ordinary manual pickup"):
		return
	if not check(await wait_for(func(): return int(c.call("cargo_of", CARRIER).get("count", 0)) > 0), "walked and picked up berries"):
		return
	var cargo: Dictionary = c.call("cargo_of", CARRIER)
	var amount := int(cargo.count)
	if not check(cargo.item_type_id == BERRY and amount + int(world.call("ground_item_count", berry, BERRY)) == before, "ground plus same carrier conserved"):
		return
	var site := Vector2i(999, 999)
	var id := ""
	var anchor: Vector2i = actor.call("world_tile")
	for offset in [Vector2i(4, 0), Vector2i(-4, 0), Vector2i(0, -4), Vector2i(0, 4), Vector2i(3, 3), Vector2i(-3, -3), Vector2i(3, -3), Vector2i(-3, 3)]:
		var point: Vector2i = anchor + offset
		if world.call("tile_state", point) != Memory.VISIBLE:
			continue
		var lane: Dictionary = world.call("find_path", anchor, point + Vector2i.DOWN, 2048)
		if not bool(lane.get("ok", false)):
			continue
		var placed: Dictionary = world.call("place_building", PANTRY, point)
		id = str(placed.get("id", ""))
		if id != "":
			site = point
			break
	if not check(id != "" and bool(world.call("is_building_complete", id)) and int(c.call("storage_total", id)) == 0, "completed isolated pantry fixture"):
		return
	if not check(bool(c.call("set_pantry_meals_only", id, true)), "automatically accepts meals only"):
		return
	var offered: Dictionary = await open_context(world, site)
	if not check(has_action(offered, COMMAND), "manual berry intake offered despite auto-only meals"):
		return
	world.call("select_colonist", 1)
	if not check(not bool(world.call("execute_context_action", COMMAND).get("ok")) \
			and int(c.call("cargo_of", CARRIER).get("count", 0)) == amount, "stale actor rejected without transfer"):
		return
	world.call("select_colonist", 0)
	offered = await open_context(world, site)
	var origin: Vector2i = actor.call("world_tile")
	var target: Vector2i = c.call("building_interact_tile", id)
	if not check(has_action(offered, COMMAND) and origin != target \
			and bool(world.call("execute_context_action", COMMAND).get("ok")), "single actor ordered to selected pantry"):
		return
	if not check(int(c.call("storage_total", id, BERRY)) == 0 and int(c.call("cargo_of", CARRIER).get("count", 0)) == amount, "no remote deposit"):
		return
	if not check(await wait_for(func(): return int(c.call("storage_total", id, BERRY)) == amount), "same pantry received real berries after walking"):
		return
	if not check(actor.call("world_tile") == target and (c.call("cargo_of", CARRIER) as Dictionary).is_empty() \
		and bool(c.call("pantry_meals_only", id)) and world.call("debug_claim_owner", "pantry:store:" + CARRIER) == "", "complete conserved transfer; auto setting preserved; claim released"):
		return
	await check_interruptions(world, actor, c, id, site)

# Capacity and disappearance are separate controlled counterexamples. Restore
# one of the real berries using the normal retrieve order before saturating.
func check_interruptions(world: Node, actor: Node, c: Object, id: String, site: Vector2i) -> void:
	var got: Dictionary = world.call("command_retrieve_from_storage", id, 1, BERRY)
	if not check(bool(got.get("ok")) and await wait_for(func(): return int(c.call("cargo_of", CARRIER).get("count", 0)) == 1),
			"retrieved one of those berries through the real ledger"):
		return
	var remaining := int(c.call("storage_remaining", id))
	var fill: Dictionary = c.call("add_storage", id, "food.meal", remaining)
	if not check(bool(fill.get("ok")) and int(c.call("storage_remaining", id)) == 0, "controlled full pantry"):
		return
	var full := await open_context(world, site)
	if not check(not has_action(full, COMMAND) and not bool(world.call("execute_context_action", COMMAND).get("ok")) \
			and int(c.call("cargo_of", CARRIER).get("count", 0)) == 1, "full pantry refuses without losing cargo"):
		return
	var anchor: Vector2i = actor.call("world_tile")
	var new_bin := ""
	var new_site := Vector2i.ZERO
	for offset in [Vector2i(-4, 0), Vector2i(0, -4), Vector2i(0, 4), Vector2i(4, 0), Vector2i(3, 3), Vector2i(-3, -3), Vector2i(3, -3), Vector2i(-3, 3)]:
		var point: Vector2i = anchor + offset
		if world.call("tile_state", point) != Memory.VISIBLE:
			continue
		var lane: Dictionary = world.call("find_path", anchor, point + Vector2i.DOWN, 2048)
		if not bool(lane.get("ok", false)):
			continue
		var placed: Dictionary = world.call("place_building", PANTRY, point)
		new_bin = str(placed.get("id", ""))
		if new_bin != "":
			new_site = point
			break
	if not check(new_bin != "", "second empty completed pantry"):
		return
	await open_context(world, new_site) # frame the pantry before enabling the job
	world.call("set_work_priority", CARRIER, "hauling", 1)
	if not check(await wait_for(func(): return (actor.get("work_source") == "auto"
			and actor.get("work_kind") == "haul" and actor.get("work_building_id") == new_bin
			and bool(actor.get("has_work_target"))), 420), "a genuine queued automatic deposit is walking"):
		return
	var menu: Dictionary = world.call("context_actions_at_screen",
		root.get_canvas_transform() * Memory.tile_center_world(new_site))
	if not check(has_action(menu, COMMAND) and bool(world.call("execute_context_action", COMMAND).get("ok"))
			and actor.get("work_source") == "manual" and actor.get("work_kind") == COMMAND
			and bool(actor.get("has_work_target")) and bool(actor.get("path_active"))
			and int(c.call("cargo_of", CARRIER).get("count", 0)) == 1,
			"manual order detaches automatic reservation without clearing the new path or load"):
		return
	world.call("set_work_priority", CARRIER, "hauling", 0)
	if not check(world.call("debug_claim_owner", "pantry:store:" + CARRIER) == CARRIER
			and bool(actor.get("has_work_target")), "disabling automatic haul does not stop the manual leg"):
		return
	var move := Vector2i(999, 999)
	var here: Vector2i = actor.call("world_tile")
	for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var point: Vector2i = here + offset
		if point != c.call("building_interact_tile", new_bin) and bool(world.call("is_tile_walkable", point)):
			if bool(world.call("command_selected_move", Memory.tile_center_world(point))):
				move = point
				break
	if not check(move.x != 999 and world.call("debug_claim_owner", "pantry:store:" + CARRIER) == ""
			and await wait_for(func(): return actor.call("world_tile") == move)
			and int(c.call("cargo_of", CARRIER).get("count", 0)) == 1
			and int(c.call("storage_total", new_bin, BERRY)) == 0,
			"valid replacement move cancels the order, retains cargo, and walks"):
		return
	menu = await open_context(world, new_site)
	if not check(has_action(menu, COMMAND) and bool(world.call("execute_context_action", COMMAND).get("ok")),
			"can re-order after redirect"):
		return
	actor.call("stop")
	if not check(await wait_for(func(): return world.call("debug_claim_owner", "pantry:store:" + CARRIER) == "")
			and int(c.call("cargo_of", CARRIER).get("count", 0)) == 1
			and int(c.call("storage_total", new_bin, BERRY)) == 0,
			"actor stop cancels its unfinished claim and does not move food"):
		return
	menu = await open_context(world, new_site)
	if not check(has_action(menu, COMMAND) and bool(world.call("execute_context_action", COMMAND).get("ok")),
			"fresh manual order still works"):
		return
	if not check(actor.call("world_tile") != c.call("building_interact_tile", new_bin) \
			and bool(world.call("demolish_building", new_bin)), "empty destination removed before arrival"):
		return
	check(await wait_for(func(): return world.call("debug_claim_owner", "pantry:store:" + CARRIER) == "") \
		and int(c.call("cargo_of", CARRIER).get("count", 0)) == 1 \
		and int(c.call("storage_total", new_bin, BERRY)) == 0, "removed destination leaves cargo and releases the claim")

func open_context(world: Node, tile: Vector2i) -> Dictionary:
	var position := Memory.tile_center_world(tile)
	world.call("debug_move_camera", position)
	for _i in 4:
		await process_frame
	return world.call("context_actions_at_screen", root.get_canvas_transform() * position)

func has_action(data: Dictionary, action_id: String) -> bool:
	for action: Dictionary in data.get("actions", []):
		if action.get("id") == action_id:
			return true
	return false

func wait_for(predicate: Callable, frames: int = 2400) -> bool:
	for _i in frames:
		if predicate.call():
			return true
		await process_frame
	return false

func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
	print("PASS " if ok else "FAIL ", label)
	return ok
