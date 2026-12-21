extends SceneTree

## Normal world and real planting pointer; two carried berries are controlled fixture.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Plant := preload("res://scripts/world/plant_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("NAMED_SOW %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_NAMED_SOW passed=%d total=%d" % [passed, total])
	var expected := 9 if OS.get_cmdline_user_args().has("--uf-farm-pointer-matrix") else 6
	quit(0 if passed == total and total == expected else 1)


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


func open_bush(tile: Vector2i) -> Array:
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-named-sow.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-named-sow-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func carried_seed(colony: Object, id: String) -> int:
	var cargo: Dictionary = colony.call("cargo_of", id)
	return int(cargo.get("count", 0)) if str(cargo.get("item_type_id", "")) == Food.FOOD_ITEM_ID else 0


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
	var first_id: String = str(ids[0])
	var second_id: String = str(ids[1])
	var first := game.call("_colonist_by_id", first_id) as Node2D
	var second := game.call("_colonist_by_id", second_id) as Node2D
	var colony: Object = game.call("colony_object")
	var left: Dictionary = colony.call("add_cargo", first_id, Food.FOOD_ITEM_ID, 1)
	var right: Dictionary = colony.call("add_cargo", second_id, Food.FOOD_ITEM_ID, 1)
	game.call("_sync_cargo_visuals")
	if not ck(left.get("ok", false) and right.get("ok", false) and await choose_actor(first, first_id),
		"two controlled seeds and first actual pointer selection"):
		finish()
		return
	var target := Vector2i(32767, 32767)
	var fog: Object = game.get("fog")
	for cell in fog.state.visible_keys():
		var candidate: Vector2i = World.tile_from_key(cell)
		if not bool(game.call("_can_sow_berry", first_id, candidate)) \
				or not bool(game.call("_can_sow_berry", second_id, candidate)) \
				or candidate == first.call("world_tile") or candidate == second.call("world_tile"):
			continue
		if bool((game.call("_plan_adjacent", first.call("world_tile"), candidate, 4, 2000) as Dictionary).get("ok", false)):
			target = candidate
			break
	if target.x == 32767:
		finish()
		return
	game.call("debug_move_camera", second.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * second.global_position, MOUSE_BUTTON_LEFT, true)
	var selection: Array = game.call("selected_colonist_ids")
	var group: Dictionary = game.call("context_actions_for_target", {"kind": "tile", "tile": target, "visible": true})
	var group_direct: Dictionary = game.call("command_selected_sow", target)
	if not ck(selection.size() == 2 and row_index(group.get("actions", []), "sow_berry") < 0
		and not bool(group_direct.get("ok", false))
		and carried_seed(colony, first_id) == 1 and carried_seed(colony, second_id) == 1,
		"group selection does not silently make its primary spend a seed"):
		finish()
		return
	if not await choose_actor(first, first_id):
		finish()
		return
	var rows: Array = await open_bush(target)
	var row: int = row_index(rows, "sow_berry")
	# HUD inspection exposes visible id/label, not the controller payload.
	var offer: Dictionary = game.call("context_actions_for_target", {"kind": "tile", "tile": target, "visible": true})
	var offer_actions: Array = offer.get("actions", [])
	var offer_row: int = row_index(offer_actions, "sow_berry")
	if not ck(row >= 0 and offer_row >= 0 and str(offer_actions[offer_row].get("actor_id", "")) == first_id,
		"actual ground menu has a planting row and the controller offers it to the single actor"):
		finish()
		return
	# Change live selection out of band to test a stale already-open menu.
	game.call("select_colonist", 1)
	await click_row(row)
	var claim_key: String = str(game.call("_sow_key", target))
	var scheduler: Object = game.get("scheduler")
	if not ck(str(scheduler.call("owner_of", claim_key)).is_empty()
		and carried_seed(colony, first_id) == 1 and carried_seed(colony, second_id) == 1,
		"the stale menu cannot give a different resident a planting order"):
		finish()
		return
	if not await choose_actor(first, first_id):
		finish()
		return
	var matrix := OS.get_cmdline_user_args().has("--uf-farm-pointer-matrix")
	var covered_mode := matrix or OS.get_cmdline_user_args().has("--uf-sow-under-visible-resident")
	if matrix:
		game.call("debug_move_camera", World.tile_center_world(target))
		await frames(8)
		# The real scene refreshes fog every frame, even paused. Remove only the
		# fixture vision sources so the normal refresh preserves explored darkness.
		var vision_actors: Array = (fog.get("_colonists") as Array).duplicate()
		fog.call("set_colonists", [])
		await frames(2)
		var dark_before: bool = game.call("tile_state", target) == World.EXPLORED
		await mouse(point(target), MOUSE_BUTTON_RIGHT)
		var dark_rows: Array = hud.call("context_menu_actions")
		var dark_hit: Dictionary = game.call("world_hit_at_screen", point(target))
		var genuinely_dark: bool = game.call("tile_state", target) == World.EXPLORED and not dark_hit.get("visible", true)
		fog.call("set_colonists", vision_actors)
		fog.call("refresh_visible")
		if bool(hud.call("context_menu_open")):
			await key(KEY_ESCAPE)
		var sight_restored: bool = game.call("tile_state", target) == World.VISIBLE
		if not ck(dark_before and genuinely_dark and sight_restored and row_index(dark_rows, "sow_berry") < 0
				and row_index(dark_rows, "fetch_seed_and_sow") < 0 and row_index(dark_rows, "farm_pause_tile") < 0,
				"actual right click on an explored dark square cannot expose farm commands"):
			finish()
			return
	if covered_mode:
		# Controlled overlap only; the actual order and seed are both real mouse/simulation.
		if int(game.call("mark_farm_rect", target, target, false)) != 1:
			finish()
			return
		second.global_position = World.tile_center_world(target)
	if matrix:
		game.call("debug_move_camera", World.tile_center_world(target))
		await frames(8)
		# One world-pixel beyond the square, but still inside the sprite's hit apron.
		var edge_world: Vector2 = World.tile_center_world(target) - Vector2(0, 9)
		var edge := root.get_canvas_transform() * edge_world
		await mouse(edge, MOUSE_BUTTON_RIGHT)
		var edge_hit: Dictionary = game.call("world_hit_at_screen", edge)
		var edge_rows: Array = hud.call("context_menu_actions")
		if bool(hud.call("context_menu_open")):
			await key(KEY_ESCAPE)
		if not ck(edge_hit.get("kind") == "colonist" and edge_hit.get("id") == second_id
				and edge_hit.get("tile") == target and World.world_pos_to_tile(edge_world) != target
				and row_index(edge_rows, "sow_berry") < 0,
				"clicking the sprite apron on the neighboring square does not plant the resident's square"):
			finish()
			return
	rows = await open_bush(target)
	row = row_index(rows, "sow_berry")
	if covered_mode:
		var hit: Dictionary = game.call("world_hit_at_screen", root.get_canvas_transform() * World.tile_center_world(target))
		if hit.get("kind") != "colonist" or hit.get("id") != second_id or hit.get("tile") != target:
			finish()
			return
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(scheduler.call("owner_of", claim_key) == first_id and carried_seed(colony, first_id) == 1
		and carried_seed(colony, second_id) == 1, "actual valid click issues only one resident's path without spending a seed yet"):
		finish()
		return
	if matrix:
		if not await choose_actor(second, second_id):
			finish()
			return
		var contested_rows := await open_bush(target)
		var cannot_cancel := row_index(contested_rows, "cancel_named_sow") < 0
		var contested_sow := row_index(contested_rows, "sow_berry")
		if contested_sow >= 0:
			await click_row(contested_sow)
		if not ck(cannot_cancel and str(scheduler.call("owner_of", claim_key)) == first_id
				and carried_seed(colony, first_id) == 1 and carried_seed(colony, second_id) == 1,
				"other resident cannot cancel or steal the exact existing planting claim"):
			finish()
			return
	game.call("set_simulation_paused", false)
	for elapsed in range(480):
		if carried_seed(colony, first_id) == 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var planted: Dictionary = game.call("plant_info", target)
	ck(carried_seed(colony, first_id) == 0 and carried_seed(colony, second_id) == 1
		and bool(planted.get("available", false)) and int(planted.get("species", 0)) == Plant.BERRY_BUSH
		and str(scheduler.call("owner_of", claim_key)).is_empty(),
		"the exact first resident spends one real seed and plants a berry bush")
	finish()
