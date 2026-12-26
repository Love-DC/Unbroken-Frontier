extends SceneTree

## Independent native-window input probe, from the official new-colony menu.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Food := preload("res://scripts/world/food_config.gd")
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
	print("UF_FARM_SEED_HINT %s %s" % ["PASS" if ok else "FAIL", label])
	return ok

func finish() -> void:
	print("UF_FARM_SEED_HINT passed=%d total=%d" % [passed, total])
	quit(0 if total == 5 and passed == total else 1)


func exact_home() -> bool:
	return Guard.exact_native_window("uf-farm-seed-hint")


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


const NEED := "For manual planting this resident must carry a berry"
const PAUSED := "Automatic planting is paused; manual planting still works"

func sow_offered(entries: Array) -> bool:
	for entry: Dictionary in entries:
		if entry.get("id") == "sow_berry":
			return true
	return false

## A nearby ripe bush permits an empty-handed order. Reserve each available
## bush on the live scheduler to exercise the missing-seed hint separately.
func check_seed_sources(id: String, tile: Vector2i, spec: Dictionary) -> void:
	var other := str(game.get_node("Colonists").get_child(1).get("stable_id"))
	var scheduler: Object = game.get("scheduler")
	var keys: Array[String] = []
	var offered: Dictionary = game.call("_farm_seed_trip_offer", id, tile)
	var before: Dictionary = game.call("context_actions_for_target", spec)
	var has_fetch: bool = before.actions.any(func(entry): return entry.id == "fetch_seed_and_sow")
	check(has_fetch == (not offered.is_empty()) and (not has_fetch or not before.notes.has(NEED)),
		"a reachable seed trip suppresses the missing-seed hint")
	while offered.has("plant_key"):
		var key := str(offered.plant_key)
		if key in keys or not scheduler.claim(key, other):
			break
		keys.append(key)
		offered = game.call("_farm_seed_trip_offer", id, tile)
	var empty: Dictionary = game.call("context_actions_for_target", spec)
	check(offered.is_empty() and (empty.notes as Array).has(NEED) and not (empty.notes as Array).has(PAUSED)
		and not sow_offered(empty.actions), "marked farm explains exact missing carried seed")
	for key in keys:
		scheduler.release(key, other)


func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-farm-seed-hint"]) \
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
	var actor := game.get_node("Colonists").get_child(0) as Node2D
	var id := str(actor.get("stable_id"))
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	game.call("select_colonist", 0)
	var tile := Vector2i(32767, 32767)
	for y in range(-4, 5):
		for x in range(-4, 5):
			var p := here + Vector2i(x, y)
			if p != here and bool(game.call("_plantable_farm_tile", p)) \
					and bool(game.call("find_path", here, p, 256).get("ok", false)):
				tile = p
				break
		if tile.x != 32767:
			break
	if tile.x == 32767:
		finish()
		return
	var spec := {"kind": "tile", "tile": tile, "visible": true}
	var premark: Dictionary = game.call("context_actions_for_target", spec)
	check(not (premark.notes as Array).has(NEED)
		and int(game.call("mark_farm_rect", tile, tile, false)) == 1,
		"ordinary ground is unchanged and actual berry farm can be marked")
	check_seed_sources(id, tile, spec)
	game.call("set_sowing_paused", true)
	if not bool(colony.call("add_cargo", id, Food.FOOD_ITEM_ID, 1).get("ok", false)):
		finish()
		return
	var manual: Dictionary = game.call("context_actions_for_target", spec)
	check(not (manual.notes as Array).has(NEED) and (manual.notes as Array).has(PAUSED)
		and sow_offered(manual.actions), "seed restores personal order even during auto pause")
	await open_tile(tile)
	check(await click_option("sow_berry", "Plant berry bush") and str(actor.get("work_kind")) == "sow"
		and actor.get("work_tile") == tile, "real right-click commits the named planting order")
	finish()
