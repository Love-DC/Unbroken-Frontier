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
var positioned := false
var prepared := false
var population_count := 0
var adult_count := 0
var visible_count := 0
var natural_first := 0
var natural_through := 0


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


func cancel_at_prey_only() -> bool:
	return OS.get_cmdline_user_args() == PackedStringArray(["--uf-cancel-hunt-from-prey"])


func named_hunter_only() -> bool:
	return "--uf-hunt-named-resident-label" in OS.get_cmdline_user_args()


func finish() -> void:
	print("UF_HUNT_STAGE %d" % stage)
	print("UF_HUNT_FIXTURE positioned=%d prepared=%d count=%d adult=%d visible=%d natural_first=%d natural_through=%d" % [int(positioned), int(prepared), population_count, adult_count, visible_count, natural_first, natural_through])
	print("UF_HUNT_WINDOW phase=new passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == (4 if named_hunter_only() else (5 if cancel_at_prey_only() else 6)) else 1)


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


func visible_prey(origin: Vector2i) -> Dictionary:
	var found: Dictionary = {}
	var best := 999999
	for member: Dictionary in (game.call("fauna_population") as Array):
		var pos: Array = member.get("pos", [])
		if pos.size() != 2:
			continue
		var at := Vector2i(int(pos[0]), int(pos[1]))
		var gap := maxi(absi(at.x - origin.x), absi(at.y - origin.y))
		if gap < 2 or gap >= best or int(game.call("tile_state", at)) != World.VISIBLE:
			continue
		var offer: Dictionary = game.call("_wild_hunt_offer", at)
		if not offer.is_empty():
			found = offer
			best = gap
	return found


## Try a genuine scout walk into already visible, empty ground before resorting
## to the controlled start. This advances the real visibility state.
func scout(actor: Node2D) -> void:
	var start: Vector2i = actor.call("world_tile")
	for delta: Vector2i in [Vector2i(5, 0), Vector2i(-5, 0), Vector2i(0, 5), Vector2i(0, -5), Vector2i(3, 3)]:
		var at := start + delta
		if int(game.call("tile_state", at)) != World.VISIBLE or not bool(game.call("is_tile_walkable", at)):
			continue
		var spot := await screen_site(at)
		var hit: Dictionary = game.call("world_hit_at_screen", spot)
		if str(hit.get("kind", "")) != "tile":
			continue
		await mouse(spot, MOUSE_BUTTON_RIGHT)
		if not bool(actor.get("has_move_target")):
			continue
		game.call("set_simulation_paused", false)
		for tick in range(280):
			if not bool(actor.get("has_move_target")):
				break
			await process_frame
		game.call("set_simulation_paused", true)
		return


## Guard the acceptance of the actual hunt against an empty starting view.
## Position only the resident near a real, naturally generated individual;
## never insert, delete, or relocate an animal in the fixture.
func position_near_natural_prey(actor: Node2D) -> Dictionary:
	var original := actor.global_position
	var fog: Object = game.get("fog")
	for member: Dictionary in (game.call("fauna_population") as Array):
		var pos: Array = member.get("pos", [])
		if pos.size() != 2:
			continue
		var tile := Vector2i(int(pos[0]), int(pos[1]))
		var info: Dictionary = game.call("fauna_info", tile)
		if not bool(info.get("mature", false)) or str(info.get("id", "")) != str(member.get("id", "")):
			continue
		for delta: Vector2i in [Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3), Vector2i(2, 2)]:
			var from_tile := tile + delta
			if not bool(game.call("is_tile_walkable", from_tile)):
				continue
			actor.global_position = World.tile_center_world(from_tile)
			fog.call("refresh_visible")
			var offer: Dictionary = game.call("_wild_hunt_offer", tile)
			if not offer.is_empty():
				positioned = true
				return offer
	actor.global_position = original
	fog.call("refresh_visible")
	return {}


