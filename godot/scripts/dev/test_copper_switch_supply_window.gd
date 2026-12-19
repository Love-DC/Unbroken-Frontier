extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Work := preload("res://scripts/world/work_settings.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const LOG := "wood.log"
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0
var menu_ok := false
var world_ok := false
var eligible := false
var witness_step := 0

func announce(step: int) -> void:
	witness_step = step
	print("COPPER_SWITCH_SUPPLY_GATE step=%d" % step)

const IRON := "ore.iron"
const ORE := Vector2i(2, 3)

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
	print("COPPER_SWITCH_SUPPLY %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("COPPER_SWITCH_SUPPLY_SETUP menu=%d world=%d eligible=%d" % [int(menu_ok), int(world_ok), int(eligible)])
	print("COPPER_SWITCH_SUPPLY_PREFLIGHT step=%d" % witness_step)
	print("UF_COPPER_SWITCH_SUPPLY passed=%d total=%d" % [passed, total])
	quit(0 if total == 6 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-copper-switch-supply")


func screen(world: Vector2) -> Vector2:
	return root.get_canvas_transform() * world


func aim_world(world: Vector2) -> void:
	game.call("debug_move_camera", world)
	await frames(4)
	var view := root.get_visible_rect()
	var aim := view.get_center() + Vector2(view.size.x * 0.18, 0)
	var center: Vector2 = game.call("camera_position")
	var zoom: float = game.call("camera_zoom")
	game.call("debug_move_camera", center + (screen(world) - aim) / zoom)
	await frames(4)


func open_tile(origin: Vector2i) -> void:
	var world := World.tile_center_world(origin)
	await aim_world(world)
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


func run() -> void:
	announce(0)
	if not exact_home() or DirAccess.dir_exists_absolute("user://saves"):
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
	menu_ok = true
	for frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	world_ok = true
	hud = game.get_node("HUD")
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	game.call("set_simulation_paused", true)
	await frames(45)
	var colony: Object = game.call("colony_object")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	announce(1)
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	if actor == null:
		finish()
		return
	for resident in ids:
		for job in Work.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		var worker: Node2D = game.call("_colonist_by_id", str(resident))
		game.call("_release_auto", worker)
		worker.call("stop")
	var tile := depot_site(colony)
	if tile.x == 32767:
		finish()
		return
	# The mixed stock and the destination site are controlled; collection and delivery use original commands.
	var placed: Dictionary = colony.call("place_building", Buildings.TYPE_MINERAL_DEPOT, tile)
	var depot := str(placed.get("id", ""))
	if depot.is_empty() or not bool(colony.call("is_complete", depot)):
		finish()
		return
	announce(2)
	await aim_world(actor.global_position)
	await click(screen(actor.global_position))
	var founder := str(actor.get("stable_id"))
	const INGOT := "metal.copper"
	var other := str(ids[1])
	var ores: Dictionary = colony.call("add_storage", depot, IRON, 3)
	var ingots: Dictionary = colony.call("add_storage", depot, INGOT, 2)
	if not check(str(game.call("selected_colonist_id")) == founder
		and bool(ores.get("ok")) and bool(ingots.get("ok")) and int((colony.call("add_storage", depot, "metal.iron", 1) as Dictionary).get("accepted", 0)) == 1, "selected worker and controlled mixed stock"):
		finish()
		return
	await open_tile(tile)
	if not check(await click_option("retrieve_copper_cargo", "Take 2 × "), "choose exact copper ingots through the real menu"):
		finish()
		return
	check(int(colony.call("storage_total", depot, INGOT)) == 2, "order does not debit until arrival")
	game.call("set_simulation_paused", false)
	for tick in 1100:
		if int((colony.call("cargo_of", founder) as Dictionary).get("count", 0)) == 2:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var cargo: Dictionary = colony.call("cargo_of", founder)
	check(str(cargo.get("item_type_id", "")) == INGOT and int(cargo.get("count", 0)) == 2 and not str(cargo.get("cargo_id", "")).is_empty(),
		"exact durable cargo remains with the selected resident")
	check(int(colony.call("storage_total", depot, INGOT)) == 0
		and int(colony.call("storage_total", depot, IRON)) == 3
		and int(colony.call("storage_total", depot, "metal.iron")) == 1
		and (colony.call("cargo_of", other) as Dictionary).is_empty(),
		"mixed ore, iron ingot and the other resident are unchanged")
	game.call("debug_credit_research", "deep_drilling", 3.0)
	game.call("debug_credit_research", "ground_penetrating_scanner", 4.0)
	var site := {}
	var site_tile := tile
	for offset: Vector2i in [Vector2i(0, 2), Vector2i(0, -2), Vector2i(-2, 0), Vector2i(3, 0)]:
		var candidate := tile + offset
		if int(game.call("tile_state", candidate)) != World.VISIBLE:
			continue
		site = colony.call("place_blueprint", Buildings.TYPE_COPPER_ISOLATOR, candidate)
		if bool(site.get("ok", false)):
			site_tile = candidate
			break
	if not site.get("ok", false):
		finish()
		return
	await open_tile(site_tile)
	if not await click_option("deliver_blueprint", "Deliver 1 ×"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for tick in 1100:
		if bool(colony.call("is_supplied", str(site.id))):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var rest: Dictionary = colony.call("cargo_of", founder)
	check(bool(colony.call("is_supplied", str(site.id)))
		and str(rest.get("item_type_id", "")) == INGOT and int(rest.get("count", 0)) == 1,
		"the same resident delivers one real ingot to the circuit isolator blueprint and keeps the second")
	finish()


func depot_site(colony: Object) -> Vector2i:
	for d in range(2, 6):
		for y in range(-d, d + 1):
			for x in range(-d, d + 1):
				if maxi(absi(x), absi(y)) != d:
					continue
				var at := ORE + Vector2i(x, y)
				if int(game.call("tile_state", at)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.RIGHT)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.DOWN)) != World.VISIBLE:
					continue
				if game.call("_colonist_on_tile", at) != null or game.call("_colonist_on_tile", at + Vector2i.RIGHT) != null:
					continue
				if bool((colony.call("can_place", Buildings.TYPE_MINERAL_DEPOT, at) as Dictionary).get("ok", false)):
					return at
	return Vector2i(32767, 32767)


func press_key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame
