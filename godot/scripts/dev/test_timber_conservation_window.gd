extends SceneTree

## Normal world with a controlled near tree and a farther pair. Actual UI drag and real felling.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Trees := preload("res://scripts/world/tree_types.gd")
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
	print("TIMBER_CONSERVATION %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_TIMBER_CONSERVATION_STAGE %s" % stage)
	print("UF_TIMBER_CONSERVATION passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 6 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-timber-conservation.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-timber-conservation-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()




func clean_tree_cell(tile: Vector2i) -> bool:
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
	var entered := is_instance_valid(overlay) and bool(overlay.get("active")) and bool(overlay.get("timber"))
	if entered and stage == "category":
		stage = "tool"
	return entered


func switch_timber_policy() -> bool:
	if not bool((game.call("architect_status") as Dictionary).get("active", false)):
		await key(KEY_B)
	if not await wait_visible_button("Category_zones") or not await click_node("Category_zones", hud):
		return false
	if not await wait_visible_button("TimberMarkedOnly") or not await click_node("TimberMarkedOnly", hud):
		return false
	await frames(20)
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		await key(KEY_B)
	return true


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-timber-conservation"]) \
			or not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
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
			game.call("set_work_priority", str(id), str(job), 1 if str(id) == first_id and job == Settings.JOB_CHOPPING else 0)
	for resident in [actor, other]:
		game.call("_release_auto", resident)
		resident.call("stop")
	var nearby: Array[Vector2i] = []
	for radius in range(1, 5):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				var cell := here + Vector2i(x, y)
				if maxi(absi(x), absi(y)) == radius and cell != other_tile and clean_tree_cell(cell):
					nearby.append(cell)
	if nearby.size() < 2:
		finish()
		return
	var spared: Vector2i = nearby[0]
	var young: Vector2i = nearby[1]
	var protected_id := Trees.stable_id(20261130, spared.x, spared.y)
	var young_id := Trees.stable_id(20261130, young.x, young.y)
	if not bool(game.call("debug_set_tree", spared, protected_id, Trees.GROWTH_MAX)) \
			or not bool(game.call("debug_set_tree", young, young_id, Trees.GROWTH_MATURE - 1)):
		finish()
		return
	stage = "baseline"
	var settings: Object = game.get("work_settings")
	if not await choose_actor(actor, first_id) or not await switch_timber_policy():
		finish()
		return
	if not ck(bool(settings.get("timber_marked_only")), "zones button enables conservation"):
		finish()
		return
	hud.call("close_context_menu")
	var row := row_index(await open_site(young), "single_timber_priority")
	if row < 0:
		finish()
		return
	await click_row(row)
	game.call("_dispatch_pass")
	var mark: Dictionary = settings.get("timber_marks")
	if not ck(mark.has(young) and not mark.has(spared) and not bool(actor.get("has_work_target")) \
			and not bool((game.call("tree_info", young) as Dictionary).get("mature", false)),
			"visible sapling can be marked but neither it nor the mature unmarked tree is given to an automatic worker yet"):
		finish()
		return
	var serialized: Dictionary = settings.call("serialize")
	var saved := Settings.new()
	var ordinary := Settings.new()
	var default_data := serialized.duplicate(true)
	default_data.erase("timber_marked_only")
	if not ck(saved.deserialize(serialized) and saved.timber_marked_only and saved.timber_marks.has(young) \
			and ordinary.deserialize(default_data) and not ordinary.timber_marked_only,
			"the same timber mark and policy persist together, with unrestricted default"):
		finish()
		return
	var before_young := int(game.call("ground_item_count", young, "wood.log"))
	var before_protected := int(game.call("ground_item_count", spared, "wood.log"))
	stage = "waiting_growth"
	game.call("set_simulation_paused", false)
	for elapsed in range(900):
		if int(game.call("ground_item_count", young, "wood.log")) > before_young:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(int(game.call("ground_item_count", young, "wood.log")) > before_young and not mark.has(young) \
			and int(game.call("ground_item_count", spared, "wood.log")) == before_protected \
			and bool((game.call("tree_info", spared) as Dictionary).get("mature", false)),
			"without setting maturity again, real growth unlocks the one marked tree and real chopping spawns wood"):
		finish()
		return
	hud.call("close_context_menu")
	row = row_index(await open_site(spared), "chop_tree")
	if row < 0:
		finish()
		return
	await click_row(row)
	stage = "manual_cut"
	game.call("set_simulation_paused", false)
	for elapsed in range(900):
		if int(game.call("ground_item_count", spared, "wood.log")) > before_protected:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(bool(settings.get("timber_marked_only")) \
			and int(game.call("ground_item_count", spared, "wood.log")) > before_protected,
			"the existing explicit order can still fell an unmarked mature tree"):
		finish()
		return
	if not await switch_timber_policy():
		finish()
		return
	ck(not bool(settings.get("timber_marked_only")), "same zones control restores unrestricted automatic cutting")
	finish()
