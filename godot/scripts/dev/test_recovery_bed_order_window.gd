extends SceneTree

## Native rest-until-healed order with a controlled small injury and finished bed.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var cancel_active_mode := false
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
	print("RECOVERY_BED_ORDER %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_RECOVERY_BED_ORDER passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == (9 if cancel_active_mode else 8) else 1)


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
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-recovery-bed-order.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-recovery-bed-order-") \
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

const Health := preload("res://scripts/world/health_config.gd")
const Rest := preload("res://scripts/world/rest_config.gd")


func menu_at(tile: Vector2i) -> Array:
	hud.call("close_context_menu")
	return await open_site(tile)


func recovery_card_line() -> String:
	# Refresh the real HUD on the current simulation state without waiting for its timer.
	hud.call("_refresh")
	var card := hud.get_node_or_null("ColonistCard") as Label
	return card.text.get_slice("\n", 0) if card != null else ""


func choose_recovery(tile: Vector2i) -> bool:
	var row := row_index(await menu_at(tile), "recover_at_bed")
	if row < 0:
		return false
	await click_row(row)
	return true


func run() -> void:
	cancel_active_mode = OS.get_cmdline_user_args() == PackedStringArray(["--uf-cancel-active-recovery"])
	if not cancel_active_mode and OS.get_cmdline_user_args() != PackedStringArray(["--uf-recovery-bed-order"]) \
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
	for _frame in 250:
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
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	hud = game.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	for resident in ids:
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
	var fixture := build_fixture(here, colony, [Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3),
		Vector2i(2, 1), Vector2i(-2, 1)], Buildings.TYPE_WOOD_BED)
	if fixture.is_empty():
		finish()
		return
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	var goal: Vector2i = fixture.tile
	var card: Rect2 = hud.call("colonist_strip_button_rect", id)
	if not card.has_area():
		finish()
		return
	await mouse(card.get_center())
	colony.call("set_energy_value", id, Rest.MAX_ENERGY)
	colony.call("set_food_value", id, 95.0)
	colony.call("apply_damage", id, 0.03)
	var injured: float = colony.call("health_value", id)
	var rows := await menu_at(goal)
	var index := row_index(rows, "recover_at_bed")
	var notes: Array = hud.call("context_menu_notes")
	var ordinary_hint := game.tr("This resident is well rested and does not need to rest yet")
	if not ck(index >= 0 and row_index(rows, "rest_at_bed") < 0 and injured < Health.MAX_HEALTH \
			and ordinary_hint not in notes,
			"a fed, awake injured resident with full energy can choose bed recovery without an ordinary-rest warning"):
		finish()
		return
	await click_row(index)
	if not ck(str(actor.get("work_source")) == "chosen_recovery_bed_travel" and bool(actor.get("has_move_target")) \
			and actor.get("path_goal_tile") == goal and not bool(actor.get("is_resting")) \
			and is_equal_approx(float(colony.call("health_value", id)), injured) \
			and game.tr("Going to bed to recover") in recovery_card_line(),
			"real menu starts a travel-to-recover order and the resident card distinguishes it"):
		finish()
		return
	game.call("set_simulation_paused", false)
	var recovered_in_bed := false
	for _frame in 900:
		if bool(actor.get("is_resting")) and actor.call("world_tile") == goal \
				and float(colony.call("health_value", id)) > injured:
			recovered_in_bed = true
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(recovered_in_bed and str(actor.get("work_source")) == "chosen_recovery_bed_rest" \
			and float(colony.call("energy_value", id)) >= Rest.REST_END_THRESHOLD \
			and float(colony.call("health_value", id)) < Health.MAX_HEALTH \
			and game.tr("Recovering in bed") in recovery_card_line(),
			"real healing starts on the exact bed and the resident card reports recovery"):
		finish()
		return
	game.set("simulation_scale", 4.0)
	game.call("set_simulation_paused", false)
	for _frame in 900:
		if not bool(actor.get("is_resting")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	game.set("simulation_scale", 1.0)
	if not ck(not bool(actor.get("is_resting")) \
			and is_equal_approx(float(colony.call("health_value", id)), Health.MAX_HEALTH) \
			and game.tr("Recovering in bed") not in recovery_card_line(),
			"full health ends the order and removes the recovery status from the resident card"):
		finish()
		return
	# The resident is awake and still physically covers the bed's pointer
	# hit following normal recovery. Set only test energy/appetite.
	colony.call("set_energy_value", id, 60.0)
	colony.call("set_food_value", id, 95.0)
	rows = await menu_at(goal)
	var rest_row := row_index(rows, "rest_at_bed")
	var target: Dictionary = game.get("_context_target")
	if not ck(actor.call("world_tile") == goal and str(target.get("kind", "")) == "colonist" \
			and str(target.get("id", "")) == id and rest_row >= 0 \
			and str(target.get("offered_bed", "")) == str(fixture.site) \
			and str(target.get("offered_bed_actor", "")) == id,
			"selected resident pointer hit no longer hides the ordinary bed order"):
		finish()
		return
	await click_row(rest_row)
	# Ordinary in-place rest calls start_rest(), which cancels work and
	# clears work_source. Recovery is the only branch that sets a tag here.
	if not ck(bool(actor.get("is_resting")) and actor.call("world_tile") == goal \
			and str(game.call("selected_colonist_id")) == id and not bool(actor.get("has_move_target")) \
			and str(actor.get("work_source")).is_empty() and not actor.has_meta("selected_recovery_bed"),
			"real ordinary bed click starts rest at the covered bed without a healing order"):
		finish()
		return
	actor.call("stop_rest")
	colony.call("set_energy_value", id, Rest.MAX_ENERGY)
	colony.call("apply_damage", id, 0.07)
	colony.call("set_food_value", id, Health.RECOVERY_MIN_FOOD)
	rows = await menu_at(goal)
	var hunger_offer: Dictionary = game.call("context_actions_at_screen", point(goal))
	var hunger_notes: Array = hunger_offer.get("notes", [])
	var unfed_ineligible := row_index(rows, "recover_at_bed") < 0 \
		and str(hunger_offer.get("target", {}).get("kind", "")) == "colonist" \
		and game.tr("This resident needs to eat before resting") in hunger_notes
	colony.call("set_food_value", id, 75.0)
	if not await choose_recovery(goal):
		finish()
		return
	var before_hunger: float = colony.call("health_value", id)
	colony.call("set_food_value", id, Health.RECOVERY_MIN_FOOD)
	game.call("set_simulation_paused", false)
	await frames(8)
	game.call("set_simulation_paused", true)
	if not ck(unfed_ineligible and not bool(actor.get("is_resting")) \
			and is_equal_approx(float(colony.call("health_value", id)), before_hunger),
			"insufficient nutrition both hides the order and stops a running one without granting health"):
		finish()
		return
	colony.call("set_food_value", id, 75.0)
	if not await choose_recovery(goal):
		finish()
		return
	if cancel_active_mode:
		rows = await menu_at(goal)
		var cancel_row := row_index(rows, "cancel_chosen_bed")
		if cancel_row >= 0:
			await click_row(cancel_row)
		if not ck(cancel_row >= 0 and not bool(actor.get("is_resting")) \
				and not actor.has_meta("selected_recovery_bed") and actor.call("world_tile") == goal, \
				"actual right-click stops only the selected recovery order without moving"):
			finish()
			return
		if not await choose_recovery(goal):
			finish()
			return
	var active: bool = bool(actor.get("is_resting")) and str(actor.get("work_source")) == "chosen_recovery_bed_rest"
	var before_move_hp: float = colony.call("health_value", id)
	var moved := false
	for offset in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]:
		var destination: Vector2i = goal + offset
		if not bool(game.call("is_tile_walkable", destination)):
			continue
		await menu_at(destination)
		if bool(actor.get("has_move_target")) and actor.get("path_goal_tile") == destination:
			moved = true
			break
	game.call("set_simulation_paused", false)
	await frames(12)
	game.call("set_simulation_paused", true)
	ck(active and moved and not bool(actor.get("is_resting")) and str(actor.get("work_source")) != "chosen_recovery_bed_rest" \
		and is_equal_approx(float(colony.call("health_value", id)), before_move_hp),
		"a new player movement replaces, rather than resurrecting, the private recovery order")
	finish()
