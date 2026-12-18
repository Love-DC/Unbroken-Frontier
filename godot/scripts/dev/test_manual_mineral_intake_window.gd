extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Work := preload("res://scripts/world/work_settings.gd")
const ArchitectInput := preload("res://scripts/dev/architect_input.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const LOG := "wood.log"
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var menu_ok := false
var world_ok := false
var eligible := false
var witness_step := 0

func announce(step: int) -> void:
	witness_step = step
	print("MANUAL_MINERAL_INTAKE_GATE step=%d" % step)

const IRON := "ore.iron"
const ORE := Vector2i(2, 3)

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
	print("MANUAL_MINERAL_INTAKE %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("MANUAL_MINERAL_INTAKE_SETUP menu=%d world=%d eligible=%d" % [int(menu_ok), int(world_ok), int(eligible)])
	print("MANUAL_MINERAL_INTAKE_PREFLIGHT step=%d" % witness_step)
	print("UF_MANUAL_MINERAL_INTAKE passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-manual-mineral-intake")


func screen(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func aim_world(world: Vector2) -> void:
	game.call("debug_move_camera", world)
	await frames(4)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (screen(world) - aim) / zoom)
	await frames(4)


func open_tile(origin: Vector2i) -> void:
	var world := World.tile_center_world(origin)
	await aim_world(world)
	await click(screen(world), MOUSE_BUTTON_RIGHT)





func click_option(action: String, title_prefix: String) -> bool:
	var actions: Array = hud.call("context_menu_actions")
	for i in actions.size():
		if str(actions[i].get("id", "")) != action:
			continue
		var entry := hud.find_child("Action_" + action, true, false) as Button
		if entry == null or not entry.is_visible_in_tree() or not entry.text.contains(title_prefix):
			return false
		await click((hud.call("context_menu_row_rect", i) as Rect2).get_center())
		return true
	return false


func natural_visible_timber(actor: Node2D) -> Array[Vector2i]:
	var found: Array[Vector2i] = []
	for scout_turn in 5:
		var nearest := Vector2i(32767, 32767)
		var nearest_dist := INF
		var here: Vector2i = actor.call("world_tile")
		for tile: Vector2i in game.call("debug_active_tree_tiles"):
			var distance := Vector2(here).distance_to(Vector2(tile))
			if distance < nearest_dist:
				nearest = tile
				nearest_dist = distance
			if distance > 9.0 or (game.call("_single_timber_priority_offer", tile) as Dictionary).is_empty():
				continue
			var path: Dictionary = game.call("_plan_adjacent", here, tile, 6, 2000)
			if not bool(path.get("ok", false)):
				continue
			game.call("debug_move_camera", World.tile_center_world(tile))
			await frames(5)
			var hit: Dictionary = game.call("world_hit_at_screen", screen(World.tile_center_world(tile)))
			if hit.get("kind") == "tree" and hit.get("tile") == tile:
				found.append(tile)
				if found.size() == 1:
					return found
		if not found.is_empty() or nearest.x == 32767:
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
	announce(0)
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
	var colony: Object = game.call("colony_object")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2 or not bool(game.call("is_mineable_ore", ORE)):
		finish()
		return
	announce(1)
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	if actor == null:
		finish()
		return
	for resident in ids:
		for job in Work.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
	var tile := depot_site(colony)
	if tile.x == 32767:
		finish()
		return
	await press_key(KEY_B)
	var entry := await ArchitectInput.find_row(game, Buildings.TYPE_MINERAL_DEPOT, press_key)
	if entry < 0:
		finish()
		return
	await ArchitectInput.choose(game, entry, press_key)
	if str((game.call("architect_status") as Dictionary).get("state", "")) != "placing":
		finish()
		return
	await aim_world(World.tile_center_world(tile))
	await click(screen(World.tile_center_world(tile)))
	var depot := str((game.call("architect_status") as Dictionary).get("last_placed_id", ""))
	if depot.is_empty() or str((game.call("building_at", tile) as Dictionary).get("id", "")) != depot:
		finish()
		return
	await press_key(KEY_B)
	announce(2)
	await aim_world(actor.global_position)
	await click(screen(actor.global_position))
	var founder := str(actor.get("stable_id"))
	if str(game.call("selected_colonist_id")) != founder:
		finish()
		return
	var trees: Array[Vector2i] = await natural_visible_timber(actor)
	eligible = not trees.is_empty()
	if not eligible:
		finish()
		return
	await open_tile(trees[0])
	if not await click_option("single_timber_priority", "Prioritize timber"):
		finish()
		return
	for job: String in ["chopping", "hauling", "construction"]:
		game.call("set_work_priority", founder, job, 4)
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	for tick in 4500:
		if bool(colony.call("is_complete", depot)):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not check(bool(colony.call("is_complete", depot)) and int(colony.call("storage_total", depot, IRON)) == 0
		and int(game.call("ground_item_count", ORE, IRON)) == 0
		and int((game.call("surface_ore_info", ORE) as Dictionary).get("remaining", 0)) > 0,
		"the normal fresh colony builds a previously empty mineral depot using natural timber and sees its first iron vein"):
		finish()
		return
	announce(3)
	for job: String in ["chopping", "hauling", "construction"]:
		game.call("set_work_priority", founder, job, 0)
	await aim_world(actor.global_position)
	await click(screen(actor.global_position))
	if str(game.call("selected_colonist_id")) != founder:
		finish()
		return
	if not (colony.call("cargo_of", founder) as Dictionary).is_empty():
		await press_key(KEY_G)
	if not (colony.call("cargo_of", founder) as Dictionary).is_empty():
		finish()
		return
	var original := int((game.call("surface_ore_info", ORE) as Dictionary).get("remaining", 0))
	await open_tile(ORE)
	if not await click_option("mine", "Mine"):
		finish()
		return
	var ore_key := "mine:%d,%d" % [ORE.x, ORE.y]
	var scheduler: Object = game.get("scheduler")
	var own_mine: bool = str(scheduler.call("owner_of", ore_key)) == founder
	game.call("set_simulation_paused", false)
	for tick in 1000:
		if int(game.call("ground_item_count", ORE, IRON)) == original:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not check(own_mine and original > 0 and int(game.call("ground_item_count", ORE, IRON)) == original
		and str(scheduler.call("owner_of", ore_key)).is_empty(),
		"a real mouse mining order extracts the natural vein into exactly the measured same-site iron pile"):
		finish()
		return
	announce(4)
	await open_tile(ORE)
	if not await click_option("pickup", "Pick up"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for tick in 900:
		if int((colony.call("cargo_of", founder) as Dictionary).get("count", 0)) == original:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var on_back: Dictionary = colony.call("cargo_of", founder)
	if not check(str(on_back.get("item_type_id", "")) == IRON and int(on_back.get("count", 0)) == original
		and not str(on_back.get("cargo_id", "")).is_empty() and int(game.call("ground_item_count", ORE, IRON)) == 0,
		"the very same resident takes that exact natural iron stack into durable cargo"):
		finish()
		return
	announce(5)
	await open_tile(tile)
	if not check(await click_option("store_carried_ore", "Store %d × " % original)
		and str(actor.get("work_source")) == "manual" and str(actor.get("work_building_id")) == depot
		and (colony.call("cargo_of", founder) as Dictionary) == on_back
		and int(colony.call("storage_total", depot, IRON)) == 0,
		"right click sends the selected loaded resident to this particular depot while auto hauling stays off"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for tick in 1100:
		if int(colony.call("storage_total", depot, IRON)) == original:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	check(int(colony.call("storage_total", depot, IRON)) == original
		and (colony.call("cargo_of", founder) as Dictionary).is_empty()
		and actor.call("world_tile") == colony.call("building_interact_tile", depot)
		and str(scheduler.call("owner_of", "pantry:store:" + founder)).is_empty()
		and int(game.call("work_priority_of", founder, "hauling")) == 0,
		"the resident reaches the depot and moves the exact real iron into it without automation")
	finish()


func depot_site(colony: Object) -> Vector2i:
	for d in range(2, 6):
		for y in range(-d, d + 1):
			for x in range(-d, d + 1):
				if maxi(absi(x), absi(y)) != d:
					continue
				var at := ORE + Vector2i(x, y)
				if int(game.call("tile_state", at)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.RIGHT)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.DOWN)) != World.VISIBLE:
					continue
				if game.call("_colonist_on_tile", at) != null or game.call("_colonist_on_tile", at + Vector2i.RIGHT) != null:
					continue
				if bool((colony.call("can_place", Buildings.TYPE_MINERAL_DEPOT, at) as Dictionary).get("ok", false)):
					return at
	return Vector2i(32767, 32767)


func press_key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame
