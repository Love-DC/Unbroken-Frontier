extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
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
	print("UF_SINGLE_TIMBER_MARK %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_SINGLE_TIMBER_SETUP menu=%d world=%d eligible=%d" % [int(menu_ok), int(world_ok), int(eligible)])
	print("UF_SINGLE_TIMBER_MARK passed=%d total=%d" % [passed, total])
	quit(0 if total == 4 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-single-timber-mark")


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
				if found.size() == 2:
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
		game.call("select_colonist", 0)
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
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-single-timber-mark"]) \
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
	var settings: Object = game.call("work_settings_object")
	for worker in game.call("_living_ids"):
		game.call("set_work_priority", str(worker), "chopping", 0)
	var tiles: Array[Vector2i] = await natural_visible_timber(actor)
	eligible = not tiles.is_empty()
	if not eligible:
		finish()
		return
	var tile := tiles[0]
	var spec := {"kind": "tree", "tile": tile, "visible": true}
	var unknown := spec.duplicate()
	unknown["visible"] = false
	check(action(game.call("context_actions_for_target", unknown)).is_empty()
		and action(game.call("context_actions_for_target", spec)).get("label", "") == "Mark tree for priority (automatic chopping)",
		"a visible mature normal tree offers priority without leaking a fogged target")
	if tiles.size() > 1:
		game.call("mark_timber_rect", tiles[1], tiles[1], false)
	var before: Dictionary = (settings.get("timber_marks") as Dictionary).duplicate()
	var claims: Dictionary = game.call("work_claims")
	await open_tile(tile)
	var expected := before.duplicate()
	expected[tile] = true
	check(await click_option(ACTION, "Mark tree for priority (automatic chopping)") and settings.get("timber_marks") == expected
		and game.call("work_claims") == claims,
		"real right-click prioritizes one tree without changing active claims")
	await open_tile(tile)
	check(await click_option(ACTION, "Clear timber priority") and settings.get("timber_marks") == before
		and game.call("work_claims") == claims,
		"real clear removes only the selected mark without cancelling other work")
	var pending: Dictionary = game.call("context_actions_at_screen", screen(World.tile_center_world(tile)))
	game.call("mark_timber_rect", tile, tile, false)
	var stale: Dictionary = game.call("execute_context_action", ACTION)
	var stale_preserved: bool = not action(pending).is_empty() and not stale.get("ok", false) \
		and settings.get("timber_marks") == expected and game.call("work_claims") == claims
	var names_clear := await check_named_chop(tile, actor)
	check(stale_preserved and names_clear,
		"stale marks stay intact; visible tree explicitly offers and executes a named order")
	finish()


func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func check_named_chop(tile: Vector2i, actor: Node2D) -> bool:
	var actors := game.get_node("Colonists")
	if actors.get_child_count() < 2:
		return false
	var other := actors.get_child(1) as Node2D
	var aid := str(actor.get("stable_id"))
	var bid := str(other.get("stable_id"))
	var roster_a: Rect2 = hud.call("colonist_strip_button_rect", aid)
	var roster_b: Rect2 = hud.call("colonist_strip_button_rect", bid)
	await click(roster_a.get_center())
	await click(roster_b.get_center(), MOUSE_BUTTON_LEFT, true)
	TranslationServer.set_locale("zh_CN")
	var world := World.tile_center_world(tile)
	# Ordinary fog is unchanged. Place the real selected actor beyond the
	# viewport, while a nearby natural tree remains on its visible edge.
	var z := 3.0
	game.call("debug_set_camera_zoom", z)
	var viewport := root.get_visible_rect()
	var delta := (actor.global_position - world) * z
	var edge := viewport.get_center()
	if absf(delta.x) >= absf(delta.y):
		var pad := clampf(absf(delta.x) * 0.5, 3.0, 40.0)
		edge.x = pad if delta.x < 0 else viewport.size.x - pad
	else:
		var pad := clampf(absf(delta.y) * 0.5, 3.0, 40.0)
		edge = Vector2(610.0, pad if delta.y < 0 else viewport.size.y - pad)
	game.call("debug_move_camera", world + (viewport.get_center() - edge) / z)
	await frames(8)
	var position := screen(world)
	var actor_offscreen := not viewport.has_point(screen(actor.global_position))
	await click(position, MOUSE_BUTTON_RIGHT)
	var multiple: bool = bool(hud.call("context_menu_open")) and (game.call("selected_colonist_ids") as Array).size() == 2 \
		and _label_for("chop_tree").is_empty()
	await key(KEY_ESCAPE)
	await click(roster_a.get_center())
	await click(position, MOUSE_BUTTON_RIGHT)
	var colony: Object = game.call("colony_object")
	var member: Dictionary = colony.call("population_member", aid)
	var actor_name := str(member.get("name", aid))
	var advert := _label_for("chop_tree") == ("指派 %s 砍这棵树" % actor_name)
	var old_other := str(other.get("work_kind"))
	var clicked := await click_option("chop_tree", "指派 " + actor_name)
	var applied: bool = clicked and str(actor.get("work_source")) == "manual" \
		and str(actor.get("work_kind")) == "chop" and actor.get("work_tile") == tile \
		and str(other.get("work_kind")) == old_other
	print("UF_TREE_COMMAND_OWNER offscreen=%d multi=%d named=%d applied=%d" % [
		int(actor_offscreen), int(multiple), int(advert), int(applied)])
	return actor_offscreen and multiple and advert and applied


func _label_for(id: String) -> String:
	for row: Dictionary in hud.call("context_menu_actions"):
		if str(row.get("id", "")) == id:
			return str(row.get("label", ""))
	return ""

