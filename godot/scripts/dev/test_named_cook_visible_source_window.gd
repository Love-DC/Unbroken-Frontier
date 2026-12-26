extends SceneTree

## Controlled supplies, real menu input, sight from residents, and real work cycles.
## Run again with --visible-ground-only for the independent old ground-source fixture.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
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
	print("NAMED_COOK_VISIBLE_SOURCE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_NAMED_COOK_VISIBLE_SOURCE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == (7 if "--visible-ground-only" in OS.get_cmdline_user_args() else 18) else 1)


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


func view_world_point(world: Vector2) -> Vector2:
	game.call("debug_move_camera", world)
	await frames(8)
	# The touch HUD occupies the old fixed center point on short screens.
	# Reframe only the camera; keep the world target and real mouse input.
	var zoom: float = game.call("camera_zoom")
	for fraction: Vector2 in [Vector2(0.5, 0.5), Vector2(0.60, 0.68), Vector2(0.69, 0.46),
			Vector2(0.68, 0.55), Vector2(0.50, 0.72), Vector2(0.26, 0.40)]:
		var desired := Vector2(root.size) * fraction
		var current: Vector2 = game.call("camera_position")
		game.call("debug_move_camera", current + ((root.get_canvas_transform() * world) - desired) / zoom)
		await frames(5)
		var screen := root.get_canvas_transform() * world
		var motion := InputEventMouseMotion.new()
		motion.position = screen
		motion.global_position = screen
		root.push_input(motion, true)
		await process_frame
		if root.gui_get_hovered_control() == null:
			return screen
	push_error("No unobstructed point for the named cooking test target")
	return root.get_canvas_transform() * world


func choose_actor(actor: Node2D, id: String) -> bool:
	await mouse(await view_world_point(actor.global_position))
	return str(game.call("selected_colonist_id")) == id


func open_site(tile: Vector2i) -> Array:
	await mouse(await view_world_point(World.tile_center_world(tile)), MOUSE_BUTTON_RIGHT)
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
		return (DisplayServer.get_name() == "X11" or (DisplayServer.get_name() == "headless" \
			and "--isolated-headless" in OS.get_cmdline_user_args())) \
			and Guard.exact_home("uf-named-cook-visible-source.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-named-cook-visible-source-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func build_fixture(origin: Vector2i, colony: Object, offsets: Array, type_id: String) -> Dictionary:
	if not bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	var chosen: Dictionary = game.call("choose_building", type_id)
	if not bool(chosen.get("ok", false)):
		return {}
	for offset in offsets:
		var tile := origin + Vector2i(offset)
		if not bool((game.call("blueprint_preview_at", tile) as Dictionary).get("valid", false)):
			continue
		var placed: Dictionary = game.call("place_blueprint_at", tile)
		if not bool(placed.get("ok", false)):
			continue
		var site := str(placed.get("id", ""))
		var ledger: Dictionary = game.call("building_bill", site)
		for item in ledger:
			colony.call("deliver_material", site, item, int(ledger[item]))
		colony.call("advance_construction", site, 1000.0)
		if not bool(game.call("is_building_complete", site)):
			return {}
		return {"site": site, "tile": tile}
	return {}

const BERRY := "food.berry"
const MEAL := "food.meal"
const ACTION := "selected_meal"


func meals_near(entry: Vector2i) -> int:
	var out := 0
	for tile: Vector2i in game.call("_production_output_cells", entry):
		out += maxi(0, int(game.call("ground_item_count", tile, MEAL)))
	return out


func wait_for_meals(entry: Vector2i, amount: int) -> bool:
	game.call("set_simulation_paused", false)
	for frame in 1700:
		if meals_near(entry) >= amount:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	return meals_near(entry) == amount


func run() -> void:
	if DisplayServer.get_name() == "headless":
		root.size = Vector2i(900, 600)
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
	for frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	worker = str(ids[0])
	other = str(ids[1])
	actor = game.call("_colonist_by_id", worker)
	var observer: Node2D = game.call("_colonist_by_id", other)
	var here: Vector2i = actor.call("world_tile")
	colony = game.call("colony_object")
	scheduler = game.get("scheduler")
	fog = game.get("fog")
	for id: String in [worker, other]:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
		var node: Node2D = game.call("_colonist_by_id", id)
		game.call("_release_auto", node)
		node.call("stop")
		game.call("debug_set_food", id, 90.0)
	game.call("set_work_priority", worker, Settings.JOB_PRODUCTION, 1)
	var stove := build_fixture(here, colony, [Vector2i(2, 0), Vector2i(-2, 1),
		Vector2i(1, -2), Vector2i(0, 2)], Buildings.TYPE_WOOD_COOKSTOVE)
	var pantry := build_fixture(here, colony, [Vector2i(14, 0), Vector2i(-14, 0),
		Vector2i(0, 14), Vector2i(0, -14), Vector2i(13, 5), Vector2i(-13, -5)],
		Buildings.TYPE_WOOD_FOOD_BIN)
	leave_architect()
	if not ck(not stove.is_empty() and not pantry.is_empty(), "new isolated colony has a stove and sole pantry"):
		finish()
		return
	stove_id = str(stove.site)
	stove_tile = stove.tile
	entry = colony.call("building_interact_tile", stove_id)
	pantry_id = str(pantry.site)
	pantry_entry = colony.call("building_interact_tile", pantry_id)
	var recipe := str(colony.call("production_recipe_of", stove_id))
	need = Recipes.input_count(recipe)
	var output := Recipes.output_count(recipe)
	var observer_home := observer.global_position
	observer.global_position = World.tile_center_world(pantry_entry)
	fog.call("refresh_visible")
	var observed := int(game.call("tile_state", pantry_entry)) == World.VISIBLE \
		and bool(game.call("_building_visible", colony.call("get_building", pantry_id)))
	observer.global_position = observer_home
	fog.call("refresh_visible")
	if not ck(observed and pantry_in_fog() and int(game.call("tile_state", entry)) == World.VISIBLE \
		and need > 0 and Recipes.input_item(recipe) == BERRY and Recipes.output_item(recipe) == MEAL \
		and output == 1 and await choose_actor(actor, worker), "resident sight puts the known pantry and entrance in fog, not the stove"):
		finish()
		return
	if "--visible-ground-only" in OS.get_cmdline_user_args():
		await visible_ground_case(here, output)
		finish()
		return
	if not ck(stock(pantry_id) == 0 and row_index(await open_site(stove_tile), ACTION) < 0 \
		and idle(worker), "empty pantry does not enable a named order"):
		finish()
		return
	hud.call("close_context_menu")
	observer.global_position = World.tile_center_world(pantry_entry)
	fog.call("refresh_visible")
	var hidden_ground := ground_near(pantry_entry, [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN])
	var ground_added := hidden_ground != pantry_entry and add_marked_ground(hidden_ground)
	observer.global_position = observer_home
	fog.call("refresh_visible")
	var hidden_plan: Dictionary = game.call("preview_selected_meal_trip", stove_id, worker)
	ck(ground_added and int(game.call("tile_state", hidden_ground)) == World.EXPLORED \
		and row_index(await open_site(stove_tile), ACTION) < 0 and hidden_plan.is_empty() \
		and int(game.call("ground_item_count", hidden_ground, BERRY)) == need and idle(worker),
		"even marked outdoor berries are not a legal sole source after loss of sight")
	hud.call("close_context_menu")
	# A registered source is still ineligible when it is one item short.
	var short_count := need - 1
	var added_short: Dictionary = colony.call("add_storage", pantry_id, BERRY, short_count)
	ck(need == 10 and added_short.get("ok", false) and stock(pantry_id) == 9 \
		and row_index(await open_site(stove_tile), ACTION) < 0 \
		and game.call("preview_selected_meal_trip", stove_id, worker).is_empty() and idle(worker),
		"nine berries cannot enable or reserve the ten-berry meal")
	hud.call("close_context_menu")
	colony.call("remove_storage", pantry_id, BERRY, short_count)
	# Only keep the hidden test stack during the negative case.
	game.call("debug_remove_ground_items", hidden_ground, BERRY, need)
	work_settings_unmark(hidden_ground)
	if not ck(bool(colony.call("add_storage", pantry_id, BERRY, need).get("ok", false)) \
		and bool(game.call("command_set_production", stove_id, true, 1).get("ok", false)), "queue one automatic batch with only the hidden pantry stocked"):
		finish()
		return
	var candidates: Array = game.call("_production_candidates", [worker])
	ck(pantry_in_fog() and candidates.size() == 1 and candidates[0].get("storage") == pantry_id, "automatic candidate uses the registered pantry in fog")
	var auto_output := await wait_for_meals(entry, output)
	ck(auto_output and stock(pantry_id) == 0 and int(colony.call("production_remaining", stove_id)) == 0 \
		and idle(worker), "automatic dispatch still cooks exactly one batch from that pantry")
	# Put the now idle worker back at the same approach, using normal sight from both residents.
	actor.global_position = World.tile_center_world(here)
	fog.call("refresh_visible")
	colony.call("add_storage", pantry_id, BERRY, need)
	var first_row := row_index(await open_site(stove_tile), ACTION)
	var plan: Dictionary = game.call("preview_selected_meal_trip", stove_id, worker)
	var offered := ck(first_row >= 0 and pantry_in_fog() and plan.get("storage") == pantry_id \
		and plan.get("tile") == pantry_entry and idle(worker), "known hidden pantry alone enables the named order without reserving during preview")
	if not offered:
		finish()
		return
	await click_row(first_row)
	ck(bound_pickup(worker) and stock(pantry_id) == need and int(game.call("_free_stock", pantry_id, BERRY)) == 0,
		"real menu issues an exact reservation without moving any stock")
	var second_stove := build_fixture(here, colony, [Vector2i(-3, 1), Vector2i(1, 3),
		Vector2i(0, -3), Vector2i(3, -1)], Buildings.TYPE_WOOD_COOKSTOVE)
	leave_architect()
	var other_selected := await choose_actor(observer, other)
	var competing: Array = [] if second_stove.is_empty() else await open_site(second_stove.tile)
	var other_plan: Dictionary = {} if second_stove.is_empty() else game.call(
		"preview_selected_meal_trip", str(second_stove.site), other)
	ck(other_selected and not second_stove.is_empty() and not competing.is_empty() \
		and row_index(competing, ACTION) < 0 and other_plan.is_empty() and not trip(other).has("reserved") \
		and bound_pickup(worker), "a second worker at another stove cannot claim the last reserved batch")
	hud.call("close_context_menu")
	game.call("set_simulation_paused", false)
	var picked_up := false
	var carrying_after_sight_lost := false
	for frame in 1700:
		var cargo: Dictionary = colony.call("cargo_of", worker)
		if cargo.get("item_type_id", "") == BERRY and int(cargo.get("count", 0)) == need:
			picked_up = picked_up or stock(pantry_id) == 0 and int(trip(worker).get("reserved", -1)) == 0
			carrying_after_sight_lost = carrying_after_sight_lost or pantry_in_fog()
		if meals_near(entry) >= 2 * output:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(picked_up and carrying_after_sight_lost, "resident collects the reserved batch and carries it back out of pantry sight")
	ck(meals_near(entry) == 2 * output and stock(pantry_id) == 0 and idle(worker),
		"named cooking consumes one recipe batch, produces one meal, and leaves no claim or cargo")
	actor.global_position = World.tile_center_world(here)
	fog.call("refresh_visible")
	var selected := await choose_actor(actor, worker)
	colony.call("add_storage", pantry_id, BERRY, need)
	var stale_row := row_index(await open_site(stove_tile), ACTION)
	var drained: Dictionary = colony.call("remove_storage", pantry_id, BERRY, need)
	if stale_row >= 0:
		await click_row(stale_row)
	ck(selected and stale_row >= 0 and drained.get("ok", false) and stock(pantry_id) == 0 \
		and idle(worker), "menu commit rechecks stock lost after showing the option")
	hud.call("close_context_menu")
	colony.call("add_storage", pantry_id, BERRY, need)
	var removed_row := row_index(await open_site(stove_tile), ACTION)
	if removed_row >= 0:
		await click_row(removed_row)
	var was_bound := bound_pickup(worker)
	var old_pantry := pantry_id
	ck(was_bound and not bool(game.call("demolish_building", old_pantry)) and bound_pickup(worker),
		"ordinary demolition still refuses to erase a stocked pantry")
	var emptied: Dictionary = colony.call("remove_storage", old_pantry, BERRY, need)
	var removed := bool(game.call("demolish_building", old_pantry))
	ck(was_bound and int(emptied.get("removed", 0)) == need and removed \
		and not bool(colony.call("is_storage_building", old_pantry)),
		"demolish the exact pantry after assigning the resident but before collection")
	observer.global_position = World.tile_center_world(pantry_entry)
	fog.call("refresh_visible")
	var replacement := build_fixture(pantry.tile, colony, [Vector2i.ZERO], Buildings.TYPE_WOOD_FOOD_BIN)
	leave_architect()
	observer.global_position = observer_home
	fog.call("refresh_visible")
	var new_pantry := str(replacement.get("site", ""))
	var restocked: Dictionary = colony.call("add_storage", new_pantry, BERRY, need)
	ck(not new_pantry.is_empty() and new_pantry != old_pantry and restocked.get("ok", false) \
		and colony.call("building_interact_tile", new_pantry) == pantry_entry,
		"the replacement occupies the same cell but has its own stocked identity")
	game.call("set_simulation_paused", false)
	for frame in 1200:
		if owner(cook_key()).is_empty() and not bool(actor.get("has_move_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	ck(idle(worker) and stock(new_pantry) == need and meals_near(entry) == 2 * output,
		"obsolete trip does not withdraw from replacement, cook, or leave a reservation")
	finish()


var colony: Object
var scheduler: Object
var fog: Object
var actor: Node2D
var worker: String
var other: String
var stove_id: String
var pantry_id: String
var stove_tile: Vector2i
var pantry_entry: Vector2i
var entry: Vector2i
var need: int


func visible_ground_case(_here: Vector2i, output: int) -> void:
	var short_tile := ground_near(entry, [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN,
		Vector2i(-2, 0), Vector2i(2, 0), Vector2i(0, -2), Vector2i(0, 2)])
	if not ck(need == 10 and short_tile != entry and stock(pantry_id) == 0 \
			and add_marked_ground(short_tile, 9), "near marked ground has only nine berries"):
		return
	var short_key: String = game.call("_ground_pickup_key", short_tile)
	ck(row_index(await open_site(stove_tile), ACTION) < 0 \
		and game.call("preview_selected_meal_trip", stove_id, worker).is_empty() \
		and owner(short_key).is_empty() and idle(worker), "one short pile offers no order or claim")
	hud.call("close_context_menu")
	var visible_ground := ground_near(entry, [Vector2i(-4, 0), Vector2i(4, 0), Vector2i(0, 4),
		Vector2i(0, -4), Vector2i(4, 1), Vector2i(-4, 1), Vector2i(1, 4), Vector2i(1, -4)])
	if not ck(visible_ground != entry and add_marked_ground(visible_ground), "seed visible marked berries with an empty pantry"):
		return
	var rows := await open_site(stove_tile)
	var ground_key: String = game.call("_ground_pickup_key", visible_ground)
	var ground_plan: Dictionary = game.call("preview_selected_meal_trip", stove_id, worker)
	var row := row_index(rows, ACTION)
	if row >= 0:
		await click_row(row)
	ck(row >= 0 and ground_plan.get("tile") == visible_ground and owner(ground_key) == worker \
		and owner(cook_key()) == worker and owner(short_key).is_empty() and stock(pantry_id) == 0, "visible marked ground remains a legal real menu order")
	var ground_output := await wait_for_meals(entry, output)
	ck(ground_output and int(game.call("ground_item_count", visible_ground, BERRY)) == 0 \
		and owner(ground_key).is_empty() and owner(short_key).is_empty() and idle(worker) \
		and meals_near(entry) == output and int(game.call("ground_item_count", short_tile, BERRY)) == 9,
		"only the farther pile is spent and exactly one meal is made")
	game.call("mark_stockpile_rect", visible_ground, visible_ground, true)


func leave_architect() -> void:
	if bool(game.call("architect_status").get("active", false)):
		game.call("toggle_architect")


func pantry_in_fog() -> bool:
	return not bool(game.call("_building_visible", colony.call("get_building", pantry_id))) \
		and int(game.call("tile_state", pantry_entry)) == World.EXPLORED


func cook_key() -> String:
	return "produce:" + stove_id


func owner(claim: String) -> String:
	return str(scheduler.call("owner_of", claim))


func trip(id: String) -> Dictionary:
	return (game.get("_auto_assignments") as Dictionary).get(id, {})


func stock(id: String) -> int:
	return int(colony.call("storage_total", id, BERRY))


func idle(id: String) -> bool:
	return owner(cook_key()).is_empty() and trip(id).is_empty() \
		and (colony.call("cargo_of", id) as Dictionary).is_empty()


func bound_pickup(id: String) -> bool:
	var assignment := trip(id)
	return owner(cook_key()) == id and assignment.get("storage") == pantry_id \
		and assignment.get("tile") == pantry_entry and assignment.get("item") == BERRY \
		and int(assignment.get("reserved", 0)) == need \
		and (colony.call("cargo_of", id) as Dictionary).is_empty()


func ground_near(origin: Vector2i, offsets: Array) -> Vector2i:
	for offset in offsets:
		var tile := origin + Vector2i(offset)
		if bool(game.call("_stockpile_ground", tile)) and not bool(game.call("has_ground_items", tile)) \
			and bool(game.call("_plan_direct", tile, entry, 1024).get("ok", false)):
			return tile
	return origin


func add_marked_ground(tile: Vector2i, count: int = -1) -> bool:
	return bool(game.call("_add_ground_items", tile, BERRY, need if count < 0 else count).get("ok", false)) \
		and int(game.call("mark_stockpile_rect", tile, tile, false)) == 1


func work_settings_unmark(tile: Vector2i) -> void:
	var settings: Object = game.get("work_settings")
	settings.stockpile_tiles.erase(tile)
