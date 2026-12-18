extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Text := preload("res://scripts/ui/player_text.gd")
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
	print("UF_BED_TRAVEL %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_BED_TRAVEL passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-bed-travel")


func screen(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func open_tile(origin: Vector2i) -> void:
	var world := World.tile_center_world(origin)
	game.call("debug_move_camera", world)
	await frames(4)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (screen(world) - aim) / zoom)
	await frames(4)
	await click(screen(world), MOUSE_BUTTON_RIGHT)





func click_option(action: String, title_prefix: String) -> bool:
	var actions: Array = hud.call("context_menu_actions")
	for i in actions.size():
		if str(actions[i].get("id", "")) != action:
			continue
		var entry := hud.find_child("Action_" + action, true, false) as Button
		if entry == null or not entry.is_visible_in_tree() or not entry.text.contains(title_prefix):
			return false
		await click((hud.call("context_menu_row_rect", i) as Rect2).get_center())
		return true
	return false


func inspect_bed(tile: Vector2i) -> Dictionary:
	game.call("inspect_at_screen", screen(World.tile_center_world(tile)))
	return game.call("inspect_target")


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-bed-travel"]) \
			or not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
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
	if not await menu_button("CreateColony"):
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
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	game.call("set_simulation_paused", true)
	await frames(45)
	var first := game.get_node("Colonists").get_child(0) as Node2D
	var person := str(first.get("stable_id"))
	var here: Vector2i = first.call("world_tile")
	var colony: Object = game.call("colony_object")
	var second := game.get_node("Colonists").get_child(1) as Node2D
	# The game refuses chosen-bed trips at the normal full-energy starting state.
	# Put both controlled residents below the rest-end threshold, but above auto rest.
	if not bool(colony.call("set_energy_value", person, 70.0)) \
			or not bool(colony.call("set_energy_value", str(second.get("stable_id")), 70.0)):
		finish()
		return
	var tile := Vector2i(32767, 32767)
	for d in [Vector2i(4, 0), Vector2i(-4, 0), Vector2i(0, 4), Vector2i(0, -4)]:
		var p: Vector2i = here + d
		if game.call("tile_state", p) == World.VISIBLE and game.call("tile_state", p + Vector2i.DOWN) == World.VISIBLE \
				and bool(game.call("find_path", here, p, 256).get("ok", false)) \
				and bool(colony.call("place_building", "wood_bed", p).get("ok", false)):
			tile = p
			break
	if tile.x == 32767:
		finish()
		return
	game.call("select_colonist", 0)
	await open_tile(tile)
	if not check(await click_option("rest_at_bed", "Rest in this bed") \
			and bool(first.get("has_move_target")) and first.get("path_goal_tile") == tile,
			"the actual menu starts a chosen walk to a completed bed"):
		finish()
		return
	game.call("select_colonist", 1)
	await open_tile(tile)
	var hovered: Dictionary = game.call("context_actions_at_screen", screen(World.tile_center_world(tile)))
	check(not has_action("rest_at_bed") and (hovered.get("notes", []) as Array).has("On the way to this bed: %s" % person),
		"the second resident sees who reserved the bed and cannot select it")
	var card := inspect_bed(tile)
	check(str(card.get("bed_traveler", "")) == person and Text.inspection_lines(card).contains("On the way to this bed: %s" % person),
		"the inspection labels travel rather than sleep")
	first.call("stop")
	card = inspect_bed(tile)
	check(str(card.get("bed_traveler", "")).is_empty() and str(card.get("bed_sleeper", "")).is_empty(),
		"stopping the actual route releases the travel label")
	game.call("select_colonist", 0)
	await open_tile(tile)
	if not await click_option("rest_at_bed", "Rest in this bed"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for frame in 600:
		if bool(first.get("is_resting")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	card = game.call("inspect_target")
	check(str(card.get("bed_traveler", "")).is_empty() and str(card.get("bed_sleeper", "")) == person \
			and Text.inspection_lines(card).contains("Resting here: %s" % person),
		"real arrival replaces travel with the existing sleeping label")
	finish()


func has_action(id: String) -> bool:
	for row: Dictionary in hud.call("context_menu_actions"):
		if row.get("id", "") == id:
			return true
	return false
