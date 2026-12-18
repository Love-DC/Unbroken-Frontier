extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Work := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var menu_ok := false
var world_ok := false
var eligible := false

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
	print("WORK_RESUME_MANUAL %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("WORK_RESUME_SETUP menu=%d world=%d eligible=%d" % [int(menu_ok), int(world_ok), int(eligible)])
	print("UF_WORK_RESUME_MANUAL passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-work-resume-manual")


func screen(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func open_tile(origin: Vector2i) -> void:
	var world := World.tile_center_world(origin)
	game.call("debug_move_camera", world)
	await frames(4)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (screen(world) - aim) / zoom)
	await frames(4)
	await click(screen(world), MOUSE_BUTTON_RIGHT)





func click_option(action: String, title_prefix: String, exact := false) -> bool:
	var actions: Array = hud.call("context_menu_actions")
	for i in actions.size():
		if str(actions[i].get("id", "")) != action:
			continue
		var entry := hud.find_child("Action_" + action, true, false) as Button
		if entry == null or not entry.is_visible_in_tree() or not entry.text.contains(title_prefix):
			return false
		if exact and entry.text != title_prefix:
			return false
		await click((hud.call("context_menu_row_rect", i) as Rect2).get_center())
		return true
	return false


const ACTION := "single_timber_priority"

func action(payload: Dictionary) -> Dictionary:
	for row: Dictionary in payload.get("actions", []):
		if row.get("id") == ACTION:
			return row
	return {}

func natural_visible_timber(actor: Node2D) -> Array[Vector2i]:
	var found: Array[Vector2i] = []
	for scout_turn in 7:
		found.clear()
		var nearest := Vector2i(32767, 32767)
		var nearest_dist := INF
		var here: Vector2i = actor.call("world_tile")
		for tile: Vector2i in game.call("debug_active_tree_tiles"):
			var distance := Vector2(here).distance_to(Vector2(tile))
			var offer: Dictionary = game.call("_single_timber_priority_offer", tile)
			if distance < nearest_dist and (distance > 7.0 or offer.is_empty()):
				nearest = tile
				nearest_dist = distance
			if distance > 7.0 or offer.is_empty():
				continue
			var path: Dictionary = game.call("_plan_adjacent", here, tile, 6, 2000)
			if not bool(path.get("ok", false)):
				continue
			game.call("debug_move_camera", World.tile_center_world(tile))
			await frames(5)
			var hit: Dictionary = game.call("world_hit_at_screen", screen(World.tile_center_world(tile)))
			if hit.get("kind") == "tree" and hit.get("tile") == tile:
				found.append(tile)
				if found.size() == 3:
					return found
		if nearest.x == 32767:
			return found
		game.call("debug_move_camera", actor.global_position)
		await frames(3)
		var scout := here
		var best := nearest_dist
		for dx in range(-5, 6):
			for dy in range(-5, 6):
				var cell := here + Vector2i(dx, dy)
				var distance := Vector2(cell).distance_to(Vector2(nearest))
				var point := screen(World.tile_center_world(cell))
				if distance >= best or not Rect2(130, 90, 640, 405).has_point(point):
					continue
				var hit: Dictionary = game.call("world_hit_at_screen", point)
				if hit.get("kind") != "tile" or not bool(hit.get("visible", false)) or not bool(hit.get("walkable", false)):
					continue
				if bool(game.call("_plan_direct", here, cell, 2000).get("ok", false)):
					best = distance
					scout = cell
		if scout == here:
			return found
		await click(screen(World.tile_center_world(scout)), MOUSE_BUTTON_RIGHT)
		game.call("set_simulation_paused", false)
		for tick in 260:
			if actor.call("world_tile") == scout and not bool(actor.get("has_move_target")):
				break
			await process_frame
		game.call("set_simulation_paused", true)
		await frames(8)
	return found


func run() -> void:
	if not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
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
	if not await menu_button("CreateColony"):
		finish()
		return
	menu_ok = true
	for frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	world_ok = true
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	game.call("set_simulation_paused", true)
	await frames(45)
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	if actor == null:
		finish()
		return
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(actor.get("stable_id"))
	var colony: Object = game.call("colony_object")
	var member: Dictionary = colony.call("population_member", id)
	var expected_chop := tr("Assign %s to chop this tree") % str(member.get("name", id))
	var helper_id := str(ids[1]) if str(ids[0]) == id else str(ids[0])
	var helper: Node2D = game.call("_colonist_by_id", helper_id)
	# Isolate competition for the common board, not the work itself. No
	# resources, tree edits, initial jobs or modified survival needs.
	var settings: Object = game.call("work_settings_object")
	var work_profile := str(settings.call("profile_of", id))
	var independent: Dictionary = game.call("duplicate_work_profile", work_profile)
	var independent_id := str(independent.get("id", ""))
	if independent_id.is_empty():
		finish()
		return
	game.call("assign_work_profile", [helper_id], independent_id)
	if str(settings.call("profile_of", helper_id)) != independent_id:
		finish()
		return
	for resident: String in [id, helper_id]:
		for being_set in Work.KNOWN_JOBS:
			game.call("set_work_priority", resident, being_set, 0)
	for worker: Node2D in [actor, helper]:
		game.call("_release_auto", worker)
		worker.call("stop")
	game.call("debug_move_camera", actor.global_position)
	await frames(12)
	await click(screen(actor.global_position))
	if str(game.call("selected_colonist_id")) != id:
		finish()
		return
	var trees: Array[Vector2i] = await natural_visible_timber(actor)
	eligible = trees.size() == 3
	if not eligible:
		finish()
		return
	var shared: Vector2i = trees[0]
	var superseded: Vector2i = trees[1]
	var temporary: Vector2i = trees[2]
	var original_key := "chop:%d,%d" % [shared.x, shared.y]
	var old_key := "chop:%d,%d" % [superseded.x, superseded.y]
	var temp_key := "chop:%d,%d" % [temporary.x, temporary.y]
	var scheduler: Object = game.get("scheduler")
	var before: Array[int] = [logs(shared), logs(superseded), logs(temporary)]
	await open_tile(shared)
	if not check(await click_option("single_timber_priority", tr("Mark tree for priority (automatic chopping)"), true)
		and (settings.get("timber_marks") as Dictionary).has(shared)
		and str(scheduler.call("owner_of", original_key)).is_empty(),
		"a native click adds the natural tree to the common priority board, not a personal order"):
		finish()
		return
	game.call("set_work_priority", id, "chopping", 4)
	game.call("set_simulation_paused", false)
	var first_auto := false
	for tick in 200:
		if live_chop(actor, shared, "auto") and str(scheduler.call("owner_of", original_key)) == id:
			first_auto = true
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not check(first_auto, "the eventual named worker is first actually dispatched to the shared mark"):
		finish()
		return
	await open_tile(superseded)
	if not await click_option("chop_tree", expected_chop, true):
		finish()
		return
	var old_ticket := int(actor.get_meta("manual_chop_ticket", 0))
	var first_manual: bool = old_ticket > 0 and live_chop(actor, superseded, "manual") \
		and str(scheduler.call("owner_of", old_key)) == id \
		and str(scheduler.call("owner_of", original_key)).is_empty()
	await open_tile(temporary)
	var second_click := await click_option("chop_tree", expected_chop, true)
	if not check(first_manual and second_click and live_chop(actor, temporary, "manual")
		and int(actor.get_meta("manual_chop_ticket", 0)) > old_ticket
		and str(scheduler.call("owner_of", old_key)).is_empty()
		and str(scheduler.call("owner_of", temp_key)) == id
		and (settings.get("timber_marks") as Dictionary).has(shared),
		"two actual direct orders replace one another while the shared plan stays marked"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var returned := false
	for tick in 2100:
		if live_chop(actor, shared, "auto") and str(scheduler.call("owner_of", original_key)) == id:
			returned = true
			break
		await process_frame
	if not check(returned and logs(temporary) > before[2] and logs(superseded) == before[1]
		and bool((game.call("tree_info", superseded) as Dictionary).get("mature", false))
		and str(scheduler.call("owner_of", old_key)).is_empty(),
		"the second order actually produces timber; the superseded tree stays intact when the same resident returns to shared work"):
		finish()
		return
	for tick in 1500:
		if logs(shared) > before[0]:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	check(logs(shared) > before[0] and logs(superseded) == before[1]
		and not (settings.get("timber_marks") as Dictionary).has(shared)
		and not (game.get("_manual_claims") as Dictionary).has(id),
		"that resident actually completes the original shared work without resurrecting the obsolete personal order")
	finish()


func logs(tile: Vector2i) -> int:
	return int(game.call("ground_item_count", tile, "wood.log"))


func live_chop(actor: Node, tile: Vector2i, source: String) -> bool:
	return bool(actor.get("has_work_target")) and str(actor.get("work_kind")) == "chop" \
		and str(actor.get("work_source")) == source and actor.get("work_tile") == tile
