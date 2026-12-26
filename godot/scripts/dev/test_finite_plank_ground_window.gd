extends SceneTree

## Controlled two-resident carpentry fixture; orders use the actual workshop menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var stage := 0
var verify_first_storehouse := "--first-storehouse" in OS.get_cmdline_user_args()


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("FINITE_PLANK_GROUND %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_FINITE_PLANK_STAGE %d" % stage)
	print("UF_FINITE_PLANK_GROUND passed=%d total=%d" % [passed, total])
	var expected := 8 if verify_first_storehouse else 4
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
	if verify_first_storehouse:
		return Guard.exact_native_window("uf-log-plank-storehouse")
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-finite-plank-ground.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-finite-plank-ground-") \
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

func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	stage = 1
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
	stage = 2
	hud = game.get_node("HUD")
	await frames(125)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var other_id := str(ids[1])
	var worker: Node2D = game.call("_colonist_by_id", id)
	var other: Node2D = game.call("_colonist_by_id", other_id)
	var here: Vector2i = worker.call("world_tile")
	var colony: Object = game.call("colony_object")

	stage = 3
	var box := build_fixture(here, colony, [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2)], Buildings.TYPE_WOOD_WORKSHOP)
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	if box.is_empty():
		finish()
		return
	var workshop := str(box.site)
	var copy: Dictionary = game.call("duplicate_work_profile", game.call("work_profile_of", other_id))
	if not copy.get("ok", false) or not bool(game.call("assign_work_profile", [other_id], copy.id).get("ok", false)):
		finish()
		return
	for resident: String in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", resident, job, 1 if resident == id and job == Settings.JOB_PRODUCTION else 0)
		var actor: Object = game.call("_colonist_by_id", resident)
		game.call("_release_auto", actor)
		actor.call("stop")
	game.call("debug_set_food", id, 100.0)
	game.call("debug_set_energy", id, 100.0)
	stage = 4
	var source := here
	for delta: Vector2i in [Vector2i(-3, -1), Vector2i(-2, -2), Vector2i(3, -2), Vector2i(0, -3), Vector2i(2, 2)]:
		var tile := here + delta
		if bool(game.call("_stockpile_ground", tile)) and not bool(game.call("has_ground_items", tile)) \
				and bool(game.call("find_path", here, tile, 256).get("ok", false)):
			source = tile
			break
	if source == here or not bool(game.call("_add_ground_items", source, Items.ID_WOOD_LOG, 4).get("ok", false)) \
			or not await choose_actor(worker, id):
		finish()
		return
	stage = 5

	stage = 5
	if verify_first_storehouse:
		var center_before: Vector2i = colony.call("building_interact_tile", workshop)
		if not (colony.call("storage_ids") as Array).is_empty() or not _plank_output_snapshots(center_before).is_empty():
			finish()
			return
	if int(game.call("mark_stockpile_rect", source, source, false)) != 1:
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	var source_key := str(game.call("_ground_pickup_key", source))
	if not bool(scheduler.call("claim", source_key, other_id)):
		finish()
		return
	var rows := await open_site(box.tile)
	var row := row_index(rows, "production_4")
	if row >= 0:
		await click_row(row)
	if not ck(row >= 0 and bool(colony.call("production_enabled", workshop))
			and int(colony.call("production_remaining", workshop)) == 4,
			"the ordinary visible menu starts the player's finite four-plank bill"):
		finish()
		return
	stage = 6
	game.call("set_simulation_paused", false)
	await frames(160)
	if not ck(str(scheduler.call("owner_of", source_key)) == other_id
			and int(game.call("ground_item_count", source, Items.ID_WOOD_LOG)) == 4
			and int(colony.call("production_remaining", workshop)) == 4,
			"the existing reservation is not stolen"):
		finish()
		return
	scheduler.call("release", source_key, other_id)
	stage = 7
	var saw_cargo := false
	var saw_claim := false
	var output := 0
	var center: Vector2i = colony.call("building_interact_tile", workshop)
	for i in range(2700):
		var cargo: Dictionary = colony.call("cargo_of", id)
		saw_cargo = saw_cargo or (cargo.get("item_type_id", "") == Items.ID_WOOD_LOG and int(cargo.get("count", 0)) == 1)
		saw_claim = saw_claim or str(scheduler.call("owner_of", source_key)) == id
		var cells: Array = game.call("_production_output_cells", center)
		output = 0
		for cell: Vector2i in cells:
			output += int(game.call("ground_item_count", cell, Items.ID_WOOD_PLANK))
		if output >= 4:
			break
		await process_frame
	ck(saw_claim and saw_cargo and not bool(colony.call("is_storage_building", workshop)),
		"ordinary dispatch actually reserves and takes real ground wood into cargo")
	ck(output == 4 and int(game.call("ground_item_count", source, Items.ID_WOOD_LOG)) == 0
		and (colony.call("cargo_of", id) as Dictionary).is_empty()
		and not bool(colony.call("production_enabled", workshop))
		and int(colony.call("production_remaining", workshop)) == 0
		and str(scheduler.call("owner_of", source_key)).is_empty(), "four actual ground logs make exactly four boards and stop")
	if verify_first_storehouse:
		if total == passed:
			await _deliver_produced_boards(colony, workshop, worker, id, center)
	finish()


