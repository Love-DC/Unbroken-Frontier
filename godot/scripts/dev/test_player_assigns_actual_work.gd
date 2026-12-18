extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
const Types := preload("res://scripts/world/building_types.gd")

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

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("GROUP_INPUT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_PLAYER_ASSIGNMENT_PRIORITIES passed=%d total=%d" % [passed, total])
	quit(0 if total == 7 and passed == total else 1)

func visible_button(name: String) -> Button:
	var b := hud.find_child(name, true, false) as Button
	return b if b != null and b.is_visible_in_tree() and not b.disabled else null

func click_named(name: String) -> bool:
	var b := visible_button(name)
	if b == null:
		return false
	await click(b.get_global_rect().get_center())
	return true

func active_buttons(node: Node) -> int:
	var count := 1 if node is BaseButton and node.is_visible_in_tree() and not node.disabled else 0
	for child in node.get_children():
		count += active_buttons(child)
	return count

func screen(w: Vector2) -> Vector2:
	return root.get_canvas_transform() * w

func two_clicks(at: Vector2) -> void:
	await click(at)
	var e := InputEventMouseButton.new()
	e.position = at
	e.global_position = at
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	e.double_click = true
	root.push_input(e, true)
	await process_frame
	await button(at, MOUSE_BUTTON_LEFT, false)

func card_for(id: String) -> Button:
	var strip := hud.find_child("ColonistStripPanel", true, false)
	for node: Node in strip.find_child("Rows", true, false).get_children():
		if node is Button and node.get_meta("colonist_id", "") == id and node.visible:
			return node
	return null

func focus_stage(at: Vector2i) -> void:
	game.call("debug_move_camera", World.tile_center_world(at))
	await frames(6)

func try_world_move(actor: Node2D, goal: Vector2i) -> bool:
	await focus_stage(goal)
	var wp := screen(World.tile_center_world(goal))
	var hit: Dictionary = game.call("world_hit_at_screen", wp)
	if hit.get("kind") != "tile" or not bool(hit.get("visible", false)) or not bool(hit.get("walkable", false)):
		return false
	await click(wp, MOUSE_BUTTON_RIGHT)
	if actor.get("path_goal_tile") != goal:
		return false
	for frame in 150:
		if actor.call("world_tile") == goal:
			return true
		await process_frame
	return false

func pick_build_row(type_id: String) -> bool:
	var row := visible_button("Building_" + type_id)
	var scroll := hud.get("_architect_scroll") as ScrollContainer
	if row == null or scroll == null:
		return false
	for i in 16:
		var rect := scroll.get_global_rect()
		var center := row.get_global_rect().get_center()
		if rect.has_point(center):
			await click(center)
			return str((game.call("architect_status") as Dictionary).get("type_id", "")) == type_id
		await click(rect.get_center(), MOUSE_BUTTON_WHEEL_DOWN if center.y >= rect.end.y else MOUSE_BUTTON_WHEEL_UP)
	return false

func choose_blueprint(type_id: String, category: String) -> bool:
	if not await click_named("BuildButton"):
		return false
	if not await click_named("Category_" + category):
		return false
	return await pick_build_row(type_id)

func back_out_architect(w: Vector2) -> void:
	for i in 3:
		if not bool((game.call("architect_status") as Dictionary).get("active", false)):
			break
		await click(w, MOUSE_BUTTON_RIGHT)

func legal_site(colony: Object, actor: Node2D, type_id: String) -> Vector2i:
	var here: Vector2i = actor.call("world_tile")
	for dist in range(2, 6):
		for dy in range(-dist, dist + 1):
			for dx in range(-dist, dist + 1):
				if maxi(absi(dx), absi(dy)) != dist:
					continue
				var at := here + Vector2i(dx, dy)
				if game.call("tile_state", at) == World.VISIBLE and bool(colony.call("can_place", type_id, at).get("ok", false)):
					return at
	return Vector2i(32767, 32767)