func run() -> void:
	if (OS.get_cmdline_user_args() != PackedStringArray(["--named-hunt"]) and not cancel_at_prey_only()) \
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
	game.call("_release_auto", actor)
	actor.call("stop")
	game.call("debug_set_food", resident, 100.0)
	game.call("debug_set_energy", resident, 100.0)
	game.call("clear_resident_selection")
	await screen_site(origin)
	await mouse(root.get_canvas_transform() * actor.global_position)
	stage = 3
	if not ck(str(game.call("selected_colonist_id")) == resident, "selected A using visible world input"):
		finish()
		return
	var offer := visible_prey(origin)
	if offer.is_empty():
		await scout(actor)
		origin = actor.call("world_tile")
		offer = visible_prey(origin)
	if offer.is_empty():
		# Observe up to two real ten-second slices at normal simulation speed
		# before any controlled ecological advancement or actor positioning.
		game.call("set_simulation_paused", false)
		for sample in range(22):
			await frames(60)
			origin = actor.call("world_tile")
			offer = visible_prey(origin)
			if not offer.is_empty():
				break
		game.call("set_simulation_paused", true)
	natural_through = int(ceil(float(game.call("simulation_time"))))
	if not offer.is_empty():
		natural_first = natural_through
	if offer.is_empty():
		# The deterministic baseline creates juveniles. Advance two real
		# ecological slices on the shared clock, without mutating any animal's
		# age or adding prey. This is controlled elapsed time, not a fresh-age
		# immediate hunt. Use the existing chronological ecology driver.
		game.call("set_simulation_paused", false)
		var result: Dictionary = game.call("debug_advance_fauna", 20.0, true)
		game.call("set_simulation_paused", true)
		prepared = bool(result.get("ok", false)) and int((result.get("stats", {}) as Dictionary).get("simulation_passes", 0)) == 2
		offer = visible_prey(origin)
	if offer.is_empty():
		game.call("_release_auto", actor)
		actor.call("stop")
		offer = position_near_natural_prey(actor)
		origin = actor.call("world_tile")
	var all: Array = game.call("fauna_population")
	population_count = mini(9999, all.size())
	for member: Dictionary in all:
		if float(member.get("age", 0.0)) >= 90.0:
			adult_count = mini(9999, adult_count + 1)
		var p: Array = member.get("pos", [])
		if p.size() == 2 and int(game.call("tile_state", Vector2i(int(p[0]), int(p[1])))) == World.VISIBLE:
			visible_count = mini(9999, visible_count + 1)
	# Only now hold the ecology cadence to isolate actual hunt/hauling timing.
	game.set("_fauna_timer", -1000.0)
	stage = 4
	if not ck(not offer.is_empty(), "real visible reachable animal"):
		finish()
		return
	var tile: Vector2i = offer.tile
	var animal: String = offer.animal
	stage = 5
	await mouse(await screen_site(tile), MOUSE_BUTTON_RIGHT)
	var row := row_index(hud.call("context_menu_actions"), "hunt_wildlife")
	var hunt_button := hud.find_child("Action_hunt_wildlife", true, false) as Button
	var expected_label := tr("Assign %s to hunt this animal") % str(game.call("_resident_display_name", resident))
	if not ck(row >= 0 and hunt_button != null and hunt_button.is_visible_in_tree() \
			and hunt_button.text == expected_label, "actual right click names the exact selected resident"):
		finish()
		return
	await click_row(row)
	var scheduler: Object = game.get("scheduler")
	if not ck(str(scheduler.call("owner_of", "hunt:" + animal)) == resident \
			and str(actor.get("work_kind")) == "hunt" and bool(actor.get("has_move_target")), "chosen resident holds exact wildlife reservation and walks"):
		finish()
		return
	if named_hunter_only():
		finish()
		return
	if cancel_at_prey_only():
		await mouse(await screen_site(tile), MOUSE_BUTTON_RIGHT)
		var cancel := row_index(hud.call("context_menu_actions"), "cancel_hunt_at_prey")
		if cancel >= 0:
			await click_row(cancel)
		ck(cancel >= 0 and str(scheduler.call("owner_of", "hunt:" + animal)).is_empty() \
			and str(actor.get("work_kind")) != "hunt" and not bool(actor.get("has_move_target")) \
			and not (game.call("fauna_lookup", animal) as Dictionary).is_empty() \
			and int(game.call("ground_item_count", tile, Items.ID_FOOD_RAW_MEAT)) == 0,
			"right click the same visible prey to release the order without touching the animal")
		finish()
		return
	stage = 6
	game.call("set_simulation_paused", false)
	var raw := Items.ID_FOOD_RAW_MEAT
	var committed := false
	var worked := false
	for i in range(1000):
		worked = worked or (bool(actor.call("is_working")) and str(actor.get("work_kind")) == "hunt")
		if int(game.call("ground_item_count", tile, raw)) == 1:
			committed = (game.call("fauna_lookup", animal) as Dictionary).is_empty() \
				and actor.call("world_tile") != origin and worked
			break
		await process_frame
	if not ck(committed, "exact animal and physical yield"):
		finish()
		return
	stage = 7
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
