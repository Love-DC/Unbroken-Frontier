extends SceneTree

## Native exact pickup of a non-cooking registered material in a mixed pile.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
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
	print("REGISTERED_PICKUP %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_REGISTERED_PICKUP passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 3 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-registered-pickup.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-registered-pickup-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Buildings := preload("res://scripts/world/building_types.gd")
const Meat := preload("res://scripts/world/item_types.gd").ID_FOOD_RAW_MEAT
const Food := preload("res://scripts/world/food_config.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const MOD := "garden.joinery"
const CROP := "game.wood_peg"
const OTHER := "game.joinery_kit"
const MEAT_RECIPE := "meat_meal"
const MEAT_ACTION := "alternate_recipe:" + MEAT_RECIPE
const Launch := preload("res://scripts/rules/world_launch.gd")


const Logs := preload("res://scripts/world/item_types.gd").ID_WOOD_LOG
const PICK := "pickup_cooking_ingredient"


func find_pile(here: Vector2i) -> Vector2i:
	for delta: Vector2i in [Vector2i(-2, 0), Vector2i(0, -2), Vector2i(-1, -2),
			Vector2i(-3, 0), Vector2i(-2, -2), Vector2i(0, 3)]:
		var tile := here + delta
		if int(game.call("tile_state", tile)) == World.VISIBLE and game.call("_colonist_on_tile", tile) == null \
				and not bool(game.call("has_ground_items", tile)) \
				and bool((game.call("_plan_direct", here, tile, 300) as Dictionary).get("ok", false)) \
				and game.call("building_at", tile).is_empty() and game.call("_painted_item_types", tile).is_empty():
			return tile
	return Vector2i(100000, 100000)


func _place_ground_stock(tile: Vector2i, item: String, count: int) -> bool:
	return bool(game.call("debug_add_ground_items", tile, item, count).get("ok", false))


func wait_cargo(colony: Object, id: String, item: String) -> bool:
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline:
		var bag: Dictionary = colony.call("cargo_of", id)
		if bag.get("item_type_id") == item and int(bag.get("count", 0)) == 1:
			game.call("set_simulation_paused", true)
			return true
		await process_frame
	game.call("set_simulation_paused", true)
	return false


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {MOD: true}).ok \
			or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	# The isolated fixture sets up a reachable stove and a mixed pile only.
	# Keep the normal roster/production priorities; choosing a different
	# production worker is not an error except here, where only A has the meat.
	for resident: String in ids:
		var worker: Node2D = game.call("_colonist_by_id", resident)
		game.call("_release_auto", worker)
		worker.call("stop")
	var tile := find_pile(here)
	if tile.x == 100000:
		finish()
		return
	var selected: bool = await choose_actor(actor, id)
	if not selected or not _place_ground_stock(tile, Logs, 4) or not _place_ground_stock(tile, CROP, 2):
		finish()
		return
	if not _place_ground_stock(tile, OTHER, 1):
		finish()
		return
	var rows: Array = await open_site(tile)
	if not ck(row_index(rows, PICK) < 0 and row_index(rows, "pickup") >= 0,
			"two registered candidates produce no extra exact choice; ordinary pickup still exists"):
		finish()
		return
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	root.push_input(esc, true)
	await process_frame
	esc.pressed = false
	root.push_input(esc, true)
	await process_frame
	game.call("debug_remove_ground_items", tile, OTHER, 1)
	rows = await open_site(tile)
	var row := row_index(rows, PICK)
	if not ck(row >= 0 and row_index(rows, "pickup") >= 0 \
			and str(rows[row].get("label", "")) == "Pick up 1 × Wood peg" \
			and game.call("pickup_item_type_at", tile) == Logs,
			"one distinctly registered non-food now offers an exact amount and name while ordinary pickup still chooses logs"):
		finish()
		return
	await click_row(row)
	var carried: bool = await wait_cargo(colony, id, CROP)
	var other := str(ids[1])
	ck(carried and int(game.call("ground_item_count", tile, CROP)) == 1 \
		and int(game.call("ground_item_count", tile, Logs)) == 4 \
		and (colony.call("cargo_of", other) as Dictionary).is_empty(),
		"selected resident transfers exactly one authored material; other stack and resident stay unchanged")
	finish()