func priority_pair(job: String, ids: Array) -> Array:
	return [game.call("work_priority_of", str(ids[0]), job), game.call("work_priority_of", str(ids[1]), job)]

func ordinary_chop(actor: Node) -> bool:
	return str(actor.get("work_kind")) == "chop" and str(actor.get("work_source")) == "auto"

func observe_chop(actor: Node, limit: int) -> bool:
	for frame in limit:
		if ordinary_chop(actor):
			return true
		await process_frame
	return false

func run() -> void:
	if not exact_native_window("uf-work-mouse") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(20)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not check(await menu_button("CreateColony"), "official menu fresh colony with original identities"):
		finish()
		return
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	TranslationServer.set_locale("en")
	await frames(55)
	if bool(hud.call("guide_visible")):
		if not await click_named("GuideStartButton"):
			finish()
			return
	var actors := game.get_node("Colonists")
	var a: Node2D = actors.get_child(0)
	var b: Node2D = actors.get_child(1)
	var ids: Array = game.call("colonist_ids")
	var settings: Object = game.call("work_settings_object")
	var original_a := str(settings.call("profile_of", str(ids[0])))
	var original_b := str(settings.call("profile_of", str(ids[1])))

	if not bool(game.call("is_simulation_paused")):
		await click_named("PauseButton")
	if not check(bool(game.call("is_simulation_paused")) and await click_named("ColonistsWorkButton") and hud.call("roster_visible"), "mouse opens Work roster"):
		finish()
		return
	var row: Rect2 = hud.call("roster_row_rect", 0)
	await click(row.get_center())
	if not check(hud.call("roster_selection") == [str(ids[0])] and await click_named("WorkPersonalCopy")
			and str(settings.call("profile_of", str(ids[0]))) != original_a
			and str(settings.call("profile_of", str(ids[1]))) == original_b, "player selects A and explicitly gives only A a personal work profile"):
		finish()
		return
	const JOB := "chopping"
	var before_b := int(priority_pair(JOB, ids)[1])
	for i in 20:
		if str(hud.call("marked_job")) == JOB or not await click_named("WorkPriorityJob"):
			break
	if not check(str(hud.call("marked_job")) == JOB and await click_named("WorkPriority0")
			and priority_pair(JOB, ids) == [0, before_b], "actual mouse changes only A's ordinary chopping policy"):
		finish()
		return
	await click_named("ColonistsWorkButton")
	var card := card_for(str(ids[0]))
	if card != null:
		await click(card.get_global_rect().get_center())
	if not check(not hud.call("roster_visible") and game.call("selected_colonist_ids") == [str(ids[0])], "mouse explicitly world-selects only A"):
		finish()
		return
	var chosen := Vector2i(32767, 32767)
	var here: Vector2i = a.call("world_tile")
	var inspected := 0
	for tile: Vector2i in game.call("debug_active_tree_tiles"):
		if game.call("tile_state", tile) != World.VISIBLE or here.distance_squared_to(tile) > 81:
			continue
		inspected += 1
		if inspected > 32:
			break
		await chop_menu(tile)
		var action := menu_action("chop_tree")
		if action != null and ground_wood(tile) == 0:
			chosen = tile
			await click(action.get_global_rect().get_center())
			break
		if bool(hud.call("context_menu_open")):
			await key(KEY_ESCAPE)
	var key_name := "chop:%d,%d" % [chosen.x, chosen.y]
	if not check(chosen.x != 32767 and str((game.call("work_claims") as Dictionary).get(key_name, "")) == str(ids[0])
			and str(a.get("work_source")) == "manual" and str(b.get("work_source")) != "manual", "right click creates an actual one-time order to A even with automatic chopping off"):
		finish()
		return
	await click_named("Speed3Button")
	if bool(game.call("is_simulation_paused")):
		await click_named("PauseButton")
	for i in 500:
		if ground_wood(chosen) > 0:
			break
		await process_frame
	check(ground_wood(chosen) > 0, "same one-time order generated natural wood")
	finish()

