extends SceneTree

## Controlled marked crop and stove; actual selected harvest, seed reservation and cooking.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var blocked_pantry_mode := OS.get_cmdline_user_args().has("--blocked-pantry-fallback")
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
	print("NAMED_FARM_BERRY_COOK %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_NAMED_FARM_BERRY_COOK passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == (10 if blocked_pantry_mode else 7) else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-named-farm-berry-cook.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-named-farm-berry-cook-") \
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

const Recipes := preload("res://scripts/world/recipe_types.gd")
const Plant := preload("res://scripts/world/plant_types.gd")
const BERRY := "food.berry"
const MEAL := "food.meal"
const COOK := "selected_meal"


func wait_until_idle(actor: Node2D) -> bool:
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
	var other_id := str(ids[1])
	var other: Node2D = game.call("_colonist_by_id", other_id)
	var stove := build_fixture(here, colony, [Vector2i(3, 0), Vector2i(-3, 1),
		Vector2i(2, -2), Vector2i(0, 3)], Buildings.TYPE_WOOD_COOKSTOVE)
	if bool(game.call("architect_status").get("active", false)):
		game.call("toggle_architect")
	if stove.is_empty():
		finish()
		return
	var stove_id := str(stove.site)
	var entry: Vector2i = colony.call("building_interact_tile", stove_id)
	var source := here
	for off in [Vector2i(-2, 0), Vector2i(2, 0), Vector2i(0, 2), Vector2i(0, -2), Vector2i(2, 2)]:
		var p: Vector2i = here + off
		if bool(game.call("_plantable_farm_tile", p)) and not bool(game.call("has_ground_items", p)) \
				and game.call("_colonist_on_tile", p) == null \
				and bool(game.call("_plan_adjacent", here, p, 4, 1024).get("ok", false)) \
				and bool(game.call("_plan_direct", p, entry, 1024).get("ok", false)):
			source = p
			break
	var next_plot := here
	for off in [Vector2i(2, 1), Vector2i(-2, -1), Vector2i(1, -2), Vector2i(-1, 2), Vector2i(0, -3)]:
		var p: Vector2i = here + off
		if p != source and bool(game.call("_plantable_farm_tile", p)) \
				and bool(game.call("_plan_adjacent", source, p, 4, 1024).get("ok", false)):
			next_plot = p
			break
	if source == here or next_plot == here \
			or not bool(game.call("debug_set_plant", source, Plant.BERRY_BUSH, Plant.max_biomass(Plant.BERRY_BUSH), true)) \
			or int(game.call("mark_farm_rect", source, source, false)) != 1 \
			or int(game.call("mark_farm_rect", next_plot, next_plot, false)) != 1:
		finish()
		return
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var actor_node: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", actor_node)
		actor_node.call("stop")
		game.call("debug_set_food", str(resident), 90.0)
	game.call("set_sowing_paused", true)
	if not bool(game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 1)) or not await choose_actor(actor, id):
		finish()
		return
	var rows: Array = await open_site(stove.tile)
	if not ck(row_index(rows, COOK) < 0 and int(game.call("ground_item_count", source, BERRY)) == 0 \
		and bool(game.call("_forage_info", source).get("mature", false)),
		"the ripe plant itself is not a named cooking source"):
		finish()
		return
	hud.call("close_context_menu")
	rows = await open_site(source)
	var row := row_index(rows, "priority_berry_harvest")
	if row < 0:
		finish()
		return
	await click_row(row)
	var harvested := await wait_until_idle(actor)
	var loose := int(game.call("ground_item_count", source, BERRY))
	var batch := Recipes.input_count(Recipes.RECIPE_BERRY_MEAL)
	if not ck(harvested and batch > 0 and loose >= maxi(batch, 2) and (colony.call("cargo_of", id) as Dictionary).is_empty()
		and (game.call("_production_candidates", [id], stove_id) as Array).is_empty(),
		"the actual normal harvest drops berries on its field; unchanged automatic stove candidates do not acquire them"):
		finish()
		return
	if not await choose_actor(other, other_id):
		finish()
		return
	rows = await open_site(next_plot)
	row = row_index(rows, "fetch_seed_and_sow")
	if row < 0:
		finish()
		return
	await click_row(row)
	var scheduler: Object = game.get("scheduler")
	var pickup_key: String = game.call("_ground_pickup_key", source)
	if not await choose_actor(actor, id):
		finish()
		return
	rows = await open_site(stove.tile)
	if not ck(row_index(rows, COOK) < 0 and str(scheduler.call("owner_of", pickup_key)) == other_id
		and str(other.get("work_kind")) == "sow_fetch" and int(game.call("ground_item_count", source, BERRY)) == loose,
		"the chosen cook cannot take actual berries already reserved by the other resident for seed"):
		finish()
		return
	hud.call("close_context_menu")
	if not await choose_actor(other, other_id):
		finish()
		return
	rows = await open_site(next_plot)
	row = row_index(rows, "cancel_named_sow")
	if row < 0:
		finish()
		return
	await click_row(row)
	if not await choose_actor(actor, id):
		finish()
		return
	var pantry_id := ""
	var pantry_entry := Vector2i.ZERO
	if blocked_pantry_mode:
		var pantry := build_fixture(here, colony, [Vector2i(0, 4), Vector2i(0, -4),
			Vector2i(4, 0), Vector2i(-4, 0), Vector2i(3, 2), Vector2i(-3, -2)], Buildings.TYPE_WOOD_FOOD_BIN)
		if bool(game.call("architect_status").get("active", false)):
			game.call("toggle_architect")
		if pantry.is_empty():
			finish()
			return
		pantry_id = str(pantry.site)
		pantry_entry = colony.call("building_interact_tile", pantry_id)
		if not bool(colony.call("add_storage", pantry_id, BERRY, 2 * batch).get("ok", false)):
			finish()
			return
		var ordinary: Dictionary = game.call("preview_selected_meal_trip", stove_id, id)
		if not ck(ordinary.get("storage") == pantry_id and ordinary.get("tile") == pantry_entry,
				"the visible reachable pantry still outranks farm berries"):
			finish()
			return
		var blocked: bool = bool(game.call("debug_block_tile", pantry_entry))
		var refused: Dictionary = game.call("_plan_direct", actor.call("world_tile"), pantry_entry, 1024)
		var after_block: Dictionary = game.call("preview_selected_meal_trip", stove_id, id)
		if not ck(blocked and not bool(refused.get("ok", false)) \
				and str(refused.get("reason", "")).get_slice(":", 0) == "target_blocked" \
				and after_block.get("tile") == source
				and str(after_block.get("storage", "")).is_empty(),
				"a confirmed blocked pantry allows the selected cook to use existing harvested field berries"):
			finish()
			return
		var single := {"work_kind": "produce_fetch", "item": BERRY, "count": batch}
		var short_batch := single.duplicate()
		short_batch["count"] = batch - 1
		var ambiguous := single.duplicate()
		ambiguous["alternate_fetch"] = {"storage": "not-measured"}
		var primary_refusal := {"ok": false, "reason": "no_path: primary only"}
		var budget_refusal := {"ok": false, "reason": "budget_exhausted: measurement incomplete"}
		var data_refusal := {"ok": false, "reason": "data_unavailable: measurement incomplete"}
		if not ck(bool(game.call("_may_probe_named_farm_berry_fallback", single, primary_refusal, {}, 2))
				and not bool(game.call("_may_probe_named_farm_berry_fallback", short_batch, primary_refusal, {}, 2))
				and not bool(game.call("_may_probe_named_farm_berry_fallback", ambiguous, primary_refusal, {}, 2))
				and not bool(game.call("_may_probe_named_farm_berry_fallback", single, budget_refusal, {}, 2))
				and not bool(game.call("_may_probe_named_farm_berry_fallback", single, data_refusal, {}, 2))
				and not bool(game.call("_may_probe_named_farm_berry_fallback", single, primary_refusal, {}, 1))
				and not bool(game.call("_may_probe_named_farm_berry_fallback", single, primary_refusal,
					{"item_type_id": BERRY, "count": 1}, 2)),
				"policy rejects ambiguous alternate, incomplete probes, spent call budget and occupied hands"):
			finish()
			return
	rows = await open_site(stove.tile)
	row = row_index(rows, COOK)
	if row < 0:
		finish()
		return
	await click_row(row)
	if not ck(str(scheduler.call("owner_of", pickup_key)) == id
		and str(scheduler.call("owner_of", "produce:" + stove_id)) == id
		and str(actor.get("work_kind")) == "produce_fetch"
		and int(game.call("ground_item_count", source, BERRY)) == loose,
		"after releasing the seed order a real cook command assigns that byproduct to the selected resident"):
		finish()
		return
	hud.call("refresh_now")
	var panel: Label = hud.get_node("SitesPanel")
	var cooking_rows: Array = game.call("production_report", stove_id)
	var order: Dictionary = cooking_rows[0]
	var personal: Dictionary = order.get("personal_meal", {})
	if not ck(str(personal.get("status", "")) == "fetching input"
		and not bool(order.get("enabled", true)) and float(order.get("progress", -1.0)) == 0.0
		and panel.text.contains("Personal meal: %s · fetching input" % str(personal.get("name", "")))
		and panel.text.contains("Shared order: order off"),
		"the live production panel names the personal cook fetching and distinguishes the still-off shared bill"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var cooked := 0
	var saw_carrier := false
	var saw_cooking := false
	for elapsed in 1500:
		var cargo: Dictionary = colony.call("cargo_of", id)
		saw_carrier = saw_carrier or (cargo.get("item_type_id", "") == BERRY and int(cargo.get("count", 0)) == batch)
		if not saw_cooking and bool(actor.call("is_working")):
			hud.call("refresh_now")
			saw_cooking = panel.text.contains("Personal meal: %s · working " % str(personal.get("name", "")))
		cooked = 0
		for tile: Vector2i in game.call("_production_output_cells", entry):
			cooked += maxi(0, int(game.call("ground_item_count", tile, MEAL)))
		if cooked > 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var settings: Object = game.get("work_settings")
	ck(saw_carrier and cooked == 1 and int(game.call("ground_item_count", source, BERRY)) == loose - batch
		and int(colony.call("cargo_total", BERRY)) == 0
		and int(game.call("plant_cell_anywhere", source).get("species", -1)) == Plant.BERRY_BUSH
		and settings.get("farm_marks").has(source) and settings.get("stockpile_tiles").is_empty()
		and (int(colony.call("storage_total", pantry_id, BERRY)) == 2 * batch if blocked_pantry_mode \
			else (colony.call("storage_ids") as Array).is_empty()) \
		and (colony.call("cargo_of", other_id) as Dictionary).is_empty(),
		"the selected carrier picks up one actual harvest batch before cooking exactly one meal, without drawing from the pantry or erasing the crop")
	hud.call("refresh_now")
	ck(saw_cooking and not panel.text.contains("Personal meal:") and not bool(colony.call("production_enabled", stove_id)),
		"live cooking is shown only while active; the shared bill remains off after the real meal")
	finish()
