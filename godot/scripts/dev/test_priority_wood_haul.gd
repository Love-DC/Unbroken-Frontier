extends SceneTree

## Linux X11 acceptance for actual ground-menu priority wood hauling.
## Default mode: normal new colony, natural resources and a player-built warehouse.
## --uf-priority-wood-boundaries: explicitly controlled conservation/failure cases.
const UI = preload("res://scripts/dev/architect_input.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const BAD := Vector2i(32767,32767)
var world: Node
var hud: Node
var checks := 0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var profile := Guard.exact_home("uf-priority-wood.")
	if profile.is_empty() or DisplayServer.get_name() != "X11" or root.size != Vector2i(900, 600) \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	TranslationServer.set_locale("en")
	var controls := OS.get_cmdline_user_args().has("--uf-priority-wood-boundaries")
	var ok: bool = await boundaries() if controls else await play()
	print("UF_PRIORITY_WOOD ok=%s checks=%d" % [ok, checks])
	quit(0 if ok else 1)

func menu_button(id: String) -> bool:
	var button := current_scene.find_child(id, true, false) as Button
	if button == null or not button.is_visible_in_tree():
		return false
	await click(button.get_global_rect().get_center())
	return true

func play() -> bool:
	if change_scene_to_file("res://scenes/menus/main_menu/main_menu.tscn") != OK:
		return false
	await frames(24)
	if not await menu_button("ColoniesButton"):
		return false
	await frames(8)
	if not check(await menu_button("CreateColony"), "official normal colony clicked"):
		return false
	if not check(await wait_for(func(): return current_scene != null and current_scene.has_method("session_slot"), 20),
			"new world loaded"):
		return false
	world = current_scene
	hud = world.get_node("HUD")
	await frames(28)
	if hud.call("guide_visible"):
		await key(KEY_ENTER)
	await frames(5)
	if not check(world.call("building_ids").is_empty(), "no prefabricated storage"):
		return false
	var speed: Rect2 = hud.call("time_control_button_rect", "3x")
	await click(speed.get_center())
	var actor: Node = world.get_node("Colonists").get_child(0)
	var actor_id := str(actor.get("stable_id"))
	await click((hud.call("colonist_strip_button_rect", actor_id) as Rect2).get_center())
	for cell: Vector2i in [Vector2i(-3, 3), Vector2i(-6, 7), Vector2i(-7, 10)]:
		var scout: bool = world.call("command_selected_move", Memory.tile_center_world(cell))
		if not check(scout and await wait_for(func(): return actor.call("world_tile") == cell, 32), "scout-position setup via ordinary move"):
			return false
	var origin := Vector2i(-8, 9)
	var crate := await place("wood_storage", origin)
	if crate.is_empty() or not check(await wait_for(func(): return world.is_building_complete(crate), 90),
			"real automatic haul and construction completed the ordered small warehouse"):
		return false
	var colony: Object = world.call("colony_object")
	var interact: Vector2i = colony.call("building_interact_tile", crate)
	var item := "wood.log"
	var pick_tile := BAD
	var pick_actor := ""
	var deadline := Time.get_ticks_msec() + 58000
	while Time.get_ticks_msec() < deadline:
		for index in 2:
			var worker: Node = world.get_node("Colonists").get_child(index)
			var id := str(worker.get("stable_id"))
			if not (colony.call("cargo_of", id) as Dictionary).is_empty():
				continue
			var from: Vector2i = worker.call("world_tile")
			for dx in range(-7, 8):
				for dy in range(-7, 8):
					var cell := origin + Vector2i(dx, dy)
					if world.call("tile_state", cell) != Memory.VISIBLE \
							or int(world.call("ground_item_count", cell, item)) <= 0:
						continue
					var to_pile: Dictionary = world.call("_plan_direct", from, cell, 1500)
					if not to_pile.get("ok", false):
						to_pile = world.call("_plan_adjacent", from, cell, 6, 1500)
					if not to_pile.get("ok", false):
						continue
					var to_store: Dictionary = world.call("_plan_direct", to_pile.get("goal", cell), interact, 1500)
					var accepted: Dictionary = colony.call("can_accept_storage", crate, item, 1)
					var occupied := false
					for other_node: Node in world.get_node("Colonists").get_children():
						if str(other_node.get("stable_id")) != id and other_node.get("work_source") == "auto" \
								and other_node.get("work_kind") == "pickup" and other_node.get("work_tile") == cell:
							occupied = true
					if to_store.get("ok", false) and accepted.get("ok", false) and not occupied:
						pick_tile = cell
						pick_actor = id
						break
				if pick_tile != BAD:
					break
			if pick_tile != BAD:
				break
		if pick_tile != BAD:
			break
		await frames(15)
	if not check(pick_tile != BAD, "visible natural surplus wood, empty-handed actor and actual reachable accepted storage"):
		return false
	world.call("set_simulation_paused", true)
	await click((hud.call("colonist_strip_button_rect", pick_actor) as Rect2).get_center())
	await center(pick_tile)
	var snap: Dictionary = world.call("world_hit_at_screen", point(pick_tile))
	await click(point(pick_tile), MOUSE_BUTTON_RIGHT)
	var actions: Array = hud.call("context_menu_actions")
	var row := action_row("priority_wood_haul")
	if not check(snap.get("kind") == "item" and hud.call("context_menu_open")
			and action_row("pickup") >= 0 and row >= 0, "real ground menu retains Pick up and offers priority wood haul"):
		print("UF_PRIORITY_WOOD_MENU ", actions)
		return false
	var named: Dictionary = actions[row]
	var context: Dictionary = world.get("_context_target")
	var named_order: Dictionary = context.get("offered_priority_wood_haul", {})
	if not check(named.get("label") == "Prioritize hauling to wood storage" and named_order.get("storage") == crate,
			"action selects the actual completed, eligible, reachable small warehouse"):
		return false
	var agent: Node = null
	for node: Node in world.get_node("Colonists").get_children():
		if str(node.get("stable_id")) == pick_actor:
			agent = node
	if agent == null:
		return false
	var before_ground: int = world.call("ground_item_count", pick_tile, item)
	var before_storage: int = colony.call("storage_total", crate, item)
	world.call("debug_split_profiles")
	var identity: String = world.call("work_profile_of", pick_actor)
	var priority: int = world.call("get_work_priority", pick_actor, "hauling")
	var before_move: Vector2i = agent.get("path_goal_tile")
	var backup_actor := str((world.call("colonist_ids") as Array).filter(func(id): return id != pick_actor)[0])
	world.call("select_colonist", (world.call("colonist_ids") as Array).find(backup_actor))
	await click((hud.call("context_menu_row_rect", row) as Rect2).get_center())
	if not check(str(world.call("toast_text")).contains("Priority wood haul changed")
			and (world.get("_manual_priority_wood_hauls") as Dictionary).is_empty()
			and agent.get("path_goal_tile") == before_move, "stale actual menu after changing person is safely refused"):
		return false
	# Target access and work policy are unchanged; re-open the natural pile
	# under the correct actor and use the same button once.
	await click((hud.call("colonist_strip_button_rect", pick_actor) as Rect2).get_center())
	await center(pick_tile)
	await click(point(pick_tile), MOUSE_BUTTON_RIGHT)
	row = action_row("priority_wood_haul")
	if row < 0:
		return false
	var current_offer: Dictionary = world.get("_context_target")
	var offered: Dictionary = current_offer.get("offered_priority_wood_haul", {})
	await click((hud.call("context_menu_row_rect", row) as Rect2).get_center())
	var key_name := "pickup:%d,%d" % [pick_tile.x, pick_tile.y]
	if not check((world.call("work_claims") as Dictionary).get(key_name) == pick_actor
			and agent.get("work_kind") == "pickup" and agent.get("work_source") == "manual",
			"button immediately assigns the selected actor on the ordinary pickup reservation"):
		return false
	var own_conflict := false
	for offer: Dictionary in world.call("_haul_candidates", world.call("colonist_ids")):
		if offer.get("work_kind") == "pickup" and offer.get("tile") == pick_tile and offer.get("item") == item:
			own_conflict = true
	if not check(not own_conflict, "ordinary haul candidates do not take the precise manual wood source"):
		return false
	# Test isolation only: freeze unrelated automatic warehouse receipts after
	# the normal build. The manual trip must ignore a worker's hauling level.
	world.call("set_work_priority", backup_actor, "hauling", 0)
	world.call("set_simulation_paused", false)
	var carrying_to_store := func() -> bool:
		return int((colony.call("cargo_of", pick_actor) as Dictionary).get("count", 0)) == int(offered.count) \
			and agent.get("work_kind") == "haul" and agent.get("work_building_id") == crate
	var walked_with_load := await wait_for(carrying_to_store, 18)
	if not check(walked_with_load and int(world.call("ground_item_count", pick_tile, item)) == before_ground - int(offered.count),
			"same actor genuinely removed exactly the stated raw wood and is walking to the selected warehouse"):
		return false
	var trip_done := func() -> bool:
		return not (world.get("_manual_priority_wood_hauls") as Dictionary).has(pick_actor) \
			and (colony.call("cargo_of", pick_actor) as Dictionary).is_empty()
	if not check(await wait_for(trip_done, 22),
			"one click completed both legs without leaving cargo on the actor"):
		return false
	if not check(int(colony.call("storage_total", crate, item)) == before_storage + int(offered.count)
			and int(world.call("ground_item_count", pick_tile, item)) == before_ground - int(offered.count)
			and not (world.call("work_claims") as Dictionary).has(key_name),
			"warehouse delta equals source delta; order and claim finish without extra wood"):
		return false
	return check(world.call("work_profile_of", pick_actor) == identity
		and world.call("get_work_priority", pick_actor, "hauling") == priority,
		"original work identity and hauling priority were not edited by the one-time action")

## Controlled negative cases only: produce two precise fixture piles and
## manipulate capacity/removal after actual HUD clicks. The other mode keeps
## the positive colony entirely free of placed fixtures or injected wood.
func boundaries() -> bool:
	if change_scene_to_file("res://scenes/menus/main_menu/main_menu.tscn") != OK:
		return false
	await frames(24)
	if not await menu_button("ColoniesButton"):
		return false
	await frames(8)
	if not await menu_button("CreateColony"):
		return false
	if not await wait_for(func(): return current_scene != null and current_scene.has_method("session_slot"), 20):
		return false
	world = current_scene
	hud = world.get_node("HUD")
	await frames(28)
	world.call("set_simulation_paused", true)
	if hud.call("guide_visible"):
		await key(KEY_ENTER)
	var colony: Object = world.call("colony_object")
	var actors: Node = world.get_node("Colonists")
	var a: Node = actors.get_child(0)
	var b: Node = actors.get_child(1)
	var aid := str(a.get("stable_id"))
	var bid := str(b.get("stable_id"))
	world.call("debug_split_profiles")
	for id in [aid, bid]:
		for kind: String in preload("res://scripts/world/work_settings.gd").KNOWN_JOBS:
			world.call("set_work_priority", id, kind, 0)
	var at: Vector2i = a.call("world_tile")
	var crate := ""
	var origin := BAD
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var cell := at + Vector2i(dx, dy)
			if at.distance_to(cell) < 3.0 or at.distance_to(cell) > 5.0 \
					or world.call("tile_state", cell) != Memory.VISIBLE \
					or not world.call("is_tile_walkable", cell + Vector2i.DOWN):
				continue
			var created: Dictionary = world.call("place_building", "wood_storage", cell)
			if bool(created.get("ok", false)):
				origin = cell
				crate = str(created.get("id", ""))
				break
		if not crate.is_empty():
			break
	if not check(not crate.is_empty() and world.call("is_building_complete", crate),
			"controlled test has one completed small warehouse"):
		return false
	var pile_list: Array[Vector2i] = []
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var cell := at + Vector2i(dx, dy)
			if at.distance_to(cell) < 2.0 or at.distance_to(cell) > 5.0 \
					or cell == origin + Vector2i.DOWN or not world.call("is_tile_walkable", cell) \
					or world.call("tile_state", cell) != Memory.VISIBLE \
					or not world.call("_plan_direct", at, cell, 1024).get("ok", false):
				continue
			if bool(world.call("debug_add_ground_items", cell, "wood.log", 4).get("ok", false)):
				pile_list.append(cell)
			if pile_list.size() == 2:
				break
		if pile_list.size() == 2:
			break
	if not check(pile_list.size() == 2, "two controlled reachable physical stacks"):
		return false
	var source := BAD
	for candidate: Dictionary in world.call("_haul_candidates", world.call("colonist_ids")):
		if candidate.get("work_kind") == "pickup" and candidate.get("tile") in pile_list:
			source = candidate.tile
			break
	if not check(source != BAD, "automatic storage chooser originally wants a real fixture pile"):
		return false
	var other: Vector2i = pile_list[1] if pile_list[0] == source else pile_list[0]
	await click((hud.call("colonist_strip_button_rect", aid) as Rect2).get_center())
	if not await start_fixture_haul(source):
		return false
	var seen_other := false
	var seen_source := false
	for candidate: Dictionary in world.call("_haul_candidates", world.call("colonist_ids")):
		if candidate.get("work_kind") == "pickup" and candidate.get("item") == "wood.log":
			seen_other = seen_other or candidate.get("tile") == other
			seen_source = seen_source or candidate.get("tile") == source
	if not check(seen_other and not seen_source, "only the player-claimed physical stack is excluded from real automatic candidates"):
		return false
	world.call("set_work_priority", bid, "hauling", 1)
	world.call("set_simulation_paused", false)
	var other_dispatched := func() -> bool:
		return b.get("work_source") == "auto" and b.get("work_kind") == "pickup" and b.get("work_tile") == other
	if not check(await wait_for(other_dispatched, 8), "another worker really receives the unrelated stack automatically"):
		return false
	world.call("set_work_priority", bid, "hauling", 0)
	var carries := func() -> bool:
		return a.get("work_kind") == "haul" and not (colony.call("cargo_of", aid) as Dictionary).is_empty()
	if not check(await wait_for(carries, 11), "first real manual trip reached carried leg"):
		return false
	world.call("set_simulation_paused", true)
	var kept: Dictionary = colony.call("cargo_of", aid)
	var capacity: int = colony.call("storage_remaining", crate)
	colony.call("add_storage", crate, "wood.log", capacity)
	world.call("set_simulation_paused", false)
	var no_claim := func() -> bool: return not (world.get("_manual_priority_wood_hauls") as Dictionary).has(aid)
	if not check(await wait_for(no_claim, 13) and (colony.call("cargo_of", aid) as Dictionary) == kept
			and int(world.call("ground_item_count", source, "wood.log")) == 0
			and int(colony.call("storage_remaining", crate)) == 0,
			"warehouse filled in flight: no duplicate source or stored wood; exact existing cargo kept and reservation released"):
		return false
	world.call("set_simulation_paused", true)
	if not check(bool(world.call("drop_cargo_for", aid, source, true).get("ok", false)),
			"controlled reset drops the retained stack through the existing atomic ledger"):
		return false
	await center(source)
	await click(point(source), MOUSE_BUTTON_RIGHT)
	check(action_row("priority_wood_haul") < 0 and action_row("pickup") >= 0,
		"known full destination does not offer priority hauling, ordinary pickup still available")
	await key(KEY_ESCAPE)
	colony.call("remove_storage", crate, "wood.log", colony.call("storage_total", crate, "wood.log"))
	if not await start_fixture_haul(source):
		return false
	world.call("set_simulation_paused", false)
	if not check(await wait_for(carries, 11), "second real manual trip reached carried leg"):
		return false
	world.call("set_simulation_paused", true)
	var before_demolition: Dictionary = colony.call("cargo_of", aid)
	await center(origin)
	await click(point(origin), MOUSE_BUTTON_RIGHT)
	var demolish := action_row("demolish")
	if demolish >= 0:
		await click((hud.call("context_menu_row_rect", demolish) as Rect2).get_center())
	if not check(demolish >= 0 and (colony.call("get_building", crate) as Dictionary).is_empty()
			and no_claim.call() and (colony.call("cargo_of", aid) as Dictionary) == before_demolition
			and int(world.call("ground_item_count", source, "wood.log")) == 0,
			"demolishing the actual empty warehouse en route immediately preserves cargo and releases the source reservation"):
		return false
	if not bool(world.call("drop_cargo_for", aid, source, true).get("ok", false)):
		return false
	var rebuilt: Dictionary = world.call("place_building", "wood_storage", origin)
	if not bool(rebuilt.get("ok", false)):
		return false
	var door := origin + Vector2i.DOWN
	var blocked := 0
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			if dx == 0 and dy == 0:
				continue
			var cell := door + Vector2i(dx, dy)
			if cell == source or cell == a.call("world_tile"):
				continue
			if world.call("is_tile_walkable", cell):
				world.call("place_building", "wood_wall", cell)
			if not world.call("is_tile_walkable", cell):
				blocked += 1
	await center(source)
	await click(point(source), MOUSE_BUTTON_RIGHT)
	return check(blocked == 8 and not world.call("_plan_direct", source, door, 1500).get("ok", false)
		and action_row("priority_wood_haul") < 0 and action_row("pickup") >= 0 and no_claim.call(),
		"actual walled-off route offers no transfer and does not create a claim")

func start_fixture_haul(source: Vector2i) -> bool:
	await center(source)
	await click(point(source), MOUSE_BUTTON_RIGHT)
	var row := action_row("priority_wood_haul")
	if row >= 0:
		await click((hud.call("context_menu_row_rect", row) as Rect2).get_center())
	return check(row >= 0, "real item menu launches the controlled priority-haul case")

func action_row(id: String) -> int:
	var rows: Array = hud.call("context_menu_actions")
	for i in rows.size():
		if rows[i].get("id") == id:
			return i
	return -1


func place(type_id: String, tile: Vector2i) -> String:
	await key(KEY_B)
	var idx := await UI.find_row(world, type_id, key)
	if not check(idx >= 0, "architect row " + type_id):
		return ""
	await UI.choose(world, idx, key)
	await center(tile)
	var previous := str(world.call("architect_status").get("last_placed_id", ""))
	var preview: Dictionary = world.call("blueprint_preview_at", tile)
	if not check(bool(preview.get("valid", false)), "actual preview " + str(preview)):
		return ""
	var from := point(tile)
	var desired := Vector2(650,280)
	world.debug_move_camera(Memory.tile_center_world(tile) + root.get_canvas_transform().affine_inverse().basis_xform(from - desired))
	await frames(5)
	await click(point(tile))
	var id := str(world.call("architect_status").get("last_placed_id", ""))
	var record: Dictionary = world.call("building_record", id)
	await key(KEY_B)
	if not check(not id.is_empty() and id != previous and record.get("type") == type_id and record.get("x") == tile.x and record.get("y") == tile.y, "placed " + type_id + " " + str(record)):
		return ""
	return id

func point(t: Vector2i) -> Vector2:
	return root.get_canvas_transform()*Memory.tile_center_world(t)

func center(t: Vector2i) -> void:
	world.call("debug_move_camera", Memory.tile_center_world(t))
	await frames(4)

func click(p: Vector2, b: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var m := InputEventMouseMotion.new()
	m.position = p
	m.global_position = p
	root.push_input(m, true)
	await process_frame
	for pressed in [true,false]:
		var e := InputEventMouseButton.new()
		e.position = p
		e.global_position = p
		e.button_index = b
		e.pressed = pressed
		if pressed:
			e.button_mask = MOUSE_BUTTON_MASK_LEFT if b == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		root.push_input(e,true)
		await process_frame

func key(code: int) -> void:
	for pressed in [true,false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = pressed
		Input.parse_input_event(e)
		await process_frame

func frames(n: int) -> void:
	for i in n:
		await process_frame

func wait_for(f: Callable, secs: int) -> bool:
	var deadline := Time.get_ticks_msec()+secs*1000
	while Time.get_ticks_msec() < deadline:
		if f.call():
			return true
		await process_frame
	return false

func check(ok: bool, s: String) -> bool:
	checks += 1
	print("[WOOD_DEFAULT_PASS] " if ok else "[WOOD_DEFAULT_FAIL] ", s)
	return ok
