extends SceneTree

## Controlled mature crops and nearly full cargo; both native farm actions run real harvest work.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Items := preload("res://scripts/world/item_types.gd")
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
	print("CARRY_BERRY_HARVEST %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_CARRY_BERRY_HARVEST passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 7 else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-carry-berry-harvest.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-carry-berry-harvest-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Plant := preload("res://scripts/world/plant_types.gd")
const BERRY := "food.berry"
const CARRY_ACTION := "carry_berry_harvest"
const ORDINARY_ACTION := "priority_berry_harvest"


func finished_job(actor: Node2D) -> bool:
	game.call("set_simulation_paused", false)
	for frame in 900:
		if not bool(actor.get("has_work_target")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	return not bool(actor.get("has_work_target"))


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
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var biomass: float = Plant.max_biomass(Plant.BERRY_BUSH)
	var yield_units: int = Items.harvest_output(Plant.BERRY_BUSH, floorf(biomass))
	if yield_units < 2:
		finish()
		return
	var plots: Array[Vector2i] = []
	for diagonal in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2),
			Vector2i(3, 2), Vector2i(-3, -2), Vector2i(2, -3), Vector2i(-2, 3)]:
		var tile: Vector2i = here + diagonal
		if not bool(game.call("_plantable_farm_tile", tile)) or bool(game.call("has_ground_items", tile)):
			continue
		if not bool(game.call("_plan_adjacent", here, tile, 4, 1024).get("ok", false)):
			continue
		if not bool(game.call("debug_set_plant", tile, Plant.BERRY_BUSH, biomass, true)) \
				or int(game.call("mark_farm_rect", tile, tile, false)) != 1:
			continue
		plots.append(tile)
		if plots.size() == 2:
			break
	var almost_full := Items.CARRY_CAPACITY - 1
	if plots.size() != 2 or not bool(colony.call("add_cargo", id, BERRY, almost_full).get("ok", false)) \
			or not bool(game.call("_add_ground_items", plots[0], BERRY, 3).get("ok", false)) \
			or not bool(game.call("_add_ground_items", plots[0], Items.ID_WOOD_LOG, 1).get("ok", false)):
		finish()
		return
	var other_id := str(ids[1])
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var node: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", node)
		node.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	if not await choose_actor(actor, id):
		finish()
		return
	var first := plots[0]
	var second := plots[1]
	# The same ripe bush explains the missing carry row before it is zoned.
	game.call("mark_farm_rect", second, second, true)
	var wild_rows := await open_site(second)
	var wild: Dictionary = game.call("context_actions_at_screen", point(second))
	if not ck(row_index(wild_rows, CARRY_ACTION) < 0
			and row_index(wild_rows, "mark_existing_berry_farm") >= 0
			and "To harvest and carry, first create a growing zone on this bush." in (wild.get("notes", []) as Array)
			and int(game.call("mark_farm_rect", second, second, false)) == 1,
			"visible ripe wild bush explains the prerequisite without offering carry"):
		finish()
		return
	await key(KEY_ESCAPE)
	var previous_menu_closed := not bool(hud.call("context_menu_open"))
	var streamer: Object = game.get("_streamer")
	var captured: Dictionary = streamer.call("capture_ground_items_at", first, BERRY)
	var original: Array = captured.get("stacks", [])
	var rows := await open_site(first)
	var carry := row_index(rows, CARRY_ACTION)
	if not ck(previous_menu_closed and carry >= 0 and row_index(rows, ORDINARY_ACTION) >= 0 and not original.is_empty() and int(original[0].count) == 3
		and int(game.call("ground_item_count", first, Items.ID_WOOD_LOG)) == 1,
		"marked ripe crop offers both named variants and retains its existing separate ground stack"):
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	var key: String = game.call("_berry_key", first)
	await click_row(carry)
	if not ck(str(actor.get("work_kind")) == "forage" and str(scheduler.call("owner_of", key)) == id
		and int(colony.call("cargo_of", id).get("count", 0)) == almost_full
		and int(game.call("ground_item_count", first, BERRY)) == 3,
		"native order claims that crop without moving a berry before work"):
		finish()
		return
	var done := await finished_job(actor)
	var final_cargo: Dictionary = colony.call("cargo_of", id)
	var after: Dictionary = streamer.call("capture_ground_items_at", first, BERRY)
	var stacks: Array = after.get("stacks", [])
	if not ck(done and final_cargo.get("item_type_id") == BERRY and int(final_cargo.get("count", 0)) == Items.CARRY_CAPACITY
		and int(game.call("ground_item_count", first, BERRY)) == 3 + yield_units - 1
		and int(game.call("ground_item_count", first, Items.ID_WOOD_LOG)) == 1
		and not stacks.is_empty() and stacks[0].stack_id == original[0].stack_id
		and float(game.call("plant_cell_anywhere", first).get("biomass", -1.0)) < 1.0
		and str(scheduler.call("owner_of", key)).is_empty(),
		"one fresh berry fills the actual free slot; exact surplus remains with the original pile"):
		finish()
		return
	rows = await open_site(second)
	var ordinary := row_index(rows, ORDINARY_ACTION)
	if not ck(ordinary >= 0 and row_index(rows, CARRY_ACTION) < 0
		and int(game.call("ground_item_count", second, BERRY)) == 0,
		"full hands suppress the carry variant but not the original one-shot harvest"):
		finish()
		return
	await click_row(ordinary)
	if not ck(await finished_job(actor) and int(game.call("ground_item_count", second, BERRY)) == yield_units
		and colony.call("cargo_of", id) == final_cargo
		and (colony.call("cargo_of", other_id) as Dictionary).is_empty()
		and float(game.call("plant_cell_anywhere", second).get("biomass", -1.0)) < 1.0,
		"ordinary selected harvest still drops its entire real yield and touches neither resident cargo"):
		finish()
		return
	await key(KEY_ESCAPE)
	rows = await open_site(first)
	# Inspect the same projected coordinate after the real camera and pointer settle.
	var tile_hit: Dictionary = game.call("world_hit_at_screen", point(first))
	var remove_zone := row_index(rows, "unmark_existing_berry_farm")
	var berry_stack_before := int(game.call("ground_item_count", first, BERRY))
	if remove_zone >= 0:
		await click_row(remove_zone)
	var settings: Object = game.get("work_settings")
	var hit_expected := tile_hit.get("kind") == "item" and tile_hit.get("tile") == first
	var zone_removed := not settings.farm_marks.has(first)
	var rest_unchanged := settings.farm_marks.has(second) and int(game.call("ground_item_count", first, BERRY)) == berry_stack_before \
		and int(game.call("ground_item_count", first, Items.ID_WOOD_LOG)) == 1 \
		and int(game.call("plant_cell_anywhere", first).get("species", -1)) >= 0
	var diagnostic := "hit_target" if not hit_expected else ("missing_action" if remove_zone < 0 \
		else ("zone_not_removed" if not zone_removed else ("other_state" if not rest_unchanged else "")))
	if not diagnostic.is_empty():
		print("UF_FARM_UNMARK_DIAG " + diagnostic)
	ck(hit_expected and remove_zone >= 0 and zone_removed and rest_unchanged,
		"right-clicking a pile over a planted square can remove only its zone without moving items or destroying the bush")
	finish()
