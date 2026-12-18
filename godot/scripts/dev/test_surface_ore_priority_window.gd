extends SceneTree

## Normal world, placed surface-ore fixture and real Architect drag, mining and erasing.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Ore := preload("res://scripts/world/surface_ore.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var stage := "setup"


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("SURFACE_ORE_PRIORITY %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_SURFACE_ORE_PRIORITY_STAGE %s" % stage)
	print("UF_SURFACE_ORE_PRIORITY passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 5 else 1)


func click_node(name: String, tree: Node) -> bool:
	var target := tree.find_child(name, true, false) as Button
	if target == null or not target.is_visible_in_tree() or target.disabled:
		return false
	var pos := target.get_global_rect().get_center()
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event, true)
		await process_frame
	return true


func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func point(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)


func mouse(pos: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, additive: bool = false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	root.push_input(motion, true)
	await process_frame
	for held in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = which
		event.shift_pressed = additive
		event.button_mask = (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if held else 0
		event.pressed = held
		root.push_input(event, true)
		await process_frame


func choose_actor(actor: Node2D, id: String) -> bool:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position)
	return str(game.call("selected_colonist_id")) == id


func open_site(tile: Vector2i) -> Array:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(8)
	await mouse(point(tile), MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-surface-ore-priority.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-surface-ore-priority-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()




func clean_ore_cell(tile: Vector2i) -> bool:
	return game.call("tile_state", tile) == World.VISIBLE \
		and bool(game.call("is_tile_walkable", tile)) and not bool(game.call("_painted_vein_at", tile)) \
		and (game.call("building_at", tile) as Dictionary).is_empty()


func drag_cells(first: Vector2i, last: Vector2i) -> void:
	# push_input need not update global mouse state; deliver both endpoints in
	# the same frame to the real world drag handler, not to a designation API.
	for held in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point(first if held else last)
		event.global_position = event.position
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
		event.pressed = held
		root.push_input(event, true)
	await frames(2)


func wait_visible_button(name: String) -> bool:
	# Architect's HUD builds mouse controls on its 0.25-second refresh, not
	# synchronously during the B key event.
	for frame in range(45):
		var button := hud.find_child(name, true, false) as Button
		if is_instance_valid(button) and button.is_visible_in_tree() and not button.disabled:
			return true
		await process_frame
	return false


func use_zone_button(name: String) -> bool:
	await key(KEY_B)
	if not await wait_visible_button("Category_zones") or not await click_node("Category_zones", hud):
		return false
	if stage == "baseline":
		stage = "category"
	if not await wait_visible_button(name) or not await click_node(name, hud):
		return false
	var overlay: Object = game.get("_berry_overlay")
	var entered := is_instance_valid(overlay) and bool(overlay.get("active")) and bool(overlay.get("surface_ore"))
	if entered and stage == "category":
		stage = "tool"
	return entered


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("CreateColony", current_scene):
		finish()
		return
	for frame in range(250):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(125)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var first_id := str(ids[0])
	var second_id := str(ids[1])
	var actor: Node2D = game.call("_colonist_by_id", first_id)
	var other: Node2D = game.call("_colonist_by_id", second_id)
	var here: Vector2i = actor.call("world_tile")
	var other_tile: Vector2i = other.call("world_tile")
	var copy: Dictionary = game.call("duplicate_work_profile", game.call("work_profile_of", second_id))
	if not bool(copy.get("ok", false)) or not bool((game.call("assign_work_profile", [second_id], copy.id) as Dictionary).get("ok", false)):
		finish()
		return
	for id in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(id), str(job), 1 if str(id) == first_id and job == Settings.JOB_MINING else 0)
	for resident in [actor, other]:
		game.call("_release_auto", resident)
		resident.call("stop")
	var near := Vector2i(32767, 32767)
	var far := near
	var far2 := near
	for direction in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]:
		var step: Vector2i = direction
		var a := here + step
		var b := here + step * 4
		var c := b + Vector2i(-step.y, step.x)
		if a != other_tile and b != other_tile and c != other_tile and clean_ore_cell(a) and clean_ore_cell(b) and clean_ore_cell(c):
			near = a
			far = b
			far2 = c
			break
	if near.x == 32767:
		finish()
		return
	for tile in [near, far, far2]:
		var cell: Vector2i = tile
		if not bool(game.call("debug_set_surface_ore", cell, Ore.ORE_IRON, 2)):
			finish()
			return
	var fog: Object = game.get("fog")
	fog.call("refresh_visible")
	game.call("_dispatch_pass")
	var ordinary: Vector2i = actor.get("work_tile")
	if not ck(actor.get("work_kind") == "mine" and here.distance_squared_to(ordinary) < here.distance_squared_to(far),
		"the existing no-mark dispatcher chooses a genuinely nearer surface ore"):
		finish()
		return
	stage = "baseline"
	game.call("_release_auto", actor)
	actor.call("stop")
	if not await use_zone_button("MarkSurfaceOrePriority"):
		finish()
		return
	game.call("debug_move_camera", World.tile_center_world(far))
	await frames(8)
	await drag_cells(far, far2)
	stage = "drag_sent"
	var settings: Object = game.get("work_settings")
	var marks: Dictionary = settings.get("surface_ore_marks")
	if not ck(marks.size() == 2 and marks.has(far) and marks.has(far2) and not marks.has(ordinary),
		"actual zone rectangle marks only the distant live ore pair"):
		finish()
		return
	stage = "marks"
	var saved: Dictionary = settings.call("serialize")
	var reread := Settings.new()
	var legacy := Settings.new()
	var preexisting := saved.duplicate(true)
	preexisting.erase("surface_ore_marks")
	if not ck(reread.deserialize(saved) and reread.surface_ore_marks == marks
		and legacy.deserialize(preexisting) and legacy.surface_ore_marks.is_empty(),
		"single optional map preference round-trips and remains off for older payloads"):
		finish()
		return
	game.call("_dispatch_pass")
	var assigned: Vector2i = actor.get("work_tile")
	var scheduler: Object = game.get("scheduler")
	var claim := "mine:%d,%d" % [assigned.x, assigned.y]
	if not marks.has(assigned) or actor.get("work_kind") != "mine" \
			or str(scheduler.call("owner_of", claim)) != first_id:
		finish()
		return
	stage = "assigned"
	if not await use_zone_button("ClearSurfaceOrePriority"):
		finish()
		return
	await drag_cells(assigned, assigned)
	if not ck(not (settings.get("surface_ore_marks") as Dictionary).has(assigned)
		and str(scheduler.call("owner_of", claim)) == first_id and actor.get("work_tile") == assigned,
		"far marked ore wins; erasing removes only preference, not the miner's active claim"):
		finish()
		return
	stage = "erase_sent"
	var before := int(game.call("ground_item_count", assigned, "ore.iron"))
	var ore_before: Dictionary = game.call("surface_ore_info", assigned)
	game.call("set_simulation_paused", false)
	for elapsed in range(900):
		if int(game.call("ground_item_count", assigned, "ore.iron")) > before:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var ore_after: Dictionary = game.call("surface_ore_info", assigned)
	ck(int(game.call("ground_item_count", assigned, "ore.iron")) > before
		and int(ore_after.get("remaining", 0)) < int(ore_before.get("remaining", 0)),
		"the same worker actually extracts and drops real iron ore from the selected far vein")
	finish()
