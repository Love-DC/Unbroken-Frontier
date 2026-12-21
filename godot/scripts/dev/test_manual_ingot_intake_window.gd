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
var reinforced := false

func announce(step: int) -> void:
	witness_step = step
	print("MANUAL_INGOT_INTAKE_GATE step=%d" % step)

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
	print("MANUAL_INGOT_INTAKE %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("MANUAL_INGOT_INTAKE_SETUP menu=%d world=%d eligible=%d" % [int(menu_ok), int(world_ok), int(eligible)])
	print("MANUAL_INGOT_INTAKE_PREFLIGHT step=%d" % witness_step)
	var marker := "UF_REINFORCED_MANUAL_INTAKE" if reinforced else "UF_MANUAL_INGOT_INTAKE"
	print("%s passed=%d total=%d" % [marker, passed, total])
	quit(0 if total == (7 if reinforced else 5) and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-reinforced-manual-intake" if reinforced else "uf-manual-ingot-intake")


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
	reinforced = "--uf-reinforced-manual-intake" in OS.get_cmdline_user_args()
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
	var depot_type := Buildings.TYPE_REINFORCED_STOREHOUSE if reinforced else Buildings.TYPE_MINERAL_DEPOT
	var tile := depot_site(colony, depot_type)
	if tile.x == 32767:
		finish()
		return
	# Controlled finished destination and a small synthetic furnace-output pile.
	var placed: Dictionary = colony.call("place_building", depot_type, tile)
	var depot := str(placed.get("id", ""))
	if depot.is_empty() or not bool(colony.call("is_complete", depot)):
		finish()
		return
	announce(2)
	var founder := str(actor.get("stable_id"))
	const INGOT := "metal.iron"
	var here: Vector2i = actor.call("world_tile")
	var source := here
	for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var at: Vector2i = here + offset
		if int(game.call("tile_state", at)) == World.VISIBLE and bool(game.call("is_tile_walkable", at)) \
				and not bool(game.call("has_ground_items", at)) and game.call("_colonist_on_tile", at) == null \
				and (game.call("building_at", at) as Dictionary).is_empty():
			source = at
			break
	eligible = source != here
	if not check(eligible and bool((game.call("_add_ground_items", source, INGOT, 2) as Dictionary).get("ok", false)),
		"controlled output and empty real depot start separately"):
		finish()
		return
	await aim_world(actor.global_position)
	await click(screen(actor.global_position))
	await open_tile(source)
	var picked: bool = await click_option("pickup", "Pick up")
	if not check(str(game.call("selected_colonist_id")) == founder and picked,
		"the selected resident is directed to pick up the visible ground ingots"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for tick in 900:
		if int((colony.call("cargo_of", founder) as Dictionary).get("count", 0)) == 2:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var cargo: Dictionary = colony.call("cargo_of", founder)
	if not check(str(cargo.get("item_type_id", "")) == INGOT and int(cargo.get("count", 0)) == 2
		and int(game.call("ground_item_count", source, INGOT)) == 0, "the ingots enter the same resident's durable cargo"):
		finish()
		return
	await open_tile(tile)
	if not check(await click_option("store_carried_ore", "Store 2 × ")
		and str(actor.get("work_building_id")) == depot
		and int(colony.call("storage_total", depot, INGOT)) == 0,
		"the actual depot menu assigns a manual delivery without an early debit"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for tick in 1100:
		if int(colony.call("storage_total", depot, INGOT)) == 2:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var deposited := check(int(colony.call("storage_total", depot, INGOT)) == 2
		and (colony.call("cargo_of", founder) as Dictionary).is_empty()
		and int(colony.call("storage_total", depot, IRON)) == 0, "manual intake conserves the ingots without substituting raw ore")
	if deposited and reinforced:
		if not await verify_reinforced_refusal(colony, actor, founder, depot, tile, "metal.copper", INGOT):
			finish()
			return
		await verify_reinforced_refusal(colony, actor, founder, depot, tile, IRON, INGOT)
	finish()


# Synthetic held stacks may enter the physical ledger but are intentionally
# excluded from the actual RMB menu at this particular mixed store.
func verify_reinforced_refusal(colony: Object, actor: Node2D, founder: String,
		depot: String, tile: Vector2i, rejected_item: String, ingot: String) -> bool:
	var gate: Dictionary = colony.call("can_accept_storage", depot, rejected_item, 1)
	if not bool(gate.get("ok", false)) or not bool(colony.call("add_cargo", founder, rejected_item, 1).get("ok", false)):
		return check(false, "the physically admissible test cargo could not be staged")
	var carried: Dictionary = colony.call("cargo_of", founder)
	if not (game.call("context_target") as Dictionary).is_empty():
		await press_key(KEY_ESCAPE)
	if not (game.call("context_target") as Dictionary).is_empty():
		return check(false, "the previous menu did not close")
	await open_tile(tile)
	var shown: Dictionary = game.call("context_target")
	var aimed: Dictionary = game.call("building_at", shown.get("tile", Vector2i(-32768, -32768)))
	var contains_deposit := false
	for option: Dictionary in (hud.call("context_menu_actions") as Array):
		if str(option.get("id", "")) in ["store_carried_ore", "store_carried_wood",
				"store_carried_food", "store_carried_authored"]:
			contains_deposit = true
	var ok := check(str(shown.get("kind", "")) == "building" and bool(shown.get("visible", false)) \
		and str(aimed.get("id", "")) == depot and str(game.call("selected_colonist_id")) == founder \
		and not contains_deposit and not bool(actor.get("has_work_target")) \
		and (colony.call("cargo_of", founder) as Dictionary) == carried \
		and int(colony.call("storage_total", depot, rejected_item)) == 0 \
		and int(colony.call("storage_total", depot, ingot)) == 2,
		"visible reinforced store does not offer manual intake for " + rejected_item)
	await press_key(KEY_ESCAPE)
	if ok:
		colony.call("remove_cargo", founder, 1)
	return ok


func depot_site(colony: Object, depot_type: String) -> Vector2i:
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
				if bool((colony.call("can_place", depot_type, at) as Dictionary).get("ok", false)):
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
