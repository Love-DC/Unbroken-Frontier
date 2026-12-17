extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")
const Save := preload("res://scripts/world/world_save.gd")
const WITNESS := "user://frontier-loop.json"
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CURRENT := "Map: currently visible"
const LAST := "Map: last seen (not current)"
const UNKNOWN := "Map: unexplored"
var attempts := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, detail: String) -> bool:
	attempts += 1
	if not ok:
		failures += 1
		printerr("FAIL ", detail)
	return ok

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func click_button(node: Node, name: String) -> bool:
	var button := node.find_child(name, true, false) as BaseButton
	if not ck(button != null and button.is_visible_in_tree(), "click live " + name):
		return false
	var point := button.get_global_rect().get_center()
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.position = point
		ev.global_position = point
		ev.pressed = down
		Input.parse_input_event(ev)
		await frames(4)
	return true

func walk(world: Node, actor: Node, target: Vector2i) -> bool:
	if not await order_at(world, target, "move_to_tile"):
		return false
	for frame in 360:
		if frame % 90 == 0:
			print("WALK TRACE ",actor.world_tile()," → ",target," nav=",world.colonist_navigation_state(0)," sim=",world.simulation_time())
		if actor.world_tile() == target:
			return true
		await process_frame
	return false

func scout_step(world: Node, actor: Node, mem: Object) -> bool:
	var here: Vector2i = actor.world_tile()
	for offset in [Vector2i(6, -5), Vector2i(5, -5), Vector2i(3, -6), Vector2i(6, -2), Vector2i(3, -4)]:
		var target: Vector2i = here + offset
		if mem.is_visible(target) and world.find_path(here, target).ok:
			print("SCOUT WALK ", here, " → ", target)
			return await walk(world, actor, target)
	return false

func local_for(canvas: Control, tile: Vector2i) -> Vector2:
	var rect: Rect2 = canvas.call("map_rect")
	var box: Rect2i = canvas.call("bounds")
	return rect.position + (Vector2(tile - box.position) + Vector2(0.5, 0.5)) * rect.size / float(box.size.x)

func open_camera_map(world: Node, point: Vector2i) -> Control:
	var hud := world.get_node("HUD")
	world.pan_camera(Memory.tile_center_world(point) - world.camera_position())
	await frames(6)
	if not await click_button(hud, "MapButton"):
		return null
	return hud.find_child("MapCanvas", true, false) as Control

func popup_text(node: Node) -> String:
	if node is Label and node.is_visible_in_tree() and ("Iron vein" in node.text or "Copper vein" in node.text or "Berry bush" in node.text or node.text == UNKNOWN):
		return node.text
	for child in node.get_children(true):
		var found := popup_text(child)
		if not found.is_empty():
			return found
	return ""

func click_tile(canvas: Control, tile: Vector2i) -> void:
	var point := canvas.get_global_transform_with_canvas() * local_for(canvas, tile)
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.position = point
		ev.global_position = point
		ev.pressed = down
		Input.parse_input_event(ev)
		await frames(4)

func hover_at(canvas: Control, local: Vector2) -> void:
	var mouse: Vector2 = canvas.get_global_transform_with_canvas() * local
	root.warp_mouse(mouse)

func find_live_ore(mem: Object, initial: Dictionary) -> Variant:
	for tile in mem.remembered_ore_tiles():
		if not initial.has(Memory.key(tile)) and mem.is_visible(tile):
			var info: Dictionary = mem.get_remembered_ore(tile)
			if info.ore_remaining > 0 and info.ore_id in [1, 2]:
				return tile
	return null

func sample() -> void:
	TranslationServer.set_locale("en")
	change_scene_to_file(MENU)
	await frames(14)
	if not await click_button(current_scene, "ColoniesButton") or not await click_button(current_scene, "CreateColony"):
		return
	for _i in 160:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var world := current_scene
	if not ck(world != null and world.has_method("session_slot") and not world.load_failed(), "formal new colony successfully enters"):
		return
	var hud := world.get_node("HUD")
	if hud.call("guide_visible"):
		hud.call("dismiss_guide")
	var stream := world.get_node("ChunkStreamer")
	for _i in 300:
		if stream.is_chunk_active(Vector2i.ZERO):
			break
		await process_frame
	await frames(10)
	var mem: Object = world.map_memory()
	ck(root.size == Vector2i(900, 600), "requested playable window size")
	var berry := Vector2i(-1, -4)
	world.set_simulation_paused(true)
	if not await click_button(hud, "MapButton"):
		return
	var berry_canvas := hud.find_child("MapCanvas", true, false) as Control
	if not ck(berry_canvas != null and mem.is_visible(berry) and mem.get_remembered_plant(berry).get("species", 0) == 2, "naturally seen starting berry"):
		return
	hover_at(berry_canvas, local_for(berry_canvas, berry))
	await create_timer(1.1).timeout
	var native_berry := popup_text(root)
	print("NATIVE BERRY ", native_berry.replace("\n", " / "))
	ck(native_berry.contains(CURRENT) and native_berry.contains("Berry bush"), "native popup identifies current starting berry")
	await click_tile(berry_canvas, berry)
	ck(not hud.world_map_open() and world.camera_position().is_equal_approx(Memory.tile_center_world(berry)), "clicking the known berry closes map and puts the camera at its exact world center")
	world.set_simulation_paused(false)
	var initial: Dictionary = {}
	for key in mem.explored_keys():
		initial[key] = true
	var actor := world.get_node("Colonists").get_child(0)
	var origin: Vector2i = actor.world_tile()
	world.select_colonist(0)
	world.set_player_simulation_speed(3.0)
	var ore: Variant = null
	var walked := 0
	for _i in 16:
		if not await scout_step(world, actor, mem):
			break
		walked += 1
		await frames(3)
		var candidate: Variant = find_live_ore(mem, initial)
		if candidate is Vector2i and candidate.distance_to(origin) > 15.0:
			ore = candidate
			break
	if not ck(walked > 0 and ore is Vector2i and not initial.has(Memory.key(ore)),
			"normal starting scout actually reveals a new distant ore"):
		return
	var ore_info: Dictionary = mem.get_remembered_ore(ore)
	print("FRONTIER discovered ", ore, " ore=", ore_info, " real legs=", walked)
	if not ck(mem.is_visible(ore) and ore_info.ore_remaining > 1, "discovery is visible natural ore"):
		return
	world.set_simulation_paused(true)
	# Pan away before using the visible map cell to return the camera.
	var canvas := await open_camera_map(world, Vector2i.ZERO)
	if not ck(canvas != null and hud.world_map_open(), "actual map toggles from home camera"):
		return
	var click_at: Vector2 = canvas.get_global_transform_with_canvas() * local_for(canvas, ore)
	await click_at_point(click_at)
	if not ck(not hud.world_map_open() and world.camera_position().is_equal_approx(Memory.tile_center_world(ore)),
			"map click brings camera to the discovered natural deposit"):
		return
	if not ck(await order_at(world, ore, "mine"), "actual right-click context offers and accepts mining"):
		return
	world.set_simulation_paused(false)
	for _i in 650:
		if mem.get_remembered_ore(ore).get("ore_remaining", -1) < ore_info.ore_remaining:
			break
		await process_frame
	world.set_simulation_paused(true)
	var after: Dictionary = mem.get_remembered_ore(ore)
	print("FRONTIER mining ", after, " actor=", actor.world_tile(), " mode=", actor.get("work_kind"))
	if not ck(after.get("ore_remaining", 0) == ore_info.ore_remaining - 1 and after.get("ground_count", 0) >= 1,
			"actual selected miner removes one ore and creates a physical pile"):
		return
	var frontier: Vector2i = actor.world_tile()
	if not await click_button(hud, "Combat_hold"):
		return
	await click_at_point(root.get_canvas_transform() * Memory.tile_center_world(frontier), MOUSE_BUTTON_RIGHT)
	if not ck(world.combat_mode(world.selected_colonist_id()) == "hold" and actor.world_tile() == frontier \
			and str(actor.get("work_kind")) != "mine", "actor is stationary on the frontier: no mining order remains"):
		return
	world.pan_camera(Memory.tile_center_world(Vector2i.ZERO) - world.camera_position())
	await frames(8)
	print("FRONTIER stationary ", actor.world_tile(), " camera=", world.camera_position())
	var slot: String = world.session_slot()
	var path: String = Save.new(slot).save_path()
	await key_at(KEY_F5)
	if not ck(FileAccess.file_exists(path), "actual F5 wrote the active colony"):
		return
	var w := FileAccess.open(WITNESS, FileAccess.WRITE)
	if not ck(w != null, "isolated evidence file writable"):
		return
	w.store_string(JSON.stringify({"pid": OS.get_process_id(), "slot": slot, "hash": FileAccess.get_sha256(path),
		"ore":[ore.x,ore.y], "ore_id":after.ore_id, "remaining":after.ore_remaining, "pile":after.ground_count,
		"actor":[actor.world_tile().x,actor.world_tile().y]}))
	w.close()

func click_at_point(point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	root.push_input(motion, true)
	await frames(2)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = point
		e.button_index = button
		e.pressed = down
		root.push_input(e, true)
		await frames(3)

func order_at(world: Node, tile: Vector2i, action: String) -> bool:
	if action == "move_to_tile":
		world.pan_camera(Memory.tile_center_world(tile) - world.camera_position())
		await frames(6)
	var screen: Vector2 = root.get_canvas_transform() * Memory.tile_center_world(tile)
	root.warp_mouse(screen)
	await frames(5)
	print("HIT ",world.world_hit_at_screen(screen), " overlay=", root.gui_get_hovered_control())
	await click_at_point(screen, MOUSE_BUTTON_RIGHT)
	var hud := world.get_node("HUD")
	var rows: Array = hud.context_menu_actions()
	if action == "move_to_tile" and rows.is_empty():
		print("NAV ", world.colonist_navigation_state(0))
		return world.colonist_navigation_state(0).get("path_goal_tile") == tile
	for i in rows.size():
		if rows[i].get("id") == action:
			await click_at_point(hud.context_menu_row_rect(i).get_center())
			return true
	print("ORDER MISSING ", action, " at ", tile, " pos=", screen, " rows=", rows)
	return false

func key_at(key: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = key
		e.pressed = down
		root.push_input(e, true)
		await frames(2)

func verify_load() -> void:
	TranslationServer.set_locale("en")
	var w = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
	if not ck(w is Dictionary and w.pid != OS.get_process_id(), "independent process provided original witness"):
		return
	var path: String = Save.new(w.slot).save_path()
	if not ck(FileAccess.get_sha256(path) == w.hash, "real slot SHA matches created save"):
		return
	change_scene_to_file(MENU)
	await frames(15)
	if not await click_button(current_scene, "ColoniesButton") or not await click_button(current_scene, "Load_" + w.slot):
		return
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var world := current_scene
	if not ck(world.has_method("session_slot") and world.session_slot() == w.slot and not world.load_failed(), "actual Continue loads the same colony"):
		return
	world.set_simulation_paused(true)
	await frames(20)
	var actor := world.get_node("Colonists").get_child(0)
	var ore := Vector2i(w.ore[0],w.ore[1])
	var mem: Object = world.map_memory()
	for _i in 520:
		if not world.actor_location_restore_pending():
			break
		await process_frame
	ck(not world.actor_location_restore_pending(), "independent Continue completed position readiness")
	var actual: Dictionary = mem.get_remembered_ore(ore)
	print("FRONTIER cold ", ore, " state=", mem.get_state(ore), " observation=", actual, " actor=", actor.world_tile())
	ck(actor.world_tile() == Vector2i(w.actor[0],w.actor[1]), "player's frontier colonist position persists")
	ck(mem.is_explored(ore) and actual.get("ore_id") == int(w.ore_id) and actual.get("ore_remaining") == int(w.remaining) 		and actual.get("ground_count") == int(w.pile), "map observation and mined physical pile persist")
	var canvas := await open_camera_map(world, ore)
	if not ck(canvas != null, "map opens again on cold Continue"):
		return
	hover_at(canvas, local_for(canvas, ore))
	await create_timer(0.9).timeout
	ck(not popup_text(root).is_empty(), "actual post-restart map tooltip identifies remembered ore")
	ck(FileAccess.get_sha256(path) == w.hash, "Continue and browsing leave saved root unchanged")

func run() -> void:
	var home := Guard.exact_home("uf-frontier-loop.")
	var app := ProjectSettings.globalize_path("user://").trim_suffix("/")
	var load_mode := OS.get_environment("UF_FRONTIER_LOAD") == "1"
	if home.is_empty() or DisplayServer.get_name() != "X11" 			or OS.get_environment("UF_FRONTIER_QA_USER_DIR") != app or not Guard.safe_tree(app) 			or FileAccess.file_exists(WITNESS) != load_mode or DirAccess.dir_exists_absolute("user://saves") != load_mode:
		printerr("FRONTIER-LOOP refuses non-disposable rendered profile")
		quit(2)
		return
	if load_mode:
		await verify_load()
	else:
		await sample()
	print("FRONTIER-LOOP %s %d/%d" % ["cold" if load_mode else "writer", attempts - failures, attempts])
	quit(1 if failures else 0)
