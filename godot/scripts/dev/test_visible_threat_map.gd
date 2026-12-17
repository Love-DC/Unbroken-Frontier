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
	print("UF_MAP_VISIBLE_THREAT passed=%d total=%d" % [passed, total])
	quit(0 if total == 12 and passed == total else 1)

func open_map() -> Control:
	await key(KEY_M)
	await frames(14)
	return hud.find_child("MapCanvas", true, false) as Control

func map_point(canvas: Control, tile: Vector2i) -> Vector2:
	var rect: Rect2 = canvas.call("map_rect")
	var bounds: Rect2i = canvas.call("bounds")
	return canvas.get_global_rect().position + rect.position \
		+ (Vector2(tile - bounds.position) + Vector2(0.5, 0.5)) * rect.size / float(bounds.size.x)

func rendered(canvas: Control, tile: Vector2i, threat: bool) -> bool:
	await RenderingServer.frame_post_draw
	var photo := root.get_texture().get_image()
	var center := Vector2i(map_point(canvas, tile).round())
	for dy in range(-9, 10):
		for dx in range(-9, 10):
			var at := center + Vector2i(dx, dy)
			if not Rect2i(Vector2i.ZERO, photo.get_size()).has_point(at):
				continue
			var c := photo.get_pixelv(at)
			if threat and c.r > 0.83 and c.g > 0.22 and c.g < 0.47 and c.b > 0.24 and c.b < 0.50:
				return true
			if not threat and c.b > 0.90 and c.g > 0.77 and c.r > 0.39 and c.r < 0.58:
				return true
	return false

func insert_threat(colony: Object, id: String, at: Vector2i) -> bool:
	return bool(colony.call("introduce_monster", {"id": id, "rx": 0, "ry": 0,
		"x": at.x, "y": at.y, "hp": 48}))

func run() -> void:
	if DisplayServer.get_name() != "X11" or Guard.exact_home("uf-visible-map-threat.") == "" \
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
	if not check(await menu_button("CreateColony"), "official menu creates clean world"):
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
	hud.call("dismiss_guide")
	await frames(75)
	var actors := game.get_node("Colonists")
	var a: Node2D = actors.get_child(0)
	var b: Node2D = actors.get_child(1)
	var start_a := a.global_position
	var start_b := b.global_position
	var here: Vector2i = a.call("world_tile")
	var memory: Object = game.call("map_memory")
	var near := Vector2i(32767, 32767)
	var hidden := Vector2i(32767, 32767)
	for offset in [Vector2i(0, 4), Vector2i(-4, 0), Vector2i(4, 0), Vector2i(0, -4), Vector2i(3, 3), Vector2i(-3, -3)]:
		var at: Vector2i = here + offset
		if memory.call("get_state", at) == World.VISIBLE and game.call("is_tile_walkable", at) and at != b.call("world_tile"):
			near = at
			break
	for offset in [Vector2i(-17, -12), Vector2i(17, 12), Vector2i(-16, 12)]:
		var at: Vector2i = here + offset
		if memory.call("get_state", at) == World.UNEXPLORED:
			hidden = at
			break
	var canvas := await open_map()
	if not check(canvas != null and canvas.is_visible_in_tree() and near.x != 32767 and hidden.x != 32767,
			"real M opens map with genuine visible and unseen positions"):
		finish()
		return
	var colony: Object = game.call("colony_object")
	check((colony.call("living_monsters") as Array).is_empty() and not await rendered(canvas, near, true),
		"empty natural opening does not draw a threat")
	var id := "corrupt:0,0"
	var introduced := insert_threat(colony, id, hidden)
	await frames(3)
	check(introduced and not await rendered(canvas, hidden, true), "unexplored controlled monster does not render")
	colony.call("move_monster", id, near)
	await frames(3)
	if not check(await rendered(canvas, near, true) and game.call("monster_is_visible", near),
			"live monster crosses into existing vision and draws a red diamond"):
		finish()
		return
	var legend := hud.get("_map_legend") as Label
	check(legend.text.contains("Red diamond: visible threat")
		and not legend.get_global_rect().intersects(canvas.get_global_rect())
		and await rendered(canvas, b.call("world_tile"), false), "English narrow map preserves the existing cyan colonist and canvas")
	TranslationServer.set_locale("zh_CN")
	await frames(26)
	check(legend.text.contains("红色菱形：可见威胁") and await rendered(canvas, near, true)
		and not legend.get_global_rect().intersects(canvas.get_global_rect()), "Simplified Chinese narrow map stays readable and does not cover marker")
	# Existing map click must only visit the tile with the camera, never send
	# an attack or work order when clicking the new overlay.
	var old_paths := [a.get("path_goal_tile"), b.get("path_goal_tile")]
	await click(map_point(canvas, near))
	check(not hud.call("world_map_open") and World.world_pos_to_tile(game.call("camera_position")) == near
		and [a.get("path_goal_tile"), b.get("path_goal_tile")] == old_paths, "clicking the diamond still only visits with camera")
	canvas = await open_map()
	var far := near + Vector2i(-22, -22)
	game.call("teleport_colonist", 0, World.tile_center_world(far))
	game.call("teleport_colonist", 1, World.tile_center_world(far + Vector2i(1, 0)))
	game.get("fog").call("refresh_visible")
	await frames(4)
	check(memory.call("get_state", near) == World.EXPLORED and not await rendered(canvas, near, true),
		"already observed living monster leaves view: no last-seen diamond")
	game.call("teleport_colonist", 0, start_a)
	game.call("teleport_colonist", 1, start_b)
	game.get("fog").call("refresh_visible")
	await frames(4)
	var back := await rendered(canvas, near, true)
	for i in 4:
		game.call("strike_monster", id)
	await frames(4)
	check(back and (colony.call("living_monsters") as Array).is_empty() and not await rendered(canvas, near, true),
		"actual live marker returns in view and disappears when monster is dead")
	var in_previous := insert_threat(colony, "corrupt:1,0", near)
	await frames(4)
	var old_marker := in_previous and await rendered(canvas, near, true)
	var old_slot := str(game.call("session_slot"))
	var switched: bool = game.call("start_new_world", "map_threat_next")
	await frames(90)
	check(old_marker and switched and str(game.call("session_slot")) != old_slot and not hud.call("world_map_open"),
		"changing to another world invalidates the old live map binding")
	canvas = await open_map()
	check(canvas != null and canvas.is_visible_in_tree() and not await rendered(canvas, near, true),
		"reopening the next world map never reuses the old monster position")
	finish()
