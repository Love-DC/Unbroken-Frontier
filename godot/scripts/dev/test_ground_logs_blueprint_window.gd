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
	print("GROUND_LOG_BLUEPRINT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("GROUND_LOG_BLUEPRINT_SETUP menu=%d world=%d eligible=%d" % [int(menu_ok), int(world_ok), int(eligible)])
	print("GROUND_LOG_BLUEPRINT_PREFLIGHT site=%d picker=%d placed=%d" % [int(witness_step >= 2), int(witness_step >= 5), int(witness_step >= 6)])
	print("UF_GROUND_LOG_BLUEPRINT passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-ground-log-blueprint")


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
	var id := str(actor.get("stable_id"))
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var other := str(ids[1]) if str(ids[0]) == id else str(ids[0])
	var colony: Object = game.call("colony_object")
	var member: Dictionary = colony.call("population_member", id)
	var expected_chop := tr("Assign %s to chop this tree") % str(member.get("name", id))
	var scheduler: Object = game.get("scheduler")
	for resident in ids:
		for job in Work.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
	game.call("debug_move_camera", actor.global_position)
	await frames(10)
	await click(screen(actor.global_position))
	if str(game.call("selected_colonist_id")) != id:
		finish()
		return
	var trees: Array[Vector2i] = await natural_visible_timber(actor)
	eligible = not trees.is_empty()
	if not eligible:
		finish()
		return
	var source: Vector2i = trees[0]
	await open_tile(source)
	if not await click_option("chop_tree", expected_chop, true):
		finish()
		return
	game.call("set_simulation_paused", false)
	for frame in 1300:
		if int(game.call("ground_item_count", source, LOG)) >= 2:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var count := int(game.call("ground_item_count", source, LOG))
	if not check(count >= 2 and (colony.call("storage_ids") as Array).is_empty()
		and (colony.call("cargo_of", id) as Dictionary).is_empty(),
		"an ordinary named axe job produces real natural ground logs before there is any storage"):
		finish()
		return
	witness_step = 1
	var site_tile := legal_site(colony, source)
	if site_tile.x == 32767:
		finish()
		return
	witness_step = 2
	# Use the same normal Architect keyboard navigation already exercised
	# by the first-day Windows sequence; the building itself is still placed
	# by a real mouse click on the projected world tile.
	await press_key(KEY_B)
	var pick := await ArchitectInput.find_row(game, Buildings.TYPE_WOOD_WALL, press_key)
	if pick < 0:
		finish()
		return
	await ArchitectInput.choose(game, pick, press_key)
	var choosing: Dictionary = game.call("architect_status")
	if str(choosing.get("type_id", "")) != Buildings.TYPE_WOOD_WALL or str(choosing.get("state", "")) != "placing":
		finish()
		return
	witness_step = 5
	await aim_world(World.tile_center_world(site_tile))
	await click(screen(World.tile_center_world(site_tile)))
	var site := str((game.call("architect_status") as Dictionary).get("last_placed_id", ""))
	var found: Dictionary = game.call("building_at", site_tile)
	if site.is_empty() or str(found.get("id", "")) != site or str(found.get("state", "")) != "blueprint":
		finish()
		return
	witness_step = 6
	await press_key(KEY_B)
	game.call("set_work_priority", id, "hauling", 4)
	# Both can haul under the normal shared profile; only A is explicitly picked.
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await click(screen(actor.global_position))
	var key := "haul:%s:pickup:%s" % [site, LOG]
	var ground: String = game.call("_ground_pickup_key", source)
	await open_tile(site_tile)
	if not check(await click_option("fetch_blueprint_logs", "Fetch 2 logs from the ground")
		and str(actor.get("work_kind")) == "haul_fetch" and actor.get("work_tile") == source,
		"game menu names the exact ground type and puts the selected resident on the first leg"):
		finish()
		return
	var contested: Dictionary = game.call("pickup_from_tile", other, source, 1, LOG)
	if not check(str(scheduler.call("owner_of", key)) == id and str(scheduler.call("owner_of", ground)) == id
		and not bool(contested.get("ok", false)) and (colony.call("cargo_of", other) as Dictionary).is_empty()
		and int(game.call("ground_item_count", source, LOG)) == count,
		"dispatch reserves both real identities for A, cannot pull the same raw logs for B, and does not deduct instantly"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var carried := false
	for frame in 1500:
		var cargo: Dictionary = colony.call("cargo_of", id)
		if str(cargo.get("item_type_id", "")) == LOG and int(cargo.get("count", 0)) == 2 \
				and str(actor.get("work_kind")) == "haul":
			carried = true
			break
		await process_frame
	if not check(carried and int(game.call("ground_item_count", source, LOG)) == count - 2
		and str(scheduler.call("owner_of", key)) == id and str(scheduler.call("owner_of", ground)).is_empty(),
		"A really takes exactly two logs and relinquishes the source while keeping the same destination trip"):
		finish()
		return
	for frame in 1500:
		if int((colony.call("delivered_of", site) as Dictionary).get(LOG, 0)) == 2:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	check(int((colony.call("delivered_of", site) as Dictionary).get(LOG, 0)) == 2
		and (colony.call("cargo_of", id) as Dictionary).is_empty() and (colony.call("cargo_of", other) as Dictionary).is_empty()
		and int(game.call("ground_item_count", source, LOG)) == count - 2
		and str(scheduler.call("owner_of", key)).is_empty(),
		"A alone actually delivers two real logs into the same player-built blueprint; all original units are conserved")
	finish()

func legal_site(colony: Object, source: Vector2i) -> Vector2i:
	for radius in range(2, 5):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := source + Vector2i(x, y)
				if int(game.call("tile_state", tile)) == World.VISIBLE \
						and game.call("_colonist_on_tile", tile) == null \
						and bool((colony.call("can_place", Buildings.TYPE_WOOD_WALL, tile) as Dictionary).get("ok", false)) \
						and bool((game.call("_blueprint_log_visible_plan", source, tile) as Dictionary).get("ok", false)):
					return tile
	return Vector2i(32767, 32767)

func press_key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame
