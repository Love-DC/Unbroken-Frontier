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
	print("UF_BED_BLOCK_REASON %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_BED_BLOCK_REASON passed=%d total=%d" % [passed, total])
	quit(0 if total == 6 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-bed-block-reason")


func screen(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func open_tile(origin: Vector2i, expected_bed: String = "", expect_fog := false) -> bool:
	var world := World.tile_center_world(origin)
	game.call("debug_move_camera", world)
	await frames(4)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (screen(world) - aim) / zoom)
	await frames(4)
	for offset in [Vector2(6, 0), Vector2(6, 6), Vector2(6, -6), Vector2.ZERO,
			Vector2(-6, 0), Vector2(-6, 6), Vector2(-6, -6)]:
		var at := screen(world + offset)
		var hit: Dictionary = game.call("world_hit_at_screen", at)
		if expect_fog:
			if hit.get("visible", false) or hit.get("tile") != origin:
				continue
		elif not hit.get("visible", false) or hit.get("kind") != "building" or hit.get("id") != expected_bed:
			continue
		await click(at, MOUSE_BUTTON_RIGHT)
		return true
	return false


func click_option(action: String, title_prefix: String, bed_id: String) -> bool:
	var actions: Array = hud.call("context_menu_actions")
	for i in actions.size():
		if str(actions[i].get("id", "")) != action or str(actions[i].get("building_id", "")) != bed_id:
			continue
		var entry := hud.find_child("Action_" + action, true, false) as Button
		if entry == null or not entry.is_visible_in_tree() or not entry.text.contains(title_prefix):
			return false
		await click((hud.call("context_menu_row_rect", i) as Rect2).get_center())
		return true
	return false


const OCCUPIED := "Another resident is using this bed"
const RESTED := "This resident is well rested and does not need to rest yet"
const HUNGRY := "This resident needs to eat before resting"

func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-bed-block-reason"]) \
			or not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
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
	for frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	game.call("set_simulation_paused", true)
	await frames(45)
	var residents := game.get_node("Colonists")
	var actor := residents.get_child(0) as Node2D
	var blocker := residents.get_child(1) as Node2D
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var id := str(actor.get("stable_id"))
	var blocker_start := blocker.global_position
	var origin := find_bed(colony, here, blocker.call("world_tile"))
	var bed_id := place(colony, "wood_bed", origin)
	if origin == BAD or bed_id.is_empty():
		finish()
		return
	game.call("select_colonist", 0)
	colony.call("set_energy_value", id, 100.0)
	colony.call("set_food_value", id, 100.0)
	var hit_rested := await open_tile(origin, bed_id)
	if not check(hit_rested and (hud.call("context_menu_notes") as Array).has(tr(RESTED))
			and not has_action("rest_at_bed") and game.call("selected_colonist_id") == id,
		"the exact bed menu explains sufficient energy without offering a rest trip"):
		finish()
		return
	hud.call("close_context_menu")
	colony.call("set_energy_value", id, 70.0)
	colony.call("set_food_value", id, 0.0)
	var hit_hungry := await open_tile(origin, bed_id)
	if not check(hit_hungry and (hud.call("context_menu_notes") as Array).has(HUNGRY)
			and not has_action("rest_at_bed") and game.call("selected_colonist_id") == id,
		"right click hit the exact completed bed and explains that the tired resident needs food first"):
		finish()
		return
	hud.call("close_context_menu")
	colony.call("set_food_value", id, 100.0)
	blocker.call("stop")
	# Still the same bed tile, but its east side is no longer covered by B's
	# colonist hit rectangle. open_tile insists that the pointer hits bed_id.
	blocker.global_position = World.tile_center_world(origin) + Vector2(-6, 0)
	var hit_occupied := await open_tile(origin, bed_id)
	if not check(hit_occupied and blocker.call("world_tile") == origin
			and (hud.call("context_menu_notes") as Array).has(OCCUPIED)
			and not has_action("rest_at_bed") and game.call("selected_colonist_id") == id,
		"right click hit the bed ID rather than the blocker sprite; visibly occupied bed is explained"):
		finish()
		return
	hud.call("close_context_menu")
	blocker.global_position = blocker_start
	var fog: Object = game.get("fog")
	var old_radius := int(fog.get("vision_radius"))
	fog.call("set_circle_radius", 1)
	fog.call("refresh_visible")
	var hit_dark := await open_tile(origin, "", true)
	var hidden_notes: Array = hud.call("context_menu_notes")
	var fog_ok: bool = hit_dark and game.call("tile_state", origin) != World.VISIBLE \
		and not hidden_notes.has(OCCUPIED) and not hidden_notes.has(HUNGRY) \
		and not hidden_notes.has(tr(RESTED)) and not has_action("rest_at_bed")
	hud.call("close_context_menu")
	fog.call("set_circle_radius", old_radius)
	fog.call("refresh_visible")
	if not check(fog_ok, "the same player's now dark bed shows no occupancy, hunger, or rest action"):
		finish()
		return
	var hit_clear := await open_tile(origin, bed_id)
	var available := hit_clear and not (hud.call("context_menu_notes") as Array).has(OCCUPIED) \
		and not (hud.call("context_menu_notes") as Array).has(HUNGRY) and has_action("rest_at_bed")
	var clicked := await click_option("rest_at_bed", "Rest in this bed", bed_id)
	if not check(available and clicked and game.call("selected_colonist_id") == id,
		"when unblocked the actual original rest button applies to the exact bed ID"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for frame in 1000:
		if bool(actor.get("is_resting")) and actor.call("world_tile") == origin:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	check(bool(actor.get("is_resting")) and actor.call("world_tile") == origin
		and game.call("selected_colonist_id") == id,
		"the actual selected resident walked to and rested in the same bed")
	finish()


const BAD := Vector2i(32767, 32767)


func find_bed(colony: Object, here: Vector2i, blocker_tile: Vector2i) -> Vector2i:
	for dx in range(-5, 6):
		for dy in range(-5, 6):
			var tile := here + Vector2i(dx, dy)
			var dist := absi(dx) + absi(dy)
			if dist < 3 or dist > 5 or tile.distance_to(blocker_tile) <= 1.0 \
					or game.call("tile_state", tile) != World.VISIBLE:
				continue
			if not bool(colony.call("can_place", "wood_bed", tile).get("ok", false)):
				continue
			var path: Dictionary = game.call("_plan_direct", here, tile, 256)
			if path.get("ok", false) and not (path.get("path", []) as Array).is_empty():
				return tile
	return BAD


func place(colony: Object, kind: String, tile: Vector2i) -> String:
	if tile == BAD:
		return ""
	var result: Dictionary = colony.call("place_building", kind, tile)
	return str(result.get("id", "")) if result.get("ok", false) else ""


func has_action(id: String) -> bool:
	for row: Dictionary in hud.call("context_menu_actions"):
		if row.get("id", "") == id:
			return true
	return false