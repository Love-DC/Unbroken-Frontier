extends SceneTree

## Native selected-resident hunt and real hauling from a fresh colony.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Items := preload("res://scripts/world/item_types.gd")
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
	print("HUNT_WINDOW %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_HUNT_STAGE %d" % stage)
	print("UF_HUNT_WINDOW phase=new passed=%d total=%d" % [passed, total])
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
	if OS.get_cmdline_user_args() != PackedStringArray(["--named-hunt"]) \
			or not Guard.exact_native_window("uf-named-hunt") or DirAccess.dir_exists_absolute("user://saves"):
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
	stage = 2
	for i in range(350):
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(120)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("zh_CN")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var resident := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", resident)
	var origin: Vector2i = actor.call("world_tile")
	# Keep a naturally generated animal at its actual position for the
	# controlled timing witness. Never inject an animal or the yield.
	game.set("_fauna_timer", -1000.0)
	game.call("_release_auto", actor)
	actor.call("stop")
	game.call("debug_set_food", resident, 100.0)
	game.call("debug_set_energy", resident, 100.0)
	await screen_site(origin)
	await mouse(root.get_canvas_transform() * actor.global_position)
	stage = 3
	var tile := origin
	var animal := ""
	for member: Dictionary in (game.call("fauna_population") as Array):
		var pos: Array = member.get("pos", [])
		if pos.size() != 2:
			continue
		var at := Vector2i(int(pos[0]), int(pos[1]))
		var gap := maxi(absi(at.x - origin.x), absi(at.y - origin.y))
		if gap < 3 or gap > 6 or int(game.call("tile_state", at)) != World.VISIBLE:
			continue
		var offer: Dictionary = game.call("_wild_hunt_offer", at)
		if not offer.is_empty():
			tile = at
			animal = str(offer.get("animal", ""))
			break
	if not ck(not animal.is_empty() and str(game.call("selected_colonist_id")) == resident, "real reachable animal from normal start"):
		finish()
		return
	stage = 4
	await mouse(await screen_site(tile), MOUSE_BUTTON_RIGHT)
	var row := row_index(hud.call("context_menu_actions"), "hunt_wildlife")
	if not ck(row >= 0, "actual right click exposes hunting"):
		finish()
		return
	await click_row(row)
	var scheduler: Object = game.get("scheduler")
	if not ck(str(scheduler.call("owner_of", "hunt:" + animal)) == resident \
			and str(actor.get("work_kind")) == "hunt" and bool(actor.get("has_move_target")), "chosen resident holds exact wildlife reservation and walks"):
		finish()
		return
	stage = 5
	game.call("set_simulation_paused", false)
	var raw := Items.ID_FOOD_RAW_MEAT
	var committed := false
	for i in range(1000):
		if int(game.call("ground_item_count", tile, raw)) == 1:
			committed = (game.call("fauna_lookup", animal) as Dictionary).is_empty() \
				and actor.call("world_tile") != origin
			break
		await process_frame
	if not committed:
		ck(false, "exact animal and physical yield")
		finish()
		return
	stage = 6
	var drop := tile
	for delta: Vector2i in [Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3), Vector2i(2, 2)]:
		if int(game.call("mark_stockpile_rect", tile + delta, tile + delta, false)) == 1:
			drop = tile + delta
			break
	var carried := false
	var delivered := false
	var colony: Object = game.call("colony_object")
	for i in range(1400):
		for id: String in ids:
			var cargo: Dictionary = colony.call("cargo_of", id)
			carried = carried or str(cargo.get("item_type_id", "")) == raw and int(cargo.get("count", 0)) == 1
		if drop != tile and int(game.call("ground_item_count", drop, raw)) == 1:
			delivered = carried and int(game.call("ground_item_count", tile, raw)) == 0
			break
		await process_frame
	ck(delivered, "exact harvested meat entered cargo and actual stockpile")
	finish()
