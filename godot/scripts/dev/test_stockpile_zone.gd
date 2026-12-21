extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const ArchitectInput := preload("res://scripts/dev/architect_input.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var read_only := false
var blocked_route_probe := false
var dispatch_rules_probe := false
var capacity_race_probe := false
var priority_probe := false
var priority_edges_probe := false
var farm_overlap_probe := false
var legal_drag_only := false
var building_overlap_probe := false
var occupied_rejection_probe := false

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
	print("STOCKPILE_ENTRY %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_STOCKPILE_ZONE passed=%d total=%d" % [passed, total])
	if legal_drag_only:
		quit(0 if passed == total and total == 6 else 1)
		return
	if occupied_rejection_probe:
		quit(0 if passed == total and total == 16 else 1)
		return
	quit(0 if passed == total and total == (9 if capacity_race_probe else (10 if blocked_route_probe or dispatch_rules_probe else (4 if read_only else (18 if priority_edges_probe else (15 if priority_probe else (17 if farm_overlap_probe or building_overlap_probe else 14)))))) else 1)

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
	legal_drag_only = OS.get_cmdline_user_args() == PackedStringArray(["--uf-stockpile-legal-drag"])
	blocked_route_probe = "--blocked-route" in OS.get_cmdline_user_args()
	dispatch_rules_probe = "--dispatch-rules" in OS.get_cmdline_user_args()
	capacity_race_probe = "--capacity-race" in OS.get_cmdline_user_args()
	priority_probe = "--priority" in OS.get_cmdline_user_args()
	priority_edges_probe = "--priority-edges" in OS.get_cmdline_user_args()
	farm_overlap_probe = "--farm-overlap" in OS.get_cmdline_user_args()
	occupied_rejection_probe = "--occupied-rejection" in OS.get_cmdline_user_args()
	building_overlap_probe = occupied_rejection_probe or "--building-overlap" in OS.get_cmdline_user_args()
	read_only = blocked_route_probe or dispatch_rules_probe or capacity_race_probe or "--read" in OS.get_cmdline_user_args()
	var native_ok := Guard.exact_native_window("uf-stockpile-zone") if legal_drag_only \
		else DisplayServer.get_name() == "X11" and Guard.exact_home("uf-stockpile-zone.") != ""
	if not native_ok \
			or DirAccess.dir_exists_absolute("user://saves") != read_only:
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30 if legal_drag_only else 20)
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
	hud.call("dismiss_guide")
	var settings: Object = game.get("work_settings")
	var colony: Object = game.call("colony_object")
	if legal_drag_only:
		await test_legal_drag_only(settings)
		finish()
		return
	if read_only:
		var f := FileAccess.open("user://stockpile-test-witness.json", FileAccess.READ)
		var witness: Dictionary = JSON.parse_string(f.get_as_text()) if f != null else {}
		var tile := Vector2i(int(witness.get("x", 0)), int(witness.get("y", 0)))
		var count := int(witness.get("count", 0))
		check(settings.stockpile_tiles.size() == 1 and settings.stockpile_tiles.has(tile), "same marked ground restored")
		check(count > 0 and ground_wood(tile) == count, "original natural logs restored at that same ground tile")
		check((colony.call("storage_ids") as Array).is_empty()
			and int(colony.call("cargo_total", "wood.log")) == 0, "logs not duplicated in structures or hands")
		if blocked_route_probe:
			await test_blocked_route(colony, settings, tile, count)
		if dispatch_rules_probe:
			await test_dispatch_rules(colony, settings, tile, count)
		if capacity_race_probe:
			await test_capacity_race(colony, tile, count)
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
			if farm_overlap_probe and not bool(game.call("_plantable_farm_tile", cell)):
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
	check(game.call("toast_text") == tr("Drag once to mark stockpile. Select the tool again for more. Right click to cancel."),
		"opening the tool explains that another designation requires reselecting")
	await click(point(World.tile_center_world(zone)), MOUSE_BUTTON_RIGHT)
	check(settings.stockpile_tiles.is_empty(), "right click cancels without marking or moving wood")
	if not await choose_tool("MarkStockpile"):
		finish()
		return
	await drag_tile(zone)
	if not check(settings.stockpile_tiles.has(zone), "visible, reachable ground marked by mouse"):
		finish()
		return
	check(game.call("toast_text") == tr("Stockpile tiles changed: %d") % 1, "successful marking keeps exact change count")
	if not await choose_tool("MarkStockpile"):
		finish()
		return
	await drag_tile(zone)
	check(settings.stockpile_tiles.size() == 1 and game.call("toast_text") == tr("This tile is already a stockpile. Choose Stockpile again and drag across unmarked ground."),
		"duplicate drag preserves markings and explains that the selected cell is already marked")
	if not await choose_tool("ClearStockpile"):
		finish()
		return
	await drag_tile(zone)
	check(settings.stockpile_tiles.is_empty() and ground_wood(tree) == amount, "clear acts only on designation")
	if not await choose_tool("ClearStockpile"):
		finish()
		return
	await drag_tile(zone)
	check(settings.stockpile_tiles.is_empty() and game.call("toast_text") == tr("No stockpile tiles cleared. Drag over an existing stockpile."),
		"empty erase explains to drag over already marked cells")
	if not await choose_tool("MarkStockpile"):
		finish()
		return
	await drag_tile(zone)
	var hidden := here + Vector2i(80, 80)
	check(game.call("mark_stockpile_rect", hidden, hidden, false) == 0
		and not settings.stockpile_tiles.has(hidden), "unseen ground refuses designation")
	if farm_overlap_probe:
		var overlay: Object = game.get("_berry_overlay")
		check(overlay != null and not bool(overlay.call("stockpile_paused_by_farm", zone))
			and int(game.call("_stockpile_room", zone)) > 0, "unobstructed designation uses the active visual and accepts logs")
		game.call("begin_farm_order", false)
		await drag_tile(zone)
		check(settings.stockpile_tiles.has(zone) and settings.farm_marks.has(zone)
			and bool(overlay.call("stockpile_paused_by_farm", zone)) and int(game.call("_stockpile_room", zone)) == 0,
			"farming via mouse drag retains the designation with an inactive visual and rejects intake")
		game.call("begin_farm_order", true)
		await drag_tile(zone)
		check(settings.stockpile_tiles.has(zone) and not settings.farm_marks.has(zone)
			and not bool(overlay.call("stockpile_paused_by_farm", zone)) and int(game.call("_stockpile_room", zone)) > 0,
			"clearing farming restores the active visual and intake without remarking storage")
	if building_overlap_probe:
		var overlay: Object = game.get("_berry_overlay")
		check(not bool(overlay.call("stockpile_paused_by_placement", zone))
			and int(game.call("_stockpile_room", zone)) > 0, "unoccupied mark draws as active and accepts logs")
		await key(KEY_B)
		var row := await ArchitectInput.find_row(game, "wood_wall", key)
		if row < 0:
			finish()
			return
		await ArchitectInput.choose(game, row, key)
		await click(point(World.tile_center_world(zone)))
		var placed: Dictionary = game.call("building_at", zone)
		check(not placed.is_empty() and settings.stockpile_tiles.has(zone)
			and bool(overlay.call("stockpile_paused_by_placement", zone)) and int(game.call("_stockpile_room", zone)) == 0,
			"a mouse-placed wall footprint retains a visibly paused mark and prevents intake")
		await key(KEY_B)
		if occupied_rejection_probe:
			if not await choose_tool("ClearStockpile"):
				finish()
				return
			await drag_tile(zone)
			var cleared: bool = not settings.stockpile_tiles.has(zone)
			if not await choose_tool("MarkStockpile"):
				finish()
				return
			await drag_tile(zone)
			check(cleared and settings.stockpile_tiles.is_empty()
				and game.call("building_at", zone) == placed and game.call("tile_state", zone) == World.VISIBLE
				and game.call("toast_text") == tr("A building or blueprint occupies this tile. Mark empty ground instead."),
				"visible unmarked wall blueprint gives the occupancy reason and leaves the designation empty")
			finish()
			return
		await chop_menu(zone)
		var cancel_action := menu_action("demolish")
		if cancel_action == null:
			finish()
			return
		await click(cancel_action.get_global_rect().get_center())
		check((game.call("building_at", zone) as Dictionary).is_empty() and settings.stockpile_tiles.has(zone)
			and not bool(overlay.call("stockpile_paused_by_placement", zone)) and int(game.call("_stockpile_room", zone)) > 0,
			"ordinary removal restores active draw state and intake without remarking")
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
	await key(KEY_F5)
	await frames(12)
	var witness := FileAccess.open("user://stockpile-test-witness.json", FileAccess.WRITE)
	if witness != null:
		witness.store_string(JSON.stringify({"x": zone.x, "y": zone.y, "count": amount}))
		witness.close()
	check(witness != null and DirAccess.dir_exists_absolute("user://saves"), "normal F5 wrote a slot for cold Continue")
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
	var full_log_note := "A nearby stockpile cell is full of logs. Make room or mark more open ground."
	if not check(filled.get("ok", false) and game.call("_stockpile_room", zone) == 0
			and menu_action("priority_wood_haul") == null and menu_action("pickup") != null
			and (hud.call("context_menu_notes") as Array).has(full_log_note),
			"full zone does not offer a priority move and ordinary Pickup remains"):
		return
	game.call("debug_remove_ground_items", zone, "wood.log", max_stack)
	game.call("mark_stockpile_rect", zone, zone, true)
	var hidden := source + Vector2i(12, 12)
	settings.stockpile_tiles[hidden] = true
	settings.refresh_stockpile_tile_order()
	await chop_menu(source)
	if not check(game.call("tile_state", hidden) != World.VISIBLE and menu_action("priority_wood_haul") == null
			and not (hud.call("context_menu_notes") as Array).has(full_log_note),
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


func choose_tool(name: String) -> bool:
	await key(KEY_B)
	var category: Button
	for i in 45:
		category = hud.find_child("Category_zones", true, false) as Button
		if category != null and category.is_visible_in_tree():
			break
		await process_frame
	if category == null or not category.is_visible_in_tree():
		print("STOCKPILE_ZONE tool category unavailable: ", game.call("architect_status"))
		return false
	await click(category.get_global_rect().get_center())
	var tool: Button
	for i in 45:
		tool = hud.find_child(name, true, false) as Button
		if tool != null and tool.is_visible_in_tree():
			break
		await process_frame
	if tool == null or not tool.is_visible_in_tree():
		print("STOCKPILE_ZONE tool unavailable: ", game.call("architect_status").get("category"), " rect=", category.get_global_rect())
		return false
	await click(tool.get_global_rect().get_center())
	var panel := hud.find_child("ArchitectPanel", true, false) as Control
	for i in 45:
		if panel != null and not panel.is_visible_in_tree():
			return true
		await process_frame
	return false

# Formal-menu-only regression for the actual valid-ground drag, independent of
# farming, buildings, bootstrap supplies, and the original report's reasons.
func legal_drag_cell(tile: Vector2i, settings: Object) -> bool:
	return bool(game.call("_stockpile_ground", tile)) and not settings.stockpile_tiles.has(tile) \
		and (game.call("ground_items_at", tile) as Dictionary).get("items", []).is_empty()


func test_legal_drag_only(settings: Object) -> void:
	var fog: Object = game.get("fog")
	var candidates: Array[Vector2i] = []
	for key in fog.state.visible_keys():
		var left := World.tile_from_key(key)
		var right := left + Vector2i.RIGHT
		if legal_drag_cell(left, settings) and legal_drag_cell(right, settings):
			if not candidates.has(left) and not candidates.has(right):
				candidates.append(left)
				candidates.append(right)
				if candidates.size() == 4:
					break
	if not check(candidates.size() == 4 and settings.stockpile_tiles.is_empty(),
			"fresh colony offers two disjoint visible, walkable, unmarked empty pairs"):
		return
	var overlay: Node = game.get("_berry_overlay")
	var a := candidates[0]
	var b := candidates[1]
	game.call("debug_move_camera", (World.tile_center_world(a) + World.tile_center_world(b)) * 0.5)
	await frames(8)
	var start := point(World.tile_center_world(a))
	var stop := point(World.tile_center_world(b))
	if not check(await choose_tool("MarkStockpile") and bool(overlay.get("active"))
			and bool(overlay.get("stockpiling")) and not bool(overlay.get("dragging"))
			and root.get_visible_rect().has_point(start) and root.get_visible_rect().has_point(stop)
			and World.world_pos_to_tile(game.call("screen_to_world", start)) == a
			and World.world_pos_to_tile(game.call("screen_to_world", stop)) == b,
			"real menu activates stockpile and both screen coordinates map back to confirmed world cells"):
		return
	await motion(start, start)
	var down := InputEventMouseButton.new()
	down.position = start
	down.global_position = start
	down.button_index = MOUSE_BUTTON_LEFT
	down.button_mask = MOUSE_BUTTON_MASK_LEFT
	down.pressed = true
	Input.parse_input_event(down)
	Input.flush_buffered_events()
	root.push_input(down, true)
	await frames(3)
	if not check(bool(overlay.get("dragging")) and overlay.get("origin") == a
			and settings.stockpile_tiles.is_empty(), "pointer press starts the world drag but commits nothing"):
		var abort := down.duplicate() as InputEventMouseButton
		abort.pressed = false
		abort.button_mask = 0
		Input.parse_input_event(abort)
		Input.flush_buffered_events()
		return
	await motion(stop, start, true)
	var up := down.duplicate() as InputEventMouseButton
	up.position = stop
	up.global_position = stop
	up.pressed = false
	up.button_mask = 0
	root.push_input(up, true)
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	await frames(3)
	if not check(not bool(overlay.get("active")) and not bool(overlay.get("dragging"))
			and overlay.get("cursor") == b and settings.stockpile_tiles.size() == 2
			and settings.stockpile_tiles.has(a) and settings.stockpile_tiles.has(b),
			"release on the adjacent world cell marks exactly two cells and closes one-shot mode"):
		return
	var c := candidates[2]
	var d := candidates[3]
	game.call("debug_move_camera", (World.tile_center_world(c) + World.tile_center_world(d)) * 0.5)
	await frames(8)
	if not await choose_tool("MarkStockpile"):
		return
	await drag_tile(c, d)
	check(settings.stockpile_tiles.size() == 4 and settings.stockpile_tiles.has(a)
		and settings.stockpile_tiles.has(b) and settings.stockpile_tiles.has(c) and settings.stockpile_tiles.has(d)
		and not bool(overlay.get("active")), "re-entering the same tool can mark a second legal pair")


func drag_tile(tile: Vector2i, other: Vector2i = Vector2i(32767, 32767)) -> void:
	var at := point(World.tile_center_world(tile))
	await motion(at, at)
	var down := InputEventMouseButton.new()
	down.position = at
	down.global_position = at
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.button_mask = MOUSE_BUTTON_MASK_LEFT
	Input.parse_input_event(down)
	Input.flush_buffered_events()
	root.push_input(down, true)
	await frames(3)
	var up := down.duplicate() as InputEventMouseButton
	if other != Vector2i(32767, 32767):
		var finish_at := point(World.tile_center_world(other))
		await motion(finish_at, at, true)
		up.position = finish_at
		up.global_position = finish_at
	up.pressed = false
	up.button_mask = 0
	root.push_input(up, true)
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	await frames(3)

## Optional controlled obstruction on a copy of the exact earlier cold save.
## The logs are natural. Only the enclosing test walls are fixture placements.
func test_blocked_route(colony: Object, settings: Object, source: Vector2i, amount: int) -> void:
	game.call("debug_move_camera", World.tile_center_world(source) - Vector2(130, 40))
	await frames(8)
	if not await choose_tool("ClearStockpile"):
		return
	await drag_tile(source)
	if not check(settings.stockpile_tiles.is_empty() and ground_wood(source) == amount,
			"clearing a stocked zone with the mouse leaves the original ground stack intact"):
		return
	var second := Vector2i(32767, 32767)
	for delta in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]:
		if bool(game.call("_stockpile_ground", source + delta)):
			second = source + delta
			break
	if second == Vector2i(32767, 32767) or not await choose_tool("MarkStockpile"):
		return
	await drag_tile(source, second)
	if not check(settings.stockpile_tiles.size() == 2 and settings.stockpile_tiles.has(source)
			and settings.stockpile_tiles.has(second), "one rectangle drag marks two adjacent cells"):
		return
	if not await choose_tool("ClearStockpile"):
		return
	await drag_tile(second, source)
	if not check(settings.stockpile_tiles.is_empty() and ground_wood(source) == amount,
			"reversed cancel rectangle clears both marks without changing goods"):
		return
	var goal := Vector2i(32767, 32767)
	var ring: Array[Vector2i] = []
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var cell := source + Vector2i(dx, dy)
			if cell.distance_squared_to(source) < 9 or not bool(game.call("_stockpile_ground", cell)):
				continue
			if not bool((game.call("_plan_direct", source, cell, 2000) as Dictionary).get("ok", false)):
				continue
			ring.clear()
			for wx in [-1, 0, 1]:
				for wy in [-1, 0, 1]:
					var wall := cell + Vector2i(wx, wy)
					if wall != cell and bool((colony.call("can_place", "wood_wall", wall) as Dictionary).get("ok", false)):
						ring.append(wall)
			if ring.size() == 8:
				goal = cell
				break
		if goal != Vector2i(32767, 32767):
			break
	if goal == Vector2i(32767, 32767):
		return
	var added := true
	for wall in ring:
		added = bool((game.call("place_building", "wood_wall", wall) as Dictionary).get("ok", false)) and added
	game.get("walkability").call("invalidate")
	if not check(added and not bool((game.call("_plan_direct", source, goal, 2000) as Dictionary).get("ok", false))
			and game.call("mark_stockpile_rect", goal, goal, false) == 1,
			"marked walkable ground is completely enclosed by actual fixture walls"):
		return
	game.call("set_simulation_paused", false)
	await frames(155)
	game.call("set_simulation_paused", true)
	check(ground_wood(source) == amount and ground_wood(goal) == 0
		and int(colony.call("cargo_total", "wood.log")) == 0,
		"without a route, automatic hauling never picks up the natural source")
	check((colony.call("storage_ids") as Array).is_empty() and settings.stockpile_tiles.has(goal),
		"the obstruction did not replace the mark with a storage building")

func test_dispatch_rules(colony: Object, settings: Object, source: Vector2i, amount: int) -> void:
	var allowed: Array[Vector2i] = []
	for x in range(-6, 7):
		for y in range(-5, 6):
			var tile := source + Vector2i(x, y)
			if tile.distance_squared_to(source) < 9 or not bool(game.call("_stockpile_ground", tile)):
				continue
			if bool((game.call("_plan_direct", source, tile, 2000) as Dictionary).get("ok", false)):
				allowed.append(tile)
	if allowed.size() < 4:
		return
	# Simulate a long-lived save's historical marks without revealing any of
	# their private fixture terrain or placing fictitious ground stacks there.
	game.call("mark_stockpile_rect", source, source, true)
	var target := allowed.back() as Vector2i
	var full := allowed.front() as Vector2i
	var legal := bool(game.call("mark_stockpile_rect", target, target, false)) \
		and bool(game.call("mark_stockpile_rect", full, full, false))
	var max_stack := preload("res://scripts/world/item_types.gd").MAX_STACK_COUNT
	legal = legal and bool((game.call("debug_add_ground_items", full, "wood.log", max_stack) as Dictionary).get("ok", false))
	var old: Dictionary = settings.stockpile_tiles
	for index in 20:
		old[Vector2i(-1000 + index, source.y)] = true
	settings.refresh_stockpile_tile_order()
	game.set("_stockpile_window_offset", 0)
	var ids: Array = game.call("_living_ids")
	var all_old := true
	for index in 5:
		var work: Array = game.call("_haul_candidates", ids)
		all_old = all_old and work.is_empty() and int(game.get("_stockpile_window_offset")) == 4 * (index + 1)
	if not check(legal and all_old and game.call("_stockpile_room", full) == 0,
			"five successive queries inspect only four unseen marks each; a full marked tile has no room"):
		return
	var later: Array = game.call("_haul_candidates", ids)
	if not check(later.any(func(row): return row.get("stockpile_destination") == target and row.get("tile") == source)
			and int(game.get("_stockpile_window_offset")) == 2,
			"the later eligible route appears after the historical/full page and wraps"):
		return
	var collected := false
	game.call("set_simulation_paused", false)
	for tick in 450:
		if int(colony.call("cargo_total", "wood.log")) == amount:
			var assignments: Dictionary = game.get("_auto_assignments")
			for id_v in ids:
				var trip: Dictionary = assignments.get(id_v, {})
				var actor: Object = game.call("_colonist_by_id", id_v)
				if trip.get("stockpile_destination") == target and bool(actor.get("has_move_target")):
					collected = true
					break
			if collected:
				break
		await process_frame
	game.call("set_simulation_paused", true)
	if not check(collected and ground_wood(source) == 0,
			"normal live dispatch actually collects the natural source from a later zone page"):
		return
	# Invalidate the destination while a real worker holds the load. No zone
	# may accept it until a newly chosen destination is enabled below.
	game.call("mark_stockpile_rect", target, target, true)
	game.call("set_simulation_paused", false)
	await frames(60)
	game.call("set_simulation_paused", true)
	if not check(ground_wood(target) == 0 and int(colony.call("cargo_total", "wood.log")) == amount,
			"removing the live destination preserves the entire carried load"):
		return
	var resume: Vector2i = allowed[allowed.size() - 2]
	if game.call("mark_stockpile_rect", resume, resume, false) != 1:
		return
	game.call("set_simulation_paused", false)
	for tick in 420:
		if ground_wood(resume) == amount:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not check(ground_wood(resume) == amount and int(colony.call("cargo_total", "wood.log")) == 0,
			"ordinary auto work recovers the carried load to a new marked destination"):
		return
	# Distinguish a live conflict from an unseen designation. This normal
	# warehouse's pickup path must be able to clear wood from an invalid zone.
	var store: Dictionary = {}
	for tile in allowed:
		if tile not in [source, target, full, resume]:
			store = game.call("place_building", "wood_storage", tile)
			if store.get("ok", false):
				break
	settings.farm_marks[resume] = true  # fixture for a newly overlapping grow designation
	var warehouse_work: Array = game.call("_haul_candidates", ids)
	check(store.get("ok", false) and not game.call("_stockpile_holds_source", resume)
		and game.call("_stockpile_holds_source", Vector2i(-1000, source.y))
		and warehouse_work.any(func(row): return row.get("building") == store.get("id") \
			and row.get("work_kind") == "pickup" and row.get("tile") == resume),
		"an invalidated visible mark no longer blocks a real warehouse candidate; hidden marks remain protected")

