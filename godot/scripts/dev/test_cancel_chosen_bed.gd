extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const World := preload("res://scripts/world/exploration_state.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var selection_only := false

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	if pressed:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if dragging else 0
	root.push_input(event, true)
	await process_frame

func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, shift := false) -> void:
	await motion(at, at)
	await button(at, which, true, shift)
	await button(at, which, false, shift)

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true

func check(ok: bool, label: String) -> bool:
	total += 1
	if ok:
		passed += 1
	print("GROUP_INPUT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	if selection_only:
		print("UF_SINGLE_BED_SELECTION passed=%d total=%d" % [passed, total])
		quit(0 if total == 4 and passed == total else 1)
		return
	print("UF_CANCEL_CHOSEN_BED passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)

func visible_button(name: String) -> Button:
	var b := hud.find_child(name, true, false) as Button
	return b if b != null and b.is_visible_in_tree() and not b.disabled else null

func click_named(name: String) -> bool:
	var b := visible_button(name)
	if b == null:
		return false
	await click(b.get_global_rect().get_center())
	return true

func run() -> void:
	selection_only = OS.get_cmdline_user_args().has("--single-bed-selection-only")
	if not exact_native_window("uf-cancel-chosen-bed") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(20)
	if not await menu_button("ColoniesButton"):
		finish()
		return
	await frames(8)
	if not check(await menu_button("CreateColony"), "official menu fresh colony with original identities"):
		finish()
		return
	for i in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	TranslationServer.set_locale("en")
	await frames(55)
	if bool(hud.call("guide_visible")):
		if not await click_named("GuideStartButton"):
			finish()
			return
	if not bool(game.call("is_simulation_paused")):
		await click_named("PauseButton")
	var colony: Object = game.call("colony_object")
	var citizens := game.get_node("Colonists")
	var actor: Node2D = citizens.get_child(0)
	var other: Node2D = citizens.get_child(1)
	var id := str(actor.get("stable_id"))
	var origin: Vector2i = actor.call("world_tile")
	var site := choose_bed_site(colony, origin)
	if site.x == 32767:
		finish()
		return
	var made: Dictionary = game.call("place_building", "wood_bed", site)
	if not check(bool(made.get("ok", false)) and bool(game.call("is_building_complete", made.get("id", "")))
			and game.call("debug_set_energy", id, 55.0), "completed empty bed and mid-rest energy fixture"):
		finish()
		return
	if selection_only:
		await check_single_bed_selection(actor, other, site)
		finish()
		return
	await click(await copy_point(origin))
	if not check(game.call("selected_colonist_ids") == [id], "real pointer selects just the tired resident"):
		finish()
		return
	await click(await copy_point(site), MOUSE_BUTTON_RIGHT)
	if not await click_action("rest_at_bed"):
		finish()
		return
	if not check(str(actor.get("work_source")) == "chosen_bed_travel"
			and (game.call("_occupied_bed_tiles", other) as Dictionary).has(site),
			"real selected order reserves destination through the active bed path"):
		finish()
		return
	await click(await copy_point(origin), MOUSE_BUTTON_RIGHT)
	var before_energy: float = colony.call("energy_value", id)
	var other_goal: Vector2i = other.get("path_goal_tile")
	var claims: Dictionary = game.call("work_claims")
	var canceled := await click_action("cancel_chosen_bed")
	check(canceled and not bool(actor.get("has_move_target")) and not bool(actor.get("is_resting"))
		and not (game.call("_occupied_bed_tiles", other) as Dictionary).has(site)
		and other.get("path_goal_tile") == other_goal and game.call("work_claims") == claims
		and is_equal_approx(float(colony.call("energy_value", id)), before_energy),
		"one real cancel releases the chosen bed without changing the other resident, energy, or work claims")
	finish()

func check_single_bed_selection(actor: Node2D, other: Node2D, site: Vector2i) -> void:
	var id := str(actor.get("stable_id"))
	var both: Array[String] = [id, str(other.get("stable_id"))]
	var before_actor: Vector2i = actor.get("path_goal_tile")
	var before_moving := bool(actor.get("has_move_target"))
	var before_other: Vector2i = other.get("path_goal_tile")
	game.call("_set_world_selection", both, id)
	var point := await copy_point(site)
	await click(point, MOUSE_BUTTON_RIGHT)
	var offered := false
	for action: Dictionary in hud.call("context_menu_actions"):
		offered = offered or action.get("id") == "rest_at_bed"
	if not check(not offered and (hud.call("context_menu_notes") as Array).has("Select one colonist to choose a bed")
			and game.call("selected_colonist_ids") == both
			and bool(actor.get("has_move_target")) == before_moving and actor.get("path_goal_tile") == before_actor
			and other.get("path_goal_tile") == before_other, "group sees guidance and neither resident is moved"):
		return
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.physical_keycode = KEY_ESCAPE
	escape.pressed = true
	root.push_input(escape, true)
	await process_frame
	escape = InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.physical_keycode = KEY_ESCAPE
	root.push_input(escape, true)
	await process_frame
	var single: Array[String] = [id]
	game.call("_set_world_selection", single, id)
	await click(point, MOUSE_BUTTON_RIGHT)
	var ordered := await click_action("rest_at_bed")
	check(ordered and str(actor.get("work_source")) == "chosen_bed_travel"
		and other.get("path_goal_tile") == before_other, "same bed uses real menu for the sole selected resident")


func click_action(id: String) -> bool:
	var actions: Array = hud.call("context_menu_actions")
	for row in actions.size():
		if actions[row].get("id") == id:
			await click((hud.call("context_menu_row_rect", row) as Rect2).get_center())
			return true
	return false

func choose_bed_site(colony: Object, origin: Vector2i) -> Vector2i:
	for delta: Vector2i in [Vector2i(-3, 0), Vector2i(3, 0), Vector2i(0, -3), Vector2i(0, 3)]:
		var cell := origin + delta
		var occupied_actor := false
		for resident in game.get_node("Colonists").get_children():
			occupied_actor = occupied_actor or resident.call("world_tile") == cell
		if not occupied_actor and game.call("tile_state", cell) == World.VISIBLE and bool(colony.call("can_place", "wood_bed", cell).get("ok", false)) \
				and bool((game.call("_plan_direct", origin, cell, 1024) as Dictionary).get("ok", false)):
			return cell
	return Vector2i(32767, 32767)

func copy_point(tile: Vector2i) -> Vector2:
	var world := World.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await frames(5)
	return root.get_canvas_transform() * world

static func exact_native_window(prefix: String) -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home(prefix + ".") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with(prefix + "-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()
