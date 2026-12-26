extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Work := preload("res://scripts/world/work_settings.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const LOG := "wood.log"
const GROUND_MODE := "--uf-exact-iron-ground-eligibility"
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
	print("EXACT_IRON_CARGO_GATE step=%d" % step)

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
	print("EXACT_IRON_CARGO %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("EXACT_IRON_CARGO_SETUP menu=%d world=%d eligible=%d" % [int(menu_ok), int(world_ok), int(eligible)])
	print("EXACT_IRON_CARGO_PREFLIGHT step=%d" % witness_step)
	if GROUND_MODE in OS.get_cmdline_user_args():
		print("UF_EXACT_IRON_GROUND_ELIGIBILITY passed=%d total=%d" % [passed, total])
		quit(0 if total == 8 and passed == total else 1)
		return
	print("UF_EXACT_IRON_CARGO passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-exact-iron-cargo")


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
	if ids.size() != 2 or not bool(game.call("is_mineable_ore", ORE)):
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
	# Controlled empty destination only. Nothing creates ore or cargo; the
	# player still mines the actual starter vein and walks both selected legs.
	var placed: Dictionary = colony.call("place_building", Buildings.TYPE_MINERAL_DEPOT, tile)
	var depot := str(placed.get("id", ""))
	if depot.is_empty() or not bool(colony.call("is_complete", depot)):
		finish()
		return
	announce(2)
	await aim_world(actor.global_position)
	await click(screen(actor.global_position))
	var founder := str(actor.get("stable_id"))
	const INGOT := "metal.iron"
	var other := str(ids[1])
	var ores: Dictionary = colony.call("add_storage", depot, IRON, 3)
	var ingots: Dictionary = colony.call("add_storage", depot, INGOT, 2)
	if not check(str(game.call("selected_colonist_id")) == founder
		and bool(ores.get("ok")) and bool(ingots.get("ok")), "selected worker and controlled mixed stock"):
		finish()
		return
	await open_tile(tile)
	if not check(await click_option("retrieve_iron_cargo", "Take 2 × "), "choose exact iron ingots through the real menu"):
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
		and (colony.call("cargo_of", other) as Dictionary).is_empty(),
		"mixed ore and the other resident are unchanged")
	if GROUND_MODE in OS.get_cmdline_user_args():
		await check_ground_eligibility(colony, founder, actor)
	finish()



func check_ground_eligibility(colony: Object, founder: String, actor: Node2D) -> void:
	const INGOT := "metal.iron"
	var here: Vector2i = actor.call("world_tile")
	var source := here
	for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var candidate: Vector2i = here + offset
		if int(game.call("tile_state", candidate)) == World.VISIBLE \
				and bool(game.call("is_tile_walkable", candidate)) \
				and not bool(game.call("has_ground_items", candidate)) \
				and game.call("_colonist_on_tile", candidate) == null \
				and (game.call("building_at", candidate) as Dictionary).is_empty():
			source = candidate
			break
	if source == here:
		return
	colony.call("remove_cargo", founder, 2)
	var added: Dictionary = colony.call("add_cargo", founder, LOG, 1)
	var raw: Dictionary = game.call("_add_ground_items", source, IRON, 3)
	var product: Dictionary = game.call("_add_ground_items", source, INGOT, 2)
	var cargo: Dictionary = colony.call("cargo_of", founder)
	hud.call("close_context_menu")
	await open_tile(source)
	var actions: Array = hud.call("context_menu_actions")
	if not check(bool(added.get("ok", false)) and bool(raw.get("ok", false)) and bool(product.get("ok", false))
			and game.call("pickup_item_type_at", source) == IRON and hud.call("context_menu_open")
			and actions.any(func(a: Dictionary) -> bool: return a.get("id") == "pickup")
			and not actions.any(func(a: Dictionary) -> bool: return a.get("id") == "pickup_iron_ingots")
			and colony.call("cargo_of", founder) == cargo,
			"mixed pile does not offer exact iron pickup while the selected resident holds wood"):
		return
	var emptied: Dictionary = colony.call("remove_cargo", founder, 1)
	hud.call("close_context_menu")
	await open_tile(source)
	if not check(bool(emptied.get("ok", false)) and await click_option("pickup_iron_ingots", "Pick up iron ingots"),
			"the exact iron action appears and can be assigned after emptying cargo"):
		return
	game.call("set_simulation_paused", false)
	for frame in 900:
		if int((colony.call("cargo_of", founder) as Dictionary).get("count", 0)) == 2:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	cargo = colony.call("cargo_of", founder)
	check(str(cargo.get("item_type_id", "")) == INGOT and int(cargo.get("count", 0)) == 2
		and int(game.call("ground_item_count", source, INGOT)) == 0
		and int(game.call("ground_item_count", source, IRON)) == 3,
		"actual pickup moves only the iron ingots from the same pile into cargo")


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
