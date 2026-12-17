extends SceneTree
## Player path only: the fixture does not reveal tiles, spawn ore, or move
## colonists directly. Use a disposable XDG profile and a rendered X11 window.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const TARGET := Vector2i(13, -11)
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, detail: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", detail)
	return ok

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func click(point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	root.warp_mouse(point)
	await frames(3)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.position = point
		e.global_position = point
		e.pressed = down
		root.push_input(e, true)
		await frames(3)

func click_button(name: String) -> bool:
	var button := current_scene.find_child(name, true, false) as BaseButton
	if not ck(button != null and button.is_visible_in_tree(), "formal menu button " + name):
		return false
	await click(button.get_global_rect().get_center())
	return true

func focus_tile(world: Node, tile: Vector2i) -> Vector2:
	var center: Vector2 = Memory.tile_center_world(tile)
	world.pan_camera(center - world.camera_position())
	await frames(8)
	return root.get_canvas_transform() * center

func esc() -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = KEY_ESCAPE
		e.pressed = down
		root.push_input(e, true)
		await frames(3)

func rows(hud: Node) -> String:
	var lines := PackedStringArray()
	for row in (hud.get("_context_rows") as Control).get_children():
		if row is Label and row.is_visible_in_tree():
			lines.append(row.text)
	return " / ".join(lines)

func walk(world: Node, actor: Node2D, hud: Node, tile: Vector2i) -> bool:
	var point := await focus_tile(world, tile)
	var hit: Dictionary = world.world_hit_at_screen(point)
	if not ck(hit.visible and hit.get("walkable", false) and hit.kind == "tile",
			"reachable visible open ground at " + str(tile)):
		return false
	await click(point, MOUSE_BUTTON_RIGHT)
	if not ck(not hud.context_menu_open() and world.colonist_navigation_state(0).get("path_goal_tile") == tile,
			"right-click directly orders walking without a context action"):
		return false
	for _i in 360:
		if actor.world_tile() == tile:
			return true
		await process_frame
	return false

func run() -> void:
	if Guard.exact_home("uf-fog-next-action.") == "" or DisplayServer.get_name() != "X11" \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	TranslationServer.set_locale("zh_CN")
	change_scene_to_file(MENU)
	await frames(18)
	if not await click_button("ColoniesButton") or not await click_button("CreateColony"):
		finish()
		return
	for _i in 200:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var world := current_scene
	if not ck(world != null and world.has_method("session_slot") and not world.load_failed(), "formal isolated new colony loads"):
		finish()
		return
	var hud := world.get_node("HUD")
	if hud.guide_visible():
		hud.dismiss_guide()
	world.set_simulation_paused(true)
	TranslationServer.set_locale("zh_CN")
	await frames(40)
	var actor := world.get_node("Colonists").get_child(0) as Node2D
	var mem: Object = world.map_memory()
	var point := await focus_tile(world, TARGET)
	if not ck(mem.get_state(TARGET) == Memory.UNEXPLORED and world.selected_colonist_id() != "",
			"selected founder sees an actually unknown destination"):
		finish()
		return
	var before: Dictionary = mem.serialize()
	var nav: Dictionary = world.colonist_navigation_state(0)
	for expectation in [["zh_CN", "不可见", "右键", "空地"], ["zh_TW", "不可見", "右鍵", "空地"],
			["en", "Not currently visible", "right-click", "open ground"], ["fr", "visible", "clic droit", "case libre"]]:
		TranslationServer.set_locale(expectation[0])
		await click(point, MOUSE_BUTTON_RIGHT)
		var actual := rows(hud)
		print("FOG ACTION ", expectation[0], ": ", actual)
		ck(hud.context_menu_open() and hud.context_menu_actions().is_empty()
			and actual.contains(expectation[1]), "visibility refusal remains explanation only")
		ck(actual.contains(expectation[2]) and actual.contains(expectation[3])
			and actual.contains("Échap" if expectation[0] == "fr" else "Esc"),
			"close popup, then right-click visible open ground")
		ck(root.get_visible_rect().encloses(hud.context_menu_rect()), "translated menu fits the window")
		ck(world.colonist_navigation_state(0) == nav and mem.serialize() == before,
			"right-click orders nothing and exposes no hidden map facts")
		await esc()
		ck(not hud.context_menu_open(), "Escape closes note before the next real input")
	world.set_player_simulation_speed(3.0)
	world.set_simulation_paused(false)
	if not ck(await walk(world, actor, hud, Vector2i(6, -4)), "colonist actually reaches first visible waypoint") \
			or not ck(await walk(world, actor, hud, Vector2i(12, -9)), "colonist actually reaches second visible waypoint"):
		finish()
		return
	world.set_simulation_paused(true)
	ck(mem.is_visible(TARGET) and mem.get_remembered_ore(TARGET).get("ore_id", 0) > 0,
		"natural scouting reveals the actual iron previously outside sight")
	point = await focus_tile(world, TARGET)
	await click(point, MOUSE_BUTTON_RIGHT)
	ck(hud.context_menu_actions().any(func(action): return action.get("id") == "mine"),
		"same point now offers a real mine command only after discovery")
	finish()

func finish() -> void:
	print("FOG-NEXT-ACTION %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)
