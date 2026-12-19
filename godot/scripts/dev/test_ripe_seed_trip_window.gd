extends SceneTree

## Seed a farm square directly from a real nearby ripe plant without reserved stock.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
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
	print("RIPE_SEED_TRIP %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_RIPE_SEED_TRIP passed=%d total=%d" % [passed, total])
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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-ripe-seed-trip.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-ripe-seed-trip-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


const Plant := preload("res://scripts/world/plant_types.gd")
const Ecology := preload("res://scripts/world/plant_ecology.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Food := preload("res://scripts/world/food_config.gd")


func berry_cargo(colony: Object, id: String) -> int:
	var value: Dictionary = colony.call("cargo_of", id)
	return int(value.get("count", 0)) if value.get("item_type_id") == Food.FOOD_ITEM_ID else 0


func exact_harvest_event(source: Vector2i, after: float) -> bool:
	var data: Object = game.call("chunk_data", Coords.world_to_chunk(source))
	if data == null:
		return false
	var cell := Ecology.cell_index(Coords.world_to_local_tile(source))
	for event: Dictionary in data.call("plant_history_events_in_time_order"):
		if event.get("kind") == Ecology.HISTORY_HARVEST and int(event.get("cell", -1)) == cell \
				and float(event.get("time", 0.0)) >= after and is_equal_approx(float(event.get("amount", 0.0)), 1.0):
			return true
	return false


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-ripe-seed-trip"]) \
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
	for frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	await frames(120)
	game.call("set_simulation_paused", true)
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var other_id := str(ids[1])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var other: Node2D = game.call("_colonist_by_id", other_id)
	var here: Vector2i = actor.call("world_tile")
	hud = game.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	var colony: Object = game.call("colony_object")
	var scheduler: Object = game.get("scheduler")
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
	var plots: Array[Vector2i] = []
	for y in range(-2, 3):
		for x in range(-2, 3):
			var tile := here + Vector2i(x, y)
			if tile in [here, other.call("world_tile")] or bool(game.call("has_ground_items", tile)) \
					or not bool(game.call("_plantable_farm_tile", tile)) \
					or not bool(game.call("_plan_adjacent", here, tile, 4, 1024).get("ok", false)):
				continue
			plots.append(tile)
			if plots.size() == 3:
				break
		if plots.size() == 3:
			break
	if plots.size() != 3 or not bool(game.call("debug_set_plant", plots[0], Plant.BERRY_BUSH, 18.0)) \
			or int(game.call("mark_farm_rect", plots[1], plots[1], false)) != 1 \
			or int(game.call("mark_farm_rect", plots[2], plots[2], false)) != 1:
		finish()
		return
	var first := plots[1]
	var second := plots[2]
	var card: Rect2 = hud.call("colonist_strip_button_rect", id)
	if not card.has_area():
		finish()
		return
	await mouse(card.get_center())
	var local_pause := row_index(await open_site(first), "farm_pause_tile")
	if local_pause < 0:
		finish()
		return
	await click_row(local_pause)
	var initial: Dictionary = game.call("_farm_seed_trip_offer", id, first)
	if not ck(initial.has("plant_key") and berry_cargo(colony, id) == 0 \
			and (colony.call("storage_ids") as Array).is_empty(),
			"an empty paused farm square offers a real visible shrub when there is no held or stored seed"):
		finish()
		return
	var source: Vector2i = initial.entry
	var bush_claim := str(initial.plant_key)
	var farm_claim: String = game.call("_sow_key", first)
	if not bool(scheduler.call("claim", bush_claim, other_id)):
		finish()
		return
	var reserved: Dictionary = game.call("_farm_seed_trip_offer", id, first)
	if not ck(reserved.is_empty() or reserved.get("entry") != source, "never offer a shrub already reserved by another worker"):
		finish()
		return
	scheduler.call("release", bush_claim, other_id)
	var row := row_index(await open_site(first), "fetch_seed_and_sow")
	if row < 0:
		finish()
		return
	var started: float = game.call("simulation_time")
	await click_row(row)
	var ticket := int(actor.get_meta("manual_sow_ticket", 0))
	if not ck(ticket > 0 and str(actor.get("work_kind")) == "sow_fetch" and actor.get("work_tile") == source \
			and str(scheduler.call("owner_of", bush_claim)) == id and str(scheduler.call("owner_of", farm_claim)) == id \
			and berry_cargo(colony, id) == 0 and int(game.call("ground_item_count", source, Food.FOOD_ITEM_ID)) == 0,
			"the actual menu gives the same resident two physical claims without awarding a berry"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var same_ticket := false
	for _frame in 900:
		if berry_cargo(colony, id) == 1 and str(actor.get("work_kind")) == "sow" and actor.get("work_tile") == first:
			same_ticket = int(actor.get_meta("manual_sow_ticket", 0)) == ticket \
				and str(scheduler.call("owner_of", farm_claim)) == id and str(scheduler.call("owner_of", bush_claim)).is_empty()
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(same_ticket and exact_harvest_event(source, started) \
			and int(game.call("ground_item_count", source, Food.FOOD_ITEM_ID)) == 0,
			"one berry comes from a real one-biomass history event and immediately stays with the same worker and ticket"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var planted := false
	for _frame in 900:
		var result: Dictionary = game.call("plant_cell_anywhere", first)
		if int(result.get("species", 0)) == Plant.BERRY_BUSH:
			planted = true
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(planted and berry_cargo(colony, id) == 0 and str(scheduler.call("owner_of", farm_claim)).is_empty(),
			"the chosen paused plot really grows a berry bush after consuming the single collected seed"):
		finish()
		return
	var second_offer: Dictionary = game.call("_farm_seed_trip_offer", id, second)
	if not second_offer.has("plant_key"):
		finish()
		return
	row = row_index(await open_site(second), "fetch_seed_and_sow")
	if row < 0:
		finish()
		return
	await click_row(row)
	var second_ticket := int(actor.get_meta("manual_sow_ticket", 0))
	game.call("set_simulation_paused", false)
	for _frame in 900:
		if berry_cargo(colony, id) == 1 and str(actor.get("work_kind")) == "sow":
			break
		await process_frame
	game.call("set_simulation_paused", true)
	row = row_index(await open_site(second), "cancel_named_sow")
	if row < 0 or second_ticket <= ticket:
		finish()
		return
	await click_row(row)
	var second_cell: Dictionary = game.call("plant_cell_anywhere", second)
	ck(berry_cargo(colony, id) == 1 and not bool(actor.get("has_work_target")) \
			and int(second_cell.get("species", -1)) == Plant.NONE \
			and str(scheduler.call("owner_of", str(game.call("_sow_key", second)))).is_empty() \
			and str(scheduler.call("owner_of", str(second_offer.plant_key))).is_empty(),
			"real cancellation preserves a berry already picked and releases both local claims")
	finish()