## The positive opening is unseeded; this short control adds explicit loads
## and uses the actual delayed dispatcher commits to expose a last-cell race.
func test_capacity_race(colony: Object, target: Vector2i, amount: int) -> void:
	var extras: Array[Vector2i] = []
	for x in range(-5, 6):
		for y in range(-4, 5):
			var spot := target + Vector2i(x, y)
			if spot.distance_squared_to(target) < 4 or not bool(game.call("_stockpile_ground", spot)):
				continue
			if bool((game.call("_plan_direct", target, spot, 2000) as Dictionary).get("ok", false)):
				extras.append(spot)
	if extras.is_empty():
		return
	var ids: Array = game.call("_living_ids")
	var blueprint: Dictionary = {}
	for spot in extras:
		blueprint = colony.call("place_blueprint", "wood_wall", spot)
		if blueprint.get("ok", false):
			break
	var construction: Array = game.call("_haul_candidates", ids)
	var site := str(blueprint.get("id", ""))
	if not check(site != "" and construction.any(func(row): return row.get("building") == site \
			and row.get("work_kind") == "pickup" and row.get("tile") == target),
			"existing blueprints still source real logs from valid stocked ground"):
		return
	game.call("demolish_building", site)
	var max_stack := preload("res://scripts/world/item_types.gd").MAX_STACK_COUNT
	var seeded: Dictionary = game.call("debug_add_ground_items", target, "wood.log", max_stack - amount - 1)
	var carried := true
	for id in ids:
		carried = bool((colony.call("add_cargo", id, "wood.log", 1) as Dictionary).get("ok", false)) and carried
	if not check(ids.size() == 2 and seeded.get("ok", false) and carried
			and game.call("_stockpile_room", target) == 1, "two actors hold goods and one real ground slot is left"):
		return
	var trips: Array = game.call("_haul_candidates", ids)
	var assigned := 0
	for row: Dictionary in trips:
		if row.get("stockpile_destination") != target or row.get("work_kind") != "haul":
			continue
		var id: String = row.carrier
		var actor: Object = game.call("_colonist_by_id", id)
		row.plan = game.call("_plan_direct", actor.call("world_tile"), target, 2000)
		if bool(game.call("_assign_work", actor, id, row)):
			assigned += 1
	if not check(assigned == 2, "both real route assignments claim the same last-space destination"):
		return
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	for tick in 240:
		var settled := true
		for id_v in ids:
			settled = settled and not bool(game.call("_colonist_by_id", id_v).get("has_work_target"))
		if settled:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not check(ground_wood(target) == max_stack and int(colony.call("cargo_total", "wood.log")) == 1,
			"only one unit enters the final slot and the second stays carried"):
		return
	var reroute: Vector2i = extras.back()
	if game.call("mark_stockpile_rect", reroute, reroute, false) != 1:
		return
	game.call("set_simulation_paused", false)
	for tick in 240:
		if ground_wood(reroute) == 1:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	check(ground_wood(target) == max_stack and ground_wood(reroute) == 1
			and int(colony.call("cargo_total", "wood.log")) == 0,
		"the remaining load reaches another valid cell without loss or duplication")
