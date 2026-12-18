extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0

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
	print("UF_PICKUP_LIFECYCLE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 14 else 1)

func point(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world

func menu_action(id: String) -> Button:
	var item := hud.find_child("Action_" + id, true, false) as Button
	return item if item != null and item.is_visible_in_tree() else null

func reselect(actor: Node2D) -> void:
	game.call("debug_move_camera", actor.global_position)
	await frames(5)
	await click(point(actor.global_position))

func context_at(at: Vector2i) -> void:
	game.call("debug_move_camera", World.tile_center_world(at))
	await frames(5)
	await click(point(World.tile_center_world(at)), MOUSE_BUTTON_RIGHT)

func cancel_with_move(actor: Node2D) -> bool:
	await reselect(actor)
	var from: Vector2i = actor.call("world_tile")
	for offset: Vector2i in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(2, 0)]:
		var cell := from + offset
		var wp := point(World.tile_center_world(cell))
		var hit: Dictionary = game.call("world_hit_at_screen", wp)
		if hit.get("kind") != "tile" or not bool(hit.get("visible", false)) or not bool(hit.get("walkable", false)):
			continue
		await click(wp, MOUSE_BUTTON_RIGHT)
		if actor.get("path_goal_tile") == cell and actor.get("has_move_target"):
			return true
	return false


func ground_wood(tile: Vector2i) -> int:
	var result: Dictionary = game.call("ground_items_at", tile)
	var qty := 0
	for stack: Dictionary in result.get("items", []):
		if str(stack.get("item_type_id", "")) == "wood.log":
			qty += int(stack.get("count", 0))
	return qty

func run() -> void:
	if DisplayServer.get_name() != "X11" or Guard.exact_home("uf-pickup-lifecycle.") == "" \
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
	var key_name := "chop:%d,%d" % [tree.x, tree.y]
	var before: int = ground_wood(tree)
	await reselect(a)
	await context_at(tree)
	var actionable := menu_action("chop_tree")
	var colony: Object = game.call("colony_object")
	var member: Dictionary = colony.call("population_member", a_id)
	var expected_chop := tr("Assign %s to chop this tree") % str(member.get("name", a_id))
	if not check(actionable != null and actionable.text == expected_chop,
			"right click names the selected resident in the chop action; notes=" + str(hud.call("context_menu_notes"))):
		finish()
		return
	await click(actionable.get_global_rect().get_center())
	var order: Dictionary = game.call("work_claims")
	check(order.get(key_name) == a_id and a.get("work_kind") == "chop"
		and a.get("work_source") == "manual", "button starts existing real chop work")
	game.call("set_simulation_paused", false)
	for _n in 1200:
		if ground_wood(tree) > before:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var supply := ground_wood(tree)
	check(supply > before, "a naturally occurring log stack exists (no items injected)")
	game.call("set_work_priority", b_id, "chopping", 1)
	var identities := [game.call("work_profile_of", a_id), game.call("work_profile_of", b_id)]
	var levels := [game.call("get_work_priority", a_id, "chopping"), game.call("get_work_priority", b_id, "chopping")]
	game.call("set_simulation_paused", false)
	for _n in 500:
		if b.get("work_source") == "auto" and b.get("work_kind") == "chop":
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var auto: Dictionary = (game.get("_auto_assignments") as Dictionary).get(b_id, {})
	var auto_key := str(auto.get("key", ""))
	var other_pile: Vector2i = b.get("work_tile")
	var original_auto_goal: Vector2i = b.get("path_goal_tile")
	if not check(not auto_key.is_empty() and b.get("work_source") == "auto"
			and (game.call("work_claims") as Dictionary).get(auto_key) == b_id,
			"second colonist already owns an ordinary automatic job from original identity"):
		finish()
		return
	await reselect(a)
	await context_at(tree)
	var pickup_a := menu_action("pickup")
	var offered_first := pickup_a != null
	if offered_first:
		await click(pickup_a.get_global_rect().get_center())
	var pick_key := "pickup:%d,%d" % [tree.x, tree.y]
	if not check(offered_first and (game.call("work_claims") as Dictionary).get(pick_key) == a_id,
			"first colonist accepts temporary pickup from the actual ground menu"):
		finish()
		return
	await reselect(b)
	await context_at(tree)
	var pickup_b := menu_action("pickup")
	var offered_second := pickup_b != null
	check(not offered_second and str(hud.call("context_menu_notes")).contains("already ordered"),
		"already claimed manual pile names the other order and is not offered to the second colonist")
	if offered_second:
		await click(pickup_b.get_global_rect().get_center())
	else:
		await key(KEY_ESCAPE)
	var after_claims: Dictionary = game.call("work_claims")
	check(after_claims.get(pick_key) == a_id and after_claims.get(auto_key) == b_id
			and (game.get("_auto_assignments") as Dictionary).has(b_id) and b.get("work_kind") == "chop",
			"a refused pickup leaves the second colonist's ordinary job reserved and first's pickup intact")
	# Hold an actually opened menu while changing the world's selection or
	# producing a competing order. The tests control the interleaving only;
	# the stale buttons still dispatch through the same real HUD input.
	var canceled := await cancel_with_move(a)
	var first_goal: Vector2i = a.get("path_goal_tile")
	await reselect(b)
	await context_at(tree)
	var stale_switch := menu_action("pickup")
	var opened_switch := stale_switch != null
	if opened_switch:
		game.call("select_colonist", 0)
		await click(stale_switch.get_global_rect().get_center())
	var switched_claims: Dictionary = game.call("work_claims")
	check(canceled and opened_switch and not switched_claims.has(pick_key)
		and switched_claims.get(auto_key) == b_id and a.get("path_goal_tile") == first_goal
		and b.get("path_goal_tile") == original_auto_goal
		and str(game.call("toast_text")).contains("Pickup order changed"),
		"switching actors behind a real stale menu refuses both reassignment and path changes")
	await reselect(b)
	await context_at(tree)
	var stale_race := menu_action("pickup")
	var opened_race := stale_race != null
	var won_first := false
	if opened_race:
		game.call("select_colonist", 0)
		won_first = bool(game.call("command_selected_pickup", tree).get("ok", false))
		game.call("select_colonist", 1)
		await click(stale_race.get_global_rect().get_center())
	var raced_claims: Dictionary = game.call("work_claims")
	check(opened_race and won_first and raced_claims.get(pick_key) == a_id
		and raced_claims.get(auto_key) == b_id and b.get("path_goal_tile") == original_auto_goal
		and str(game.call("toast_text")).contains("Another colonist is already doing that"),
		"another actor winning before the stale button click preserves both original tasks and shows the reservation reason")
	game.call("set_simulation_paused", false)
	var resumed := false
	for _n in 1400:
		if a.get("work_source") == "auto" and a.get("work_kind") == "chop" \
				and not (game.call("work_claims") as Dictionary).has(pick_key):
			resumed = true
			break
		await process_frame
	check(resumed and ground_wood(tree) < supply, "after picking up actual logs, the first colonist resumes original automatic work")
	check([game.call("work_profile_of", a_id), game.call("work_profile_of", b_id)] == identities
			and [game.call("get_work_priority", a_id, "chopping"), game.call("get_work_priority", b_id, "chopping")] == levels,
			"temporary pick-up did not change either saved identity or priority")
	for _n in 1400:
		if ground_wood(other_pile) > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	await reselect(b)
	await context_at(other_pile)
	var another := menu_action("pickup")
	var another_open := another != null
	if another_open:
		await click(another.get_global_rect().get_center())
	var another_key := "pickup:%d,%d" % [other_pile.x, other_pile.y]
	check(other_pile != tree and ground_wood(other_pile) > 0 and another_open
		and (game.call("work_claims") as Dictionary).get(another_key) == b_id,
		"the second actor can still accept a different naturally produced reachable pile")
	finish()
