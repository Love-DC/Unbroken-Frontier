extends SceneTree

## Controlled post-food boundary, from the official new-colony menu.
const World := preload("res://scripts/world/exploration_state.gd")
const FoodConfig := preload("res://scripts/world/food_config.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0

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
	print("UF_RESUME_REST_LOST_BED passed=%d total=%d" % [passed, total])
	quit(0 if total == 3 and passed == total else 1)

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
	if not exact_native_window("uf-resume-rest-lost-bed") \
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
	var bed := str(made.get("id", ""))
	# Model the recorded pre-meal bed and the completed final food cycle, not meal production.
	var pending: Dictionary = game.get("_bed_resume_after_more_food")
	pending[id] = bed
	var equipped := (bool(made.get("ok", false)) and bool(game.call("is_building_complete", bed))
		and bool(game.call("debug_set_energy", id, 55.0)) and bool(game.call("debug_set_food", id, FoodConfig.SEEK_THRESHOLD + 1.0)))
	if not check(equipped and not bool(colony.call("should_seek_food", id))
			and not bool(colony.call("should_rest", id)) and not bool(colony.call("should_end_rest", id))
			and bool(game.call("demolish_building", bed)) and (colony.call("get_building", bed) as Dictionary).is_empty(),
			"original bed is demolished during food interruption; neither rest threshold applies"):
		finish()
		return
	var other_tile: Vector2i = other.call("world_tile")
	var other_goal: Vector2i = other.get("path_goal_tile")
	var claims: Dictionary = game.call("work_claims").duplicate(true)
	var state_before: Array = game.call("building_ids")
	game.call("_finish_eat_cycle", actor, id, "")
	check(bool(actor.get("is_resting")) and actor.call("world_tile") == origin
		and is_equal_approx(float(colony.call("energy_value", id)), 55.0)
		and other.call("world_tile") == other_tile and other.get("path_goal_tile") == other_goal
		and game.call("work_claims") == claims and game.call("building_ids") == state_before
		and not pending.has(id), "no remaining bed: continue ground rest; keep work, energy and buildings unchanged")
	finish()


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
