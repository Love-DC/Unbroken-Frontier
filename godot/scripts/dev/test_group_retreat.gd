extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var _composed_map_path := false
var _last_visible_threat := Vector2i.ZERO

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

func finish() -> void:
	print("%s passed=%d total=%d" % ["UF_MAP_RETREAT_COMPOSED" if _composed_map_path else "UF_GROUP_RETREAT", passed, total])
	quit(0 if total == 13 and passed == total else 1)

func screen(w: Vector2) -> Vector2:
	return root.get_canvas_transform() * w

func box(a: Node2D, b: Node2D) -> void:
	var pa := screen(a.global_position)
	var pb := screen(b.global_position)
	var lower := Vector2(minf(pa.x, pb.x), minf(pa.y, pb.y)) - Vector2(18, 20)
	var upper := Vector2(maxf(pa.x, pb.x), maxf(pa.y, pb.y)) + Vector2(18, 20)
	await motion(lower, lower)
	await button(lower, MOUSE_BUTTON_LEFT, true)
	var last := lower
	for step in range(1, 8):
		var p := lower.lerp(upper, step / 7.0)
		await motion(p, last, true)
		last = p
	await button(upper, MOUSE_BUTTON_LEFT, false)
	await frames(3)

func run() -> void:
	_composed_map_path = "--uf-composed-threat" in OS.get_cmdline_user_args()
	if DisplayServer.get_name() != "X11" or Guard.exact_home("uf-retreat-red.") == "" \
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
	if not check(await menu_button("CreateColony"), "two-person colony loaded through actual menu"):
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
	await frames(95)
	var actors := game.get_node("Colonists")
	var a: Node2D = actors.get_child(0)
	var b: Node2D = actors.get_child(1)
	var ha: Vector2i = a.call("world_tile")
	var hb: Vector2i = b.call("world_tile")
	var colony: Object = game.call("colony_object")
	var target_monster := Vector2i(32767, 32767)
	var safe := Vector2i(32767, 32767)
	for dx in range(-8, 9):
		for dy in range(-8, 9):
			var at := ha + Vector2i(dx, dy)
			var da := absi(at.x - ha.x) + absi(at.y - ha.y)
			var db := absi(at.x - hb.x) + absi(at.y - hb.y)
			if da >= 6 and db >= 6 and da <= 8 and game.call("tile_state", at) == World.VISIBLE and game.call("is_tile_walkable", at):
				target_monster = at
				break
		if target_monster.x != 32767:
			break
	if target_monster.x == 32767:
		check(false, "controlled monster fixture has a visible stand outside auto-evade")
		finish()
		return
	var region := Vector2i(floori(target_monster.x / 32.0), floori(target_monster.y / 32.0))
	var threat: Dictionary = {"id": "corrupt:%d,%d" % [region.x, region.y], "rx": region.x, "ry": region.y,
		"x": target_monster.x, "y": target_monster.y, "hp": 48}
	var inserted: bool = colony.call("introduce_monster", threat)
	game.get("_frontier_runtime").call("tick", game, 1.0)
	var a_id := str(a.get("stable_id"))
	var b_id := str(b.get("stable_id"))
	if not check(inserted and game.call("toast_text") == "Corruption monster spotted"
			and game.call("combat_mode", a_id) == "" and game.call("combat_mode", b_id) == "",
			"controlled threat emits real warning before either resident auto-evades"):
		finish()
		return
	if _composed_map_path:
		var live: Dictionary = colony.call("monster_record", threat.id)
		_last_visible_threat = Vector2i(int(live.x), int(live.y))
		var canvas := await open_map()
		if not check(canvas != null and await rendered(canvas, _last_visible_threat, true),
				"the actual warning is followed by a visible red diamond in M"):
			finish()
			return
		var paths := [a.get("path_goal_tile"), b.get("path_goal_tile")]
		await click(map_point(canvas, _last_visible_threat))
		if not check(not hud.call("world_map_open")
				and World.world_pos_to_tile(game.call("camera_position")) == _last_visible_threat
				and [a.get("path_goal_tile"), b.get("path_goal_tile")] == paths,
				"clicking the diamond moves camera alone; map then closes"):
			finish()
			return
		await key(KEY_F)
	game.call("debug_move_camera", World.tile_center_world(ha))
	game.call("debug_set_camera_zoom", 2.4)
	await frames(8)
	var distances := -1
	for dx in range(-4, 5):
		for dy in range(-4, 5):
			var cell := ha + Vector2i(dx, dy)
			var wp := screen(World.tile_center_world(cell))
			if not Rect2(450, 250, 320, 260).has_point(wp):
				continue
			var hit: Dictionary = game.call("world_hit_at_screen", wp)
			if hit.get("kind") != "tile" or not bool(hit.get("visible", false)) or not bool(hit.get("walkable", false)):
				continue
			var da: Dictionary = game.call("_plan_direct", ha, cell, 2000)
			var db: Dictionary = game.call("_plan_direct", hb, cell, 2000)
			var score := absi(cell.x - target_monster.x) + absi(cell.y - target_monster.y)
			if score <= distances or not bool(da.get("ok", false)) or not bool(db.get("ok", false)):
				continue
			distances = score
			safe = cell
	if not check(safe.x != 32767, "same visible open retreat destination reachable to both"):
		finish()
		return
	await click(screen(a.global_position))
	await box(a, b)
	var group: Array = game.call("selected_colonist_ids")
	print("UF_RETREAT_BOX group=%s a=%s b=%s" % [group, screen(a.global_position), screen(b.global_position)])
	if not check(group.size() == 2 and group.has(a_id) and group.has(b_id), "real box selects both"):
		finish()
		return
	var retreat := hud.find_child("Combat_retreat", true, false) as Button
	if not check(retreat != null and retreat.is_visible_in_tree() and not retreat.disabled and retreat.text == "Retreat",
			"visible Retreat is actionable while both are selected; no single-colonist text"):
		finish()
		return
	await click(retreat.get_global_rect().get_center())
	check(game.call("combat_pending") == "retreat", "native button really arms tactical Retreat")
	await click(screen(World.tile_center_world(safe)), MOUSE_BUTTON_RIGHT)
	var am: String = game.call("combat_mode", a_id)
	var bm: String = game.call("combat_mode", b_id)
	print("UF_RETREAT_MODES A=%s B=%s last=%s" % [am, bm, game.call("toast_text")])
	if not check(am == "retreat" and bm == "retreat", "both selected residents receive the explicit retreat"):
		finish()
		return
	var goal_a: Vector2i = a.get("path_goal_tile")
	var goal_b: Vector2i = b.get("path_goal_tile")
	check(goal_a != goal_b and game.call("tile_state", goal_a) == World.VISIBLE
		and game.call("tile_state", goal_b) == World.VISIBLE, "both accepted orders get distinct visible destinations")
	if not _composed_map_path:
		# Controlled wall fixture: prove that a second, physically unreachable
		# selected colonist keeps their existing Hold order, not just its label.
		var resume := hud.find_child("Combat_release", true, false) as Button
		await click(resume.get_global_rect().get_center())
		await click(screen(b.global_position))
		if game.call("selected_colonist_ids") != [b_id]:
			check(false, "fixture selected only B to set its prior Hold order")
			finish()
			return
		var hold := hud.find_child("Combat_hold", true, false) as Button
		await click(hold.get_global_rect().get_center())
		await click(screen(World.tile_center_world(hb)), MOUSE_BUTTON_RIGHT)
		var old_goal: Vector2i = b.get("path_goal_tile")
		var old_mode: String = game.call("combat_mode", b_id)
		var walls: Array[String] = []
		for dx in range(-1, 2):
			for dy in range(-1, 2):
				if dx == 0 and dy == 0:
					continue
				var tile := hb + Vector2i(dx, dy)
				if not bool(game.call("is_tile_walkable", tile)):
					continue
				var wall: Dictionary = game.call("place_building", "wood_wall", tile)
				if bool(wall.get("ok", false)):
					walls.append(str(wall.id))
		await frames(5)
		var denied: Dictionary = game.call("_plan_direct", hb, safe, 2000)
		if not check(old_mode == "hold" and not walls.is_empty() and not bool(denied.get("ok", false)),
				"controlled walls make B unreachable with a previous real Hold order"):
			finish()
			return
		await box(a, b)
		if not check((game.call("selected_colonist_ids") as Array).size() == 2, "both still explicitly selected in controlled blocked variant"):
			finish()
			return
		await click(retreat.get_global_rect().get_center())
		await click(screen(World.tile_center_world(safe)), MOUSE_BUTTON_RIGHT)
		check(game.call("combat_mode", a_id) == "retreat" and game.call("combat_mode", b_id) == "hold"
			and b.get("path_goal_tile") == old_goal, "only the real successful order replaces mode; unreachable B keeps original Hold")
		for wall: String in walls:
			game.call("demolish_building", wall)
		await frames(5)
		await click(retreat.get_global_rect().get_center())
		await click(screen(World.tile_center_world(safe)), MOUSE_BUTTON_RIGHT)
		goal_a = a.get("path_goal_tile")
		goal_b = b.get("path_goal_tile")
	# Leave other automatic jobs off just until they have arrived, so the
	# test can separately observe positions and one normal dispatched job.
	var jobs: Array = preload("res://scripts/world/work_settings.gd").KNOWN_JOBS
	for id in [a_id, b_id]:
		for job in jobs:
			game.call("set_work_priority", id, str(job), 0)
	game.call("set_player_simulation_speed", 3.0)
	game.call("set_simulation_paused", false)
	var reached := false
	for i in 440:
		if a.call("world_tile") == goal_a and b.call("world_tile") == goal_b \
				and game.call("combat_mode", a_id) == "" and game.call("combat_mode", b_id) == "":
			reached = true
			break
		await process_frame
	if not check(reached, "real movement reaches both destinations and ends temporary combat control"):
		finish()
		return
	if _composed_map_path:
		game.call("set_simulation_paused", true)
		var live: Dictionary = colony.call("monster_record", threat.id)
		var live_tile := Vector2i(int(live.x), int(live.y))
		var canvas := await open_map()
		check(not game.call("monster_is_visible", live_tile) and canvas != null
			and not await rendered(canvas, _last_visible_threat, true),
			"actual retreat pulls both spotters out of sight and clears the previous diamond without a map command")
		await key(KEY_M)
		game.call("set_simulation_paused", false)
	# Ordinary work recovery fixture: choose a reachable visible ore cell
	# and let the existing automatic scheduler mine real output.
	var ore := Vector2i(32767, 32767)
	var before := 0
	for delta: Vector2i in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, 1)]:
		var tile := goal_a + delta
		if game.call("tile_state", tile) != World.VISIBLE or tile == goal_b:
			continue
		if bool(game.call("debug_set_surface_ore", tile, 1, 12)):
			ore = tile
			before = int((game.call("surface_ore_info", tile) as Dictionary).get("remaining", 0))
			break
	var returned := false
	if ore.x != 32767 and before > 0:
		game.call("set_work_priority", a_id, "mining", 4)
		for i in 500:
			var info: Dictionary = game.call("surface_ore_info", ore)
			if not info.is_empty() and int(info.get("remaining", 0)) < before:
				returned = true
				break
			await process_frame
	check(returned, "after both retire from combat, original automatic mining actually consumes ore")
	finish()