## Read the exact physical stack IDs written by the workshop; never insert an output item.
func _plank_output_snapshots(center: Vector2i) -> Dictionary:
	var snapshots := {}
	var streamer: Object = game.get("_streamer")
	for cell: Vector2i in (game.call("_production_output_cells", center) as Array):
		if int(game.call("ground_item_count", cell, Items.ID_WOOD_PLANK)) <= 0:
			continue
		var capture: Dictionary = streamer.call("capture_ground_items_at", cell, Items.ID_WOOD_PLANK)
		if bool(capture.get("ok", false)) and not (capture.get("stacks", []) as Array).is_empty():
			snapshots[cell] = (capture.stacks as Array).duplicate(true)
	return snapshots


func _first_storage_blueprint(worker: Node2D, original: Dictionary) -> Dictionary:
	var here: Vector2i = worker.call("world_tile")
	if not bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	var chosen: Dictionary = game.call("choose_building", Buildings.TYPE_WOOD_STOREHOUSE)
	if not bool(chosen.get("ok", false)):
		return {}
	for diameter in range(2, 6):
		for dy in range(-diameter, diameter + 1):
			for dx in range(-diameter, diameter + 1):
				if maxi(absi(dx), absi(dy)) != diameter:
					continue
				var tile := here + Vector2i(dx, dy)
				if int(game.call("tile_state", tile)) != World.VISIBLE \
						or not bool((game.call("blueprint_preview_at", tile) as Dictionary).get("valid", false)):
					continue
				var goal := Buildings.interact_tile(Buildings.TYPE_WOOD_STOREHOUSE, tile)
				var suitable := true
				for cell: Vector2i in original:
					if cell == tile or cell == tile + Vector2i.RIGHT or cell.distance_squared_to(goal) > 64 \
							or not bool(game.call("_blueprint_log_visible_plan", cell, goal).get("ok", false)):
						suitable = false
						break
				if not suitable:
					continue
				var placed: Dictionary = game.call("place_blueprint_at", tile)
				if bool(placed.get("ok", false)):
					if bool((game.call("architect_status") as Dictionary).get("active", false)):
						game.call("toggle_architect")
					return {"id": str(placed.id), "tile": tile}
	return {}


func _deliver_produced_boards(colony: Object, workshop: String, worker: Node2D, id: String, center: Vector2i) -> void:
	game.call("set_simulation_paused", true)
	stage = 8
	var original := _plank_output_snapshots(center)
	var output := 0
	for cell: Vector2i in original:
		output += int(game.call("ground_item_count", cell, Items.ID_WOOD_PLANK))
	if not ck(output == 4 and not original.is_empty() and (colony.call("storage_ids") as Array).is_empty(),
			"four traceable boards landed from the bill before any storage exists"):
		return
	var blueprint := _first_storage_blueprint(worker, original)
	var site := str(blueprint.get("id", ""))
	var initial_delivery: Dictionary = colony.call("delivered_of", site)
	if not ck(not site.is_empty() and int(colony.call("missing_materials", site).get(Items.ID_WOOD_PLANK, 0)) == 4
			and initial_delivery.values().all(func(amount: Variant) -> bool: return int(amount) == 0),
			"the first storage blueprint starts empty; no material is injected"):
		return
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 0)
	game.call("set_work_priority", id, Settings.JOB_HAULING, 1)
	if not await choose_actor(worker, id):
		return
	var delivered := 0
	var traced := true
	for _trip in range(4):
		var rows := await open_site(blueprint.tile)
		var row := row_index(rows, "fetch_blueprint_planks")
		var context: Dictionary = game.call("context_target")
		var offer: Dictionary = context.get("offered_blueprint_plank_fetch", {})
		var ground: Vector2i = offer.get("ground_tile", Vector2i(32767, 32767))
		var captured: Array = offer.get("ground_stacks", [])
		if row < 0 or not original.has(ground) or captured.is_empty():
			traced = false
			break
		# Repeated trips may reduce counts. Underlying chunk stack IDs must still
		# belong to this workshop's original snapshot, not a substituted pile.
		var original_ids: Array = (original[ground] as Array).map(func(stack: Dictionary): return stack.get("stack_id"))
		for stack: Dictionary in captured:
			if stack.get("stack_id") == null or not original_ids.has(stack.get("stack_id")):
				traced = false
		if not traced:
			break
		var offered_count := int(offer.get("count", 0))
		if offered_count <= 0 or offered_count > 4 - delivered:
			traced = false
			break
		await click_row(row)
		game.call("set_simulation_paused", false)
		var deadline := Time.get_ticks_msec() + 20000
		var expected := delivered + offered_count
		while int(colony.call("delivered_of", site).get(Items.ID_WOOD_PLANK, 0)) < expected and Time.get_ticks_msec() < deadline:
			await process_frame
		game.call("set_simulation_paused", true)
		delivered = int(colony.call("delivered_of", site).get(Items.ID_WOOD_PLANK, 0))
		if delivered != expected or delivered == 4:
			break
	if not ck(traced and delivered == 4 and _plank_output_snapshots(center).is_empty()
			and (colony.call("cargo_of", id) as Dictionary).is_empty(),
			"ordinary right-click orders move exactly the original four boards into the blueprint"):
		return
	stage = 9
	game.call("set_work_priority", id, Settings.JOB_CONSTRUCTION, 1)
	game.call("set_simulation_paused", false)
	var build_deadline := Time.get_ticks_msec() + 30000
	while not bool(colony.call("is_complete", site)) and Time.get_ticks_msec() < build_deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	ck(bool(colony.call("is_complete", site)) and int(colony.call("storage_remaining", site)) > 0
			and (colony.call("storage_ids") as Array) == [site]
			and int(colony.call("production_remaining", workshop)) == 0,
			"ordinary construction opens the first usable storehouse; the workshop bill stays complete")
