extends SceneTree

## Existing natural opening (no injected materials) extended in the same slot through
## a formed pantry, selected consumption and an independent Continue.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const ArchitectInput = preload("res://scripts/dev/architect_input.gd")
const Types = preload("res://scripts/world/building_types.gd")
const Food := preload("res://scripts/world/food_config.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var evidence_stage := "startup"
var read_only := false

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
	print("NATURAL_PANTRY_EAT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func mark_stage(stage: String) -> void:
	evidence_stage = stage
	print("UF_NATURAL_PANTRY_EAT_STAGE %s" % stage)

func finish() -> void:
	print("UF_NATURAL_PANTRY_EAT_STAGE %s" % evidence_stage)
	print("UF_NATURAL_PANTRY_EAT passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == (5 if read_only else 31) else 1)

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
	read_only = "--read" in OS.get_cmdline_user_args()
	if not exact_native_window("uf-natural-pantry-eat") \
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
		mark_stage("cold_continue")
		var file := FileAccess.open("user://natural-pantry-eat-witness.json", FileAccess.READ)
		var parsed: Variant = JSON.parse_string(file.get_as_text()) if file != null else {}
		var witness: Dictionary = parsed if parsed is Dictionary else {}
		var dish := Vector2i(int(witness.get("dx", 0)), int(witness.get("dy", 0)))
		var berry := Vector2i(int(witness.get("bx", 0)), int(witness.get("by", 0)))
		var pantry := str(witness.get("pantry", ""))
		var stove := str(witness.get("stove", ""))
		var eater := str(witness.get("eater", ""))
		check(not pantry.is_empty() and not stove.is_empty()
			and bool(game.call("is_building_complete", pantry)) and bool(game.call("is_building_complete", stove)),
			"same pantry and stove restored from actual independent Continue")
		check(int(colony.call("storage_total", pantry, "food.meal")) == 0
			and ground_amount(berry, "food.berry") == int(witness.get("remaining", -1)),
			"the consumed pantry serving did not reappear and the natural raw stock was not rolled back")
		check(not eater.is_empty() and bool(colony.call("has_food_value", eater))
			and float(colony.call("food_value", eater)) > float(witness.get("food_before", 101.0)),
			"the same eater's measured nutrition gain is still present after Continue")
		check(ground_amount(dish, "food.meal") == 0 and int(colony.call("cargo_total", "food.meal")) == 0,
			"the meal did not reappear at its original output or in anyone's hands")
		if passed == total and total == 5:
			mark_stage("cold_verified")
		finish()
		return
	mark_stage("new_world")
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
	var priority_cargo := ""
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
	game.call("set_simulation_paused", false)
	for _i in 570:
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
	var same_actor: bool = not priority_cargo.is_empty() and (colony.call("cargo_of", b_id) as Dictionary).is_empty()
	check(same_actor, "the selected resident held the exact natural load between legs")
	check((game.get("_manual_priority_wood_hauls") as Dictionary).is_empty()
		and not (game.call("work_claims") as Dictionary).has("pickup:%d,%d" % [tree.x, tree.y]),
		"priority job ended and released the source without automatic hauling enabled")
	var result := await natural_stove(colony, settings, a, [a_id, b_id], zone)
	if result.is_empty():
		finish()
		return
	mark_stage("meal_produced")
	var consumed := await natural_pantry_and_eat(colony, a, [a, b], zone, result)
	if consumed.is_empty():
		finish()
		return
	result.merge(consumed, true)
	await key(KEY_F5)
	await frames(20)
	result.merge({"x": zone.x, "y": zone.y, "count": ground_wood(zone)})
	var witness := FileAccess.open("user://natural-pantry-eat-witness.json", FileAccess.WRITE)
	if witness != null:
		witness.store_string(JSON.stringify(result))
		witness.close()
	if check(witness != null and FileAccess.file_exists("user://saves/colony_1/world.json"), "normal F5 saves this same colony after consumption"):
		mark_stage("saved")
	finish()

func choose_tool(name: String, mouse_entry := false) -> bool:
	if mouse_entry:
		if bool(hud.call("context_menu_open")):
			print("UF_BERRY_TOOL_CONTEXT open=1")
			await key(KEY_ESCAPE)
		else:
			print("UF_BERRY_TOOL_CONTEXT open=0")
		var entry_panel := hud.find_child("ArchitectPanel", true, false) as Control
		if entry_panel == null or not entry_panel.is_visible_in_tree():
			var entry: Rect2 = hud.call("management_button_rect", "build")
			if not entry.has_area():
				print("UF_BERRY_TOOL_STAGE stage=build_button")
				return false
			await click(entry.get_center())
	else:
		await key(KEY_B)
	var category: Button
	for i in 45:
		category = hud.find_child("Category_zones", true, false) as Button
		if category != null and category.is_visible_in_tree():
			break
		await process_frame
	if category == null or not category.is_visible_in_tree():
		if mouse_entry:
			print("UF_BERRY_TOOL_STAGE stage=category")
		print("STOCKPILE_ZONE tool category unavailable: ", game.call("architect_status"))
		return false
	if mouse_entry:
		var menu_panel := hud.find_child("ArchitectPanel", true, false) as Control
		var list_scroll := menu_panel.find_child("Scroll", true, false) as ScrollContainer if menu_panel != null else null
		if list_scroll == null or list_scroll.is_ancestor_of(category) or not menu_panel.get_global_rect().intersection(root.get_visible_rect()).has_point(category.get_global_rect().get_center()):
			print("UF_BERRY_TOOL_STAGE stage=fixed_row")
			return false
	await click(category.get_global_rect().get_center())
	var tool: Button
	for i in 45:
		tool = hud.find_child(name, true, false) as Button
		if tool != null and tool.is_visible_in_tree():
			break
		await process_frame
	if tool == null or not tool.is_visible_in_tree():
		if mouse_entry:
			print("UF_BERRY_TOOL_STAGE stage=tool")
		print("STOCKPILE_ZONE tool unavailable: ", game.call("architect_status").get("category"), " rect=", category.get_global_rect())
		return false
	if mouse_entry:
		var tool_panel := hud.find_child("ArchitectPanel", true, false) as Control
		var tool_scroll := tool_panel.find_child("Scroll", true, false) as ScrollContainer if tool_panel != null else null
		if tool_scroll == null or not tool_scroll.get_global_rect().intersection(root.get_visible_rect()).has_point(tool.get_global_rect().get_center()):
			print("UF_BERRY_TOOL_STAGE stage=tool_clipped")
			return false
	await click(tool.get_global_rect().get_center())
	var panel := hud.find_child("ArchitectPanel", true, false) as Control
	for i in 45:
		if panel != null and not panel.is_visible_in_tree():
			if mouse_entry:
				print("UF_BERRY_TOOL_STAGE stage=activated")
			return true
		await process_frame
	if mouse_entry:
		print("UF_BERRY_TOOL_STAGE stage=activate")
	return false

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
func hold_sim(value: bool) -> void:
	if bool(game.call("is_simulation_paused")) != value:
		var r: Rect2 = hud.call("time_control_button_rect", "pause")
		await click(r.get_center())

func move_camera(tile: Vector2i, usable := false) -> void:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(4)
	if usable:
		var view := root.get_visible_rect()
		var goal := view.get_center() + Vector2(view.size.x * 0.18, 0)
		var zoom: float = game.call("camera_zoom")
		var camera: Vector2 = game.call("camera_position")
		game.call("debug_move_camera", camera + (point(World.tile_center_world(tile)) - goal) / zoom)
		await frames(4)

func ground_amount(tile: Vector2i, item: String) -> int:
	return maxi(0, int(game.call("ground_item_count", tile, item)))

func target_menu(at: Vector2i, id: String) -> bool:
	await click(point(World.tile_center_world(at)), MOUSE_BUTTON_RIGHT)
	var rows: Array = hud.call("context_menu_actions")
	for i in rows.size():
		if rows[i].get("id") == id:
			await click((hud.call("context_menu_row_rect", i) as Rect2).get_center())
			return true
	print("ONE_COLONY_DIAG expected=", id, " traits=", rows.map(func(r): return r.get("id")), " notes=", hud.call("context_menu_notes"))
	return false

func cook_point(origin: Vector2i, stove: String) -> Vector2:
	var structure: Dictionary = game.call("building_record", stove)
	for tile: Vector2i in Types.footprint_cells(str(structure.get("type", "")), origin):
		for delta: Vector2 in [Vector2.ZERO, Vector2(-4, 0), Vector2(4, 0)]:
			var p := point(World.tile_center_world(tile) + delta)
			var hit: Dictionary = game.call("world_hit_at_screen", p)
			if str(hit.get("id", "")) == stove and bool(hit.get("visible", false)):
				return p
	return Vector2.INF

func stove_menu(origin: Vector2i, stove: String, id: String) -> bool:
	await move_camera(origin, true)
	var target := cook_point(origin, stove)
	if target == Vector2.INF:
		print("ONE_COLONY_DIAG no visible stove footprint ", origin, " truth=", game.call("tile_state", origin))
		return false
	await click(target, MOUSE_BUTTON_RIGHT)
	var rows: Array = hud.call("context_menu_actions")
	for i in rows.size():
		if rows[i].get("id") == id:
			await click((hud.call("context_menu_row_rect", i) as Rect2).get_center())
			return true
	print("ONE_COLONY_DIAG expected=", id, " traits=", rows.map(func(r): return r.get("id")), " notes=", hud.call("context_menu_notes"))
	return false

func wait_for(test: Callable, budget: int) -> bool:
	for _i in budget:
		if test.call():
			return true
		await process_frame
	return bool(test.call())

# The stove needs more timber than one natural mature tree can yield.
# Make the extra material an explicit player order, never a seeded pile or
# unbounded automatic chopping competing with the blueprint assignment.
func order_second_natural_tree(actor: Node2D, wood: Vector2i, door: Vector2i, remainder: int) -> bool:
	var here: Vector2i = actor.call("world_tile")
	var coords: Array = game.call("tree_candidates_for_test")
	var candidates: Array[Vector2i] = []
	for cell: Vector2i in coords:
		if cell == wood or here.distance_squared_to(cell) > 81 or ground_wood(cell) != 0 \
				or game.call("tile_state", cell) != World.VISIBLE:
			continue
		candidates.append(cell)
	candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := here.distance_squared_to(a)
		var db := here.distance_squared_to(b)
		return da < db or (da == db and (a.y < b.y or (a.y == b.y and a.x < b.x))))
	for idx in mini(candidates.size(), 24):
		var cell := candidates[idx]
		var approach: Dictionary = game.call("_plan_adjacent", here, cell, 6, 2000)
		if not bool(approach.get("ok", false)) \
				or not bool((game.call("_plan_direct", approach.get("goal", here), door, 2000) as Dictionary).get("ok", false)):
			continue
		await reselect(actor)
		await chop_menu(cell)
		var chop := menu_action("chop_tree")
		if chop == null:
			await key(KEY_ESCAPE)
			continue
		await click(chop.get_global_rect().get_center())
		await hold_sim(false)
		var produced := await wait_for(func(): return ground_wood(cell) >= remainder, 480)
		await hold_sim(true)
		return produced
	return false


func natural_stove(colony: Object, settings: Object, actor: Node2D, ids: Array, wood: Vector2i) -> Dictionary:
	var bad := Vector2i(32767, 32767)
	var origin := bad
	for radius in range(3, 8):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var candidate := wood + Vector2i(x, y)
				var door := candidate + Vector2i(0, 1)
				if game.call("tile_state", candidate) == World.VISIBLE and bool(colony.call("can_place", "wood_cookstove", candidate).get("ok", false)) \
						and bool((game.call("_plan_direct", wood, door, 2000) as Dictionary).get("ok", false)):
					origin = candidate
					break
			if origin != bad:
				break
		if origin != bad:
			break
	await key(KEY_B)
	var pick := await ArchitectInput.find_row(game, "wood_cookstove", key)
	if pick < 0 or origin == bad:
		check(false, "reachable real stove site has a normal Architect option")
		return {}
	await ArchitectInput.choose(game, pick, key)
	await move_camera(origin, true)
	await click(point(World.tile_center_world(origin)))
	var stove := str((game.call("architect_status") as Dictionary).get("last_placed_id", ""))
	if not check(not stove.is_empty() and game.call("building_state_of", stove) == "blueprint"
			and (colony.call("storage_ids") as Array).is_empty(), "real mouse places only an unbuilt stove blueprint"):
		return {}
	await key(KEY_B)
	for id in ids:
		game.call("set_work_priority", id, "hauling", 0)
		game.call("set_work_priority", id, "chopping", 0)
		game.call("set_work_priority", id, "construction", 0)
	var original_zone_wood := ground_wood(wood)
	var missing: Dictionary = colony.call("missing_materials", stove)
	var needed := int(missing.get("wood.log", 0))
	var door: Vector2i = colony.call("building_interact_tile", stove)
	var extra_ready := needed > 0 and original_zone_wood >= needed
	if needed > 0 and original_zone_wood < needed:
		extra_ready = await order_second_natural_tree(actor, wood, door, needed - original_zone_wood)
	print("UF_ONE_COLONY_DELIVERY extra_ready=%d" % int(extra_ready))
	if not extra_ready:
		check(false, "real natural timber supplies the stove without an entity warehouse")
		return {}
	for id in ids:
		game.call("set_work_priority", id, "hauling", 1)
	await hold_sim(false)
	var supplied := await wait_for(func(): return bool(game.call("is_building_supplied", stove)), 1800)
	await hold_sim(true)
	var premature := bool(game.call("is_building_complete", stove))
	var zoned_timber_used := ground_wood(wood) < original_zone_wood
	print("UF_ONE_COLONY_DELIVERY supplied=%d premature=%d used_zone=%d" % [int(supplied), int(premature), int(zoned_timber_used)])
	if not check(supplied and not premature and zoned_timber_used, "real natural timber supplies the stove without an entity warehouse"):
		return {}
	await hold_sim(true)
	for id in ids:
		game.call("set_work_priority", id, "construction", 1)
	await reselect(actor)
	if not check(await stove_menu(origin, stove, "prioritize_build") and str(actor.get("work_building_id")) == stove
			and str(actor.get("work_source")) == "manual", "selected resident takes the supplied Blueprint Priority order by mouse"):
		return {}
	await hold_sim(false)
	if not check(await wait_for(func(): return bool(game.call("is_building_complete", stove)), 750), "manual worker finishes that stove"):
		return {}
	await hold_sim(true)
	for id in ids:
		game.call("set_work_priority", id, "chopping", 0)
		game.call("set_work_priority", id, "hauling", 0)
	var source := bad
	var here: Vector2i = actor.call("world_tile")
	var fog: Object = game.get("fog")
	for k in fog.state.visible_keys():
		var spot := World.tile_from_key(k)
		var info: Dictionary = game.call("_forage_info", spot, true)
		if not bool(info.get("mature", false)) or not bool((game.call("_plan_direct", here, spot, 2000) as Dictionary).get("ok", false)):
			continue
		await move_camera(spot, true)
		if await target_menu(spot, "mark_berry_harvest"):
			source = spot
			break
		await key(KEY_ESCAPE)
	if not check(source != bad, "visible ripe berry receives the actual right-click harvest designation"):
		return {}
	game.call("set_work_priority", ids[0], "foraging", 1)
	await hold_sim(false)
	if not check(await wait_for(func(): return ground_amount(source, "food.berry") > 0, 550), "autonomous harvest produces the first natural ground berries"):
		return {}
	await hold_sim(true)
	game.call("set_work_priority", ids[0], "foraging", 0)
	var natural := ground_amount(source, "food.berry")
	var berry := bad
	for dx in range(-4, 5):
		for dy in range(-4, 5):
			var spot := source + Vector2i(dx, dy)
			if spot == wood or spot.distance_squared_to(source) < 9 or not bool(game.call("_stockpile_ground", spot)):
				continue
			if ground_wood(spot) == 0 and bool((game.call("_plan_direct", source, spot, 2000) as Dictionary).get("ok", false)):
				berry = spot
				break
		if berry != bad:
			break
	if berry == bad:
		print("UF_BERRY_ZONE_STEP site=0 tool=0 marked=0")
		check(false, "reachable separate berry stockpile")
		return {}
	await move_camera(berry, true)
	if not await choose_tool("MarkStockpile", true):
		print("UF_BERRY_ZONE_STEP site=1 tool=0 marked=0")
		check(false, "berry stockpile is accessible by mouse")
		return {}
	await drag_tile(berry)
	var berry_marked: bool = settings.stockpile_tiles.has(berry)
	print("UF_BERRY_ZONE_STEP site=1 tool=1 marked=%d" % int(berry_marked))
	if not check(berry_marked, "normal drag marks accessible berry ground"):
		return {}
	for id in ids:
		game.call("set_work_priority", id, "hauling", 2)
	await hold_sim(false)
	var total_natural := func() -> bool: return ground_amount(berry, "food.berry") == natural and ground_amount(source, "food.berry") == 0
	if not check(await wait_for(total_natural, 640), "a colonist automatically hauled finite natural berries into the zone"):
		return {}
	await hold_sim(true)
	var interaction: Vector2i = colony.call("building_interact_tile", stove)
	var output_cells: Array = game.call("_production_output_cells", interaction)
	var initial_meals := 0
	for cell: Vector2i in output_cells:
		initial_meals += ground_amount(cell, "food.meal")
	var dish := Vector2i(32767, 32767)
	if not check(await stove_menu(origin, stove, "production_1")
			and bool(colony.call("production_enabled", stove)), "normal right click orders one real meal at the same naturally built stove"):
		return {}
	for id in ids:
		game.call("set_work_priority", id, "production", 3)
	await hold_sim(false)
	var claimed := false
	var touched_berry := false
	var appeared := false
	var complete := false
	var still_enabled := true
	for tick in 1101:
		claimed = claimed or (game.call("work_claims") as Dictionary).has("produce:" + stove)
		touched_berry = touched_berry or ground_amount(berry, "food.berry") < natural
		var meals := 0
		for cell: Vector2i in output_cells:
			var count := ground_amount(cell, "food.meal")
			if count > 0:
				dish = cell
				meals += count
		appeared = appeared or meals > 0
		still_enabled = bool(colony.call("production_enabled", stove))
		if meals == 1 and not still_enabled:
			complete = true
			break
		if tick < 1100:
			await process_frame
	var exact_decrement := ground_amount(berry, "food.berry") == natural - 1
	var warehouse_free := (colony.call("storage_ids") as Array).is_empty()
	print("UF_FIRST_MEAL_PROGRESS claimed=%d touched_berry=%d output_seen=%d order_ended=%d exact_berry=%d warehouse_free=%d" % [
		int(claimed), int(touched_berry), int(appeared), int(not still_enabled), int(exact_decrement), int(warehouse_free)
	])
	if not check(initial_meals == 0 and complete and exact_decrement and warehouse_free, "exactly one meal reaches the output using one zoned berry and no warehouse"):
		return {}
	await hold_sim(true)
	return {"bx": berry.x, "by": berry.y, "dx": dish.x, "dy": dish.y,
		"stove": stove, "remaining": ground_amount(berry, "food.berry")}


# Use the existing controlled work priorities, not a changed food policy, and
# play the actual pickups, deposits and eating through the corresponding UI.
func natural_pantry_and_eat(colony: Object, builder: Node2D, actors: Array, wood: Vector2i,
		opening: Dictionary) -> Dictionary:
	var dish := Vector2i(int(opening.dx), int(opening.dy))
	var stove := str(opening.stove)
	var stove_door: Vector2i = colony.call("building_interact_tile", stove)
	var ids: Array[String] = []
	for worker: Node2D in actors:
		ids.append(str(worker.get("stable_id")))
		for job in ["chopping", "hauling", "construction", "production", "foraging"]:
			game.call("set_work_priority", ids.back(), job, 0)
	var bad := Vector2i(32767, 32767)
	var spot := bad
	for radius in range(2, 7):
		for x in range(-radius, radius + 1):
			for y in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := stove_door + Vector2i(x, y)
				var door := tile + Vector2i(0, 1)
				if tile in [dish, wood] or door == dish or game.call("tile_state", tile) != World.VISIBLE:
					continue
				if not bool((colony.call("can_place", "wood_food_bin", tile) as Dictionary).get("ok", false)):
					continue
				if bool((game.call("_plan_direct", wood, door, 2000) as Dictionary).get("ok", false)) \
						and bool((game.call("_plan_direct", stove_door, door, 2000) as Dictionary).get("ok", false)):
					spot = tile
					break
			if spot != bad:
				break
		if spot != bad:
			break
	await key(KEY_B)
	var index := await ArchitectInput.find_row(game, "wood_food_bin", key)
	if spot == bad or index < 0:
		return {}
	await ArchitectInput.choose(game, index, key)
	await move_camera(spot, true)
	await click(point(World.tile_center_world(spot)))
	var pantry := str((game.call("architect_status") as Dictionary).get("last_placed_id", ""))
	var record: Dictionary = game.call("building_record", pantry)
	if pantry.is_empty() or str(record.get("type", "")) != "wood_food_bin" \
			or game.call("building_state_of", pantry) != "blueprint":
		return {}
	await key(KEY_B)
	mark_stage("pantry_blueprint")
	var missing: Dictionary = colony.call("missing_materials", pantry)
	var needed := int(missing.get("wood.log", 0))
	if needed <= 0:
		return {}
	if ground_wood(wood) < needed:
		var door: Vector2i = colony.call("building_interact_tile", pantry)
		if not await order_second_natural_tree(builder, wood, door, needed - ground_wood(wood)):
			return {}
	for id in ids:
		game.call("set_work_priority", id, "hauling", 1)
	await hold_sim(false)
	var supplied := await wait_for(func(): return bool(game.call("is_building_supplied", pantry)), 1800)
	await hold_sim(true)
	if not supplied:
		return {}
	for id in ids:
		game.call("set_work_priority", id, "construction", 1)
	await hold_sim(false)
	var done := await wait_for(func(): return bool(game.call("is_building_complete", pantry)), 900)
	await hold_sim(true)
	for id in ids:
		game.call("set_work_priority", id, "hauling", 0)
		game.call("set_work_priority", id, "construction", 0)
	if not check(done and int(colony.call("storage_total", pantry, "food.meal")) == 0
		and ground_amount(dish, "food.meal") == 1, "ordinary workers build an empty pantry from natural wood; same cooked meal remains on the floor"):
		return {}
	mark_stage("pantry_complete")
	var actor: Node2D = null
	var eater := ""
	var best_food := -1.0
	for worker: Node2D in actors:
		var id := str(worker.get("stable_id"))
		var satiety := float(colony.call("food_value", id))
		if satiety <= best_food or satiety >= Food.MAX_FOOD or bool(colony.call("should_seek_food", id)) \
				or not (colony.call("cargo_of", id) as Dictionary).is_empty() \
				or bool(worker.get("has_work_target")) or bool(worker.get("has_move_target")) \
				or bool(worker.get("is_resting")) or bool(worker.get("incapacitated")):
			continue
		actor = worker
		eater = id
		best_food = satiety
	if actor == null:
		return {}
	await reselect(actor)
	await move_camera(dish, true)
	if str(game.call("selected_colonist_id")) != eater or not await target_menu(dish, "pickup"):
		return {}
	await hold_sim(false)
	var picked := await wait_for(func() -> bool:
		var cargo: Dictionary = colony.call("cargo_of", eater)
		return str(cargo.get("item_type_id", "")) == "food.meal" and int(cargo.get("count", 0)) == 1, 600)
	await hold_sim(true)
	if not check(picked and ground_amount(dish, "food.meal") == 0,
		"the chosen resident actually picks up the only serving from the stove output"):
		return {}
	mark_stage("meal_held")
	await move_camera(spot, true)
	if not await stove_menu(spot, pantry, "store_carried_food"):
		return {}
	await hold_sim(false)
	var stocked := await wait_for(func() -> bool:
		return int(colony.call("storage_total", pantry, "food.meal")) == 1, 700)
	await hold_sim(true)
	if not check(stocked and (colony.call("cargo_of", eater) as Dictionary).is_empty(),
		"a real named deposit puts this exact serving into the chosen naturally built pantry"):
		return {}
	mark_stage("pantry_stocked")
	var before := float(colony.call("food_value", eater))
	if before >= Food.MAX_FOOD or bool(colony.call("should_seek_food", eater)):
		return {}
	var claim := "eat:storage:" + pantry
	if not check(await stove_menu(spot, pantry, "eat_from_pantry")
		and str((game.call("work_claims") as Dictionary).get(claim, "")) == eater
		and int(colony.call("storage_total", pantry, "food.meal")) == 1,
		"this resident explicitly accepts the same pantry's real cooked serving before automatic seeking"):
		return {}
	mark_stage("personal_order")
	await hold_sim(false)
	var ate := await wait_for(func() -> bool:
		return float(colony.call("food_value", eater)) > before \
			and int(colony.call("storage_total", pantry, "food.meal")) == 0, 700)
	await hold_sim(true)
	var after := float(colony.call("food_value", eater))
	if not check(ate and after > before and int(colony.call("storage_total", pantry, "food.meal")) == 0
		and int(colony.call("cargo_total", "food.meal")) == 0 and ground_amount(dish, "food.meal") == 0,
		"the resident actually ate the only cooked serving: satiety rose and original pantry counts went from one to zero"):
		return {}
	mark_stage("eaten")
	var berry := Vector2i(int(opening.bx), int(opening.by))
	return {"pantry": pantry, "eater": eater, "food_before": before,
		"remaining": ground_amount(berry, "food.berry")}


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