func point(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world

func menu_action(id: String) -> Button:
	var item := hud.find_child("Action_" + id, true, false) as Button
	return item if item != null and item.is_visible_in_tree() else null

func reselect(actor: Node2D) -> void:
	game.call("debug_move_camera", actor.global_position)
	await frames(5)
	await click(point(actor.global_position))

func chop_menu(at: Vector2i) -> void:
	game.call("debug_move_camera", World.tile_center_world(at))
	await frames(5)
	await click(point(World.tile_center_world(at)), MOUSE_BUTTON_RIGHT)

func ground_wood(tile: Vector2i) -> int:
	var result: Dictionary = game.call("ground_items_at", tile)
	var qty := 0
	for stack: Dictionary in result.get("items", []):
		if str(stack.get("item_type_id", "")) == "wood.log":
			qty += int(stack.get("count", 0))
	return qty

func run() -> void:
	blocked_route_probe = "--blocked-route" in OS.get_cmdline_user_args()
	dispatch_rules_probe = "--dispatch-rules" in OS.get_cmdline_user_args()
	capacity_race_probe = "--capacity-race" in OS.get_cmdline_user_args()
	priority_probe = "--priority" in OS.get_cmdline_user_args()
	priority_edges_probe = "--priority-edges" in OS.get_cmdline_user_args()
	read_only = blocked_route_probe or dispatch_rules_probe or capacity_race_probe or "--read" in OS.get_cmdline_user_args()
	delivery_only = "--delivery-only" in OS.get_cmdline_user_args()
	if delivery_only and (not priority_probe or read_only or priority_edges_probe):
		quit(2)
		return
	if not exact_native_window("uf-stockpile-zone") \
			or DirAccess.dir_exists_absolute("user://saves") != read_only:
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(20)
	if read_only:
		if not await menu_button("NewGameButton"):
			finish()
			return
		await frames(8)
		if not check(await menu_button("Load_colony_1"), "formal Continue picker restores the recorded new colony"):
			finish()
			return
	else:
		if not await menu_button("ColoniesButton"):
			finish()
			return
		await frames(8)
		if not check(await menu_button("CreateColony"), "new colony from the formal menu"):
			finish()
			return
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	TranslationServer.set_locale("en")
	game.call("set_simulation_paused", true)
	await frames(115)
	if bool(hud.call("guide_visible")):
		var start := hud.find_child("GuideStartButton", true, false) as Button
		if not check(start != null and start.is_visible_in_tree(), "real start playing button"):
			finish()
			return
		await click(start.get_global_rect().get_center())
		await frames(5)
		if bool(hud.call("guide_visible")):
			finish()
			return
	var settings: Object = game.get("work_settings")
	var colony: Object = game.call("colony_object")
	if read_only:
		var f := FileAccess.open("user://stockpile-test-witness.json", FileAccess.READ)
		var witness: Dictionary = JSON.parse_string(f.get_as_text()) if f != null else {}
		var tile := Vector2i(int(witness.get("x", 0)), int(witness.get("y", 0)))
		var count := int(witness.get("count", 0))
		var berry := Vector2i(int(witness.get("bx", 0)), int(witness.get("by", 0)))
		var dish := Vector2i(int(witness.get("dx", 0)), int(witness.get("dy", 0)))
		var stove := str(witness.get("stove", ""))
		check(settings.stockpile_tiles.size() == 2 and settings.stockpile_tiles.has(tile)
			and settings.stockpile_tiles.has(berry), "both originally designated stockpiles restored")
		check(ground_wood(tile) == count and ground_amount(berry, "food.berry") == int(witness.get("remaining", -1)), "exact remaining natural stocks restored")
		check(not stove.is_empty() and bool(game.call("is_building_complete", stove))
			and (colony.call("storage_ids") as Array).is_empty(), "same finished stove restored without a warehouse")
		check(ground_amount(dish, "food.meal") == 1, "the same single cooked meal is still at the stove output")
		finish()
		return
	check(settings.stockpile_tiles.is_empty(), "new colony starts without zones")
	var actors: Node = game.get_node("Colonists")
	var a: Node2D = actors.get_child(0)
	var b: Node2D = actors.get_child(1)
	var a_id := str(a.get("stable_id"))
	var b_id := str(b.get("stable_id"))
	var jobs: Array = preload("res://scripts/world/work_settings.gd").KNOWN_JOBS
	for id in [a_id, b_id]:
		for job in jobs:
			game.call("set_work_priority", id, str(job), 0)
	var tree := Vector2i(32767, 32767)
	# Choose a real naturally generated, painted and reachable mature tree. This
	# only reads live world state; neither wood nor trees are inserted by the test.
	for scout_turn in 5:
		var natural: Array = game.call("debug_active_tree_tiles")
		var nearest := Vector2i(32767, 32767)
		var nearest_dist := INF
		var here: Vector2i = a.call("world_tile")
		for tile: Vector2i in natural:
			var dist := Vector2(here).distance_to(Vector2(tile))
			if dist < nearest_dist:
				nearest = tile
				nearest_dist = dist
			if game.call("tile_state", tile) != World.VISIBLE or dist > 9.0:
				continue
			var p: Dictionary = game.call("_plan_adjacent", here, tile, 6, 2000)
			var p2: Dictionary = game.call("_plan_adjacent", b.call("world_tile"), tile, 6, 2000)
			if not bool(p.get("ok", false)) or not bool(p2.get("ok", false)):
				continue
			game.call("debug_move_camera", World.tile_center_world(tile))
			await frames(5)
			var hit: Dictionary = game.call("world_hit_at_screen", point(World.tile_center_world(tile)))
			if hit.get("kind") == "tree":
				tree = tile
				break
		if tree.x != 32767 or nearest.x == 32767:
			break
		# Keep using the ordinary player move entry to scout visible ground
		# in the direction of the nearest natural stand.
		game.call("debug_move_camera", a.global_position)
		await frames(3)
		var scout := here
		var best := nearest_dist
		for dx in range(-5, 6):
			for dy in range(-5, 6):
				var cell := here + Vector2i(dx, dy)
				var dist := Vector2(cell).distance_to(Vector2(nearest))
				var wp := point(World.tile_center_world(cell))
				if dist >= best or not Rect2(130, 90, 640, 405).has_point(wp):
					continue
				var hit: Dictionary = game.call("world_hit_at_screen", wp)
				if hit.get("kind") != "tile" or not bool(hit.get("visible", false)) or not bool(hit.get("walkable", false)):
					continue
				var route: Dictionary = game.call("_plan_direct", here, cell, 2000)
				if bool(route.get("ok", false)):
					best = dist
					scout = cell
		if scout == here:
			break
		await reselect(a)
		await click(point(World.tile_center_world(scout)), MOUSE_BUTTON_RIGHT)
		game.call("set_simulation_paused", false)
		for tick in 260:
			if a.call("world_tile") == scout and not bool(a.get("has_move_target")):
				break
			await process_frame
		game.call("set_simulation_paused", true)
		await frames(8)
		print("UF_TREE_SCOUT step=%d moved=%d" % [scout_turn + 1, int(a.call("world_tile") != here)])
	if not check(tree.x != 32767, "naturally visible mature tree is mouse-hittable and reachable"):
		finish()
		return
	await reselect(a)
	await chop_menu(tree)
	var chop := menu_action("chop_tree")
	if chop == null:
		finish()
		return
	var before := ground_wood(tree)
	await click(chop.get_global_rect().get_center())
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	for _i in 380:
		if ground_wood(tree) > before:
			break
		await process_frame
	var amount := ground_wood(tree)
	game.call("set_simulation_paused", true)
	if not check(amount > 0, "ordinary RMB tree order produced real natural logs"):
		finish()
		return
	game.call("debug_move_camera", a.global_position)
	await frames(8)
	var here: Vector2i = a.call("world_tile")
	var sentinel := Vector2i(32767, 32767)
	var zone := sentinel
	for dx in range(3, 9):
		for dy in range(-3, 7):
			var cell := here + Vector2i(dx, dy)
			var wp := point(World.tile_center_world(cell))
			if cell.distance_squared_to(tree) < 9 or not Rect2(520, 260, 205, 190).has_point(wp):
				continue
			if bool(game.call("_stockpile_ground", cell)) and ground_wood(cell) == 0 \
					and bool((game.call("_plan_direct", tree, cell, 2000) as Dictionary).get("ok", false)):
				await motion(wp, wp)
				if bool(game.call("_world_pointer_blocks_selection", wp)):
					continue
				zone = cell
				break
		if zone != sentinel:
			break
	if zone == sentinel:
		finish()
		return
	if not check(await choose_tool("MarkStockpile"), "Architect > Zones > Stockpile zone"):
		finish()
		return
	await click(point(World.tile_center_world(zone)), MOUSE_BUTTON_RIGHT)
	check(settings.stockpile_tiles.is_empty(), "right click cancels without marking or moving wood")
	if not await choose_tool("MarkStockpile"):
		finish()
		return
	await drag_tile(zone)
	if not check(settings.stockpile_tiles.has(zone), "visible, reachable ground marked by mouse"):
		finish()
		return
	if not await choose_tool("ClearStockpile"):
		finish()
		return
	await drag_tile(zone)
	check(settings.stockpile_tiles.is_empty() and ground_wood(tree) == amount, "clear acts only on designation")
	if not await choose_tool("MarkStockpile"):
		finish()
		return
	await drag_tile(zone)
	var hidden := here + Vector2i(80, 80)
	check(game.call("mark_stockpile_rect", hidden, hidden, false) == 0
		and not settings.stockpile_tiles.has(hidden), "unseen ground refuses designation")
	if priority_edges_probe:
		await test_priority_edges(a, a_id, colony, settings, tree, zone, amount)
		finish()
		return
	var priority_cargo := ""
	if priority_probe:
		await reselect(a)
		await chop_menu(tree)
		var order := menu_action("priority_wood_haul")
		if not check(order != null and order.text == "Prioritize hauling to stockpile zone",
				"the real ground menu offers priority hauling to the marked zone without a warehouse"):
			finish()
			return
		var row := order.get_global_rect().get_center()
		await click(row)
		var key_name := "pickup:%d,%d" % [tree.x, tree.y]
		if not check(str((game.call("work_claims") as Dictionary).get(key_name, "")) == a_id,
				"one ordinary mouse click reserves the original natural pile for the selected resident"):
			finish()
			return
	else:
		for id in [a_id, b_id]:
			game.call("set_work_priority", id, "hauling", 1)
	game.call("set_simulation_paused", false)
	for _i in 570:
		if priority_probe:
			var cargo: Dictionary = colony.call("cargo_of", a_id)
			if not cargo.is_empty() and int(cargo.get("count", 0)) == amount and ground_wood(tree) == 0:
				priority_cargo = str(cargo.get("cargo_id", ""))
		if ground_wood(zone) == amount:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not check(ground_wood(zone) == amount and ground_wood(tree) == 0
			and int(colony.call("cargo_total", "wood.log")) == 0
			and (colony.call("storage_ids") as Array).is_empty(), "walk conserved logs into the zone with no warehouse"):
		print("STOCKPILE_DIAG SOURCE=", ground_wood(tree), " ZONE=", ground_wood(zone), " CARGO=", colony.call("cargo_total", "wood.log"),
			" NOTES=", game.call("work_note_history"))
		finish()
		return
	if priority_probe:
		var same_actor: bool = not priority_cargo.is_empty() and (colony.call("cargo_of", b_id) as Dictionary).is_empty()
		check(same_actor, "the selected resident held the exact natural load between legs")
		check((game.get("_manual_priority_wood_hauls") as Dictionary).is_empty()
			and not (game.call("work_claims") as Dictionary).has("pickup:%d,%d" % [tree.x, tree.y]),
			"priority job ended and released the source without automatic hauling enabled")
	var result := await natural_stove(colony, settings, a, [a_id, b_id], zone)
	if delivery_only or result.is_empty():
		finish()
		return
	await key(KEY_F5)
	await frames(20)
	result.merge({"x": zone.x, "y": zone.y, "count": ground_wood(zone)})
	var witness := FileAccess.open("user://stockpile-test-witness.json", FileAccess.WRITE)
	if witness != null:
		witness.store_string(JSON.stringify(result))
		witness.close()
	check(witness != null and FileAccess.file_exists("user://saves/colony_1/world.json"), "normal F5 saves this same colony")
	finish()

## Deliberate negative fixtures; the ordinary --priority run never injects resources.
func test_priority_edges(actor: Node2D, id: String, colony: Object, settings: Object,
		source: Vector2i, zone: Vector2i, count: int) -> void:
	await reselect(actor)
	await chop_menu(source)
	var order := menu_action("priority_wood_haul")
	if not check(order != null, "visible non-full marked zone offers the real order before changing the target"):
		return
	var row := order.get_global_rect().get_center()
	var key_name := "pickup:%d,%d" % [source.x, source.y]
	game.call("mark_stockpile_rect", zone, zone, true)
	await click(row)
	if not check(ground_wood(source) == count and (colony.call("cargo_of", id) as Dictionary).is_empty()
			and not (game.call("work_claims") as Dictionary).has(key_name),
			"clicking a stale menu after erasing the mark leaves the source and claim untouched"):
		return
	game.call("mark_stockpile_rect", zone, zone, false)
	var max_stack := preload("res://scripts/world/item_types.gd").MAX_STACK_COUNT
	var filled: Dictionary = game.call("debug_add_ground_items", zone, "wood.log", max_stack)
	await chop_menu(source)
	if not check(filled.get("ok", false) and game.call("_stockpile_room", zone) == 0
			and menu_action("priority_wood_haul") == null and menu_action("pickup") != null,
			"full zone does not offer a priority move and ordinary Pickup remains"):
		return
	game.call("debug_remove_ground_items", zone, "wood.log", max_stack)
	game.call("mark_stockpile_rect", zone, zone, true)
	var hidden := source + Vector2i(12, 12)
	settings.stockpile_tiles[hidden] = true
	settings.refresh_stockpile_tile_order()
	await chop_menu(source)
	if not check(game.call("tile_state", hidden) != World.VISIBLE and menu_action("priority_wood_haul") == null,
			"a nearby remembered zone in fog is not offered"):
		return
	settings.stockpile_tiles.erase(hidden)
	settings.refresh_stockpile_tile_order()
	game.call("mark_stockpile_rect", zone, zone, false)
	await chop_menu(source)
	order = menu_action("priority_wood_haul")
	if order == null:
		return
	await click(order.get_global_rect().get_center())
	game.call("set_simulation_paused", false)
	var cargo: Dictionary = {}
	for i in 320:
		cargo = colony.call("cargo_of", id)
		if not cargo.is_empty():
			break
		await process_frame
	if not check(cargo.get("count") == count and ground_wood(source) == 0,
			"the selected colonist takes the exact original pile before the destination changes"):
		return
	game.call("mark_stockpile_rect", zone, zone, true)
	for i in 470:
		if not (game.get("_manual_priority_wood_hauls") as Dictionary).has(id):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var after: Dictionary = colony.call("cargo_of", id)
	check(ground_wood(zone) == 0 and after.get("count") == count
		and after.get("cargo_id") == cargo.get("cargo_id")
		and not (game.call("work_claims") as Dictionary).has(key_name),
		"erasing the zone in transit preserves the same carried wood and releases its claim")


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
