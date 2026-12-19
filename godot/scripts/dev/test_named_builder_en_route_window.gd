extends SceneTree

## Native construction command with real reservation, travel and arrival.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var stage := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("BUILDER_EN_ROUTE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_BUILDER_STAGE %d" % stage)
	print("UF_BUILDER_EN_ROUTE phase=new passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 4 else 1)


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


func open_actor(actor: Node2D) -> Array:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position, MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func screen_site(tile: Vector2i) -> Vector2:
	var world := World.tile_center_world(tile)
	game.call("debug_move_camera", world)
	await frames(5)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0.0)
	var camera: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", camera + (root.get_canvas_transform() * world - aim) / zoom)
	await frames(5)
	return root.get_canvas_transform() * world


func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args != PackedStringArray(["--builder-en-route"]):
		quit(2)
		return
	if not Guard.exact_native_window("uf-builder-en-route") or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	stage = 1
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	stage = 2
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	stage = 3
	if not await click_node("CreateColony", current_scene):
		finish()
		return
	for frame in range(250):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	stage = 4
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(110)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	stage = 5
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")

	stage = 6
	var site := ""
	var tile := here
	for delta: Vector2i in [Vector2i(2, 1), Vector2i(-2, 1), Vector2i(1, 2), Vector2i(-1, -2), Vector2i(3, 0), Vector2i(0, 3)]:
		var candidate := here + delta
		if int(game.call("tile_state", candidate)) != World.VISIBLE:
			continue
		var built: Dictionary = colony.call("place_blueprint", "wood_wall", candidate)
		if bool(built.get("ok", false)):
			site = str(built.get("id", ""))
			tile = candidate
			break
	if site.is_empty():
		finish()
		return
	var bill: Dictionary = colony.call("build_materials", site)
	for item: String in bill:
		colony.call("deliver_material", site, item, int(bill[item]))
	game.call("set_work_priority", id, "construction", 3)
	game.call("set_work_priority", str(ids[1]), "construction", 0)
	game.call("debug_set_food", id, 90.0)
	game.call("debug_set_energy", id, 100.0)
	game.call("_release_auto", actor)
	actor.call("stop")
	await screen_site(here)
	await mouse(root.get_canvas_transform() * actor.global_position)
	await mouse(await screen_site(tile), MOUSE_BUTTON_RIGHT)
	stage = 7
	var row := row_index(hud.call("context_menu_actions"), "prioritize_build")
	if not ck(row >= 0 and bool(colony.call("is_supplied", site)),
			"normal colony exposes the real named construction action on the supplied fixture"):
		finish()
		return
	stage = 8
	await click_row(row)
	hud.call("refresh_now")
	var label := hud.get_node("SitesPanel") as Label
	var member: Dictionary = colony.call("population_member", id)
	var called_name := str(member.get("name", id))
	var scheduler: Object = game.get("scheduler")
	if not ck(bool(actor.get("has_move_target")) and str(scheduler.call("owner_of", "build:" + site)) == id
			and label.text.contains(called_name + " 正前往施工"), "real reservation and walking show the chosen name"):
		finish()
		return
	stage = 9
	var fog: Object = game.get("fog")
	fog.get("state").call("clear_visible")
	hud.call("refresh_now")
	if not ck(not label.text.contains("正前往施工")
			and str(scheduler.call("owner_of", "build:" + site)) == id, "remembered site does not disclose a name or cancel work"):
		finish()
		return
	stage = 10
	fog.call("refresh_visible")
	game.call("set_simulation_paused", false)
	var working := false
	for i in range(440):
		if bool(actor.call("is_working")) and str(actor.get("work_kind")) == "build":
			hud.call("refresh_now")
			working = str(game.call("building_construction_status", site)) == "building" \
				and label.text.contains(TranslationServer.translate("Under construction")) and not label.text.contains("正前往施工")
			break
		await process_frame
	ck(working, "after true arrival the old building state replaces the transit line")
	finish()
