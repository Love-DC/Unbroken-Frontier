extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const START_ORE := Vector2i(2, 3)
const FAR_ORE := Vector2i(13, -11)
const IRON := "ore.iron"
var checks := 0
var failures := 0
var complete := false

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, name: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", name)
	return ok

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func click(pos: Vector2, button: MouseButton) -> void:
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = button
		event.position = pos
		event.global_position = pos
		event.pressed = down
		Input.parse_input_event(event)
		await frames(3)

func button(node: Node, name: String) -> bool:
	var control := node.find_child(name, true, false) as BaseButton
	if not ck(control != null and control.is_visible_in_tree() and not control.disabled, "real control " + name):
		return false
	await click(control.get_global_rect().get_center(), MOUSE_BUTTON_LEFT)
	return true

func context(world: Node, tile: Vector2i) -> void:
	world.pan_camera(Memory.tile_center_world(tile) - world.camera_position())
	await frames(5)
	var point: Vector2 = root.get_canvas_transform() * Memory.tile_center_world(tile)
	await click(point, MOUSE_BUTTON_RIGHT)

func wait_for(predicate: Callable, n: int = 480) -> bool:
	for _i in n:
		if predicate.call():
			return true
		await process_frame
	return false

func visit(world: Node, actor: Node, target: Vector2i) -> bool:
	if not ck(world.map_memory().is_visible(target) and world.command_selected_move(Memory.tile_center_world(target)), "normal move toward visible " + str(target)):
		return false
	return ck(await wait_for(func(): return actor.world_tile() == target, 180), "actual pawn reaches " + str(target))

func own_iron(world: Node, id: String) -> int:
	for row in world.cargo_report():
		if row.colonist_id == id and row.item_type_id == IRON:
			return int(row.count)
	return 0

func capture(home: String, name: String) -> void:
	var path := home.path_join(name)
	await RenderingServer.frame_post_draw
	if Guard.no_links(path) and not FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(path):
		root.get_texture().get_image().save_png(path)

func sample(home: String) -> void:
	TranslationServer.set_locale("en")
	change_scene_to_file(MENU)
	await frames(14)
	if not await button(current_scene, "ColoniesButton") or not await button(current_scene, "CreateColony"):
		return
	if not await wait_for(func(): return current_scene != null and current_scene.has_method("session_slot"), 160):
		ck(false, "normal colony loads")
		return
	var world := current_scene
	if not ck(not world.load_failed(), "normal colony loaded without debug seeds"):
		return
	var hud := world.get_node("HUD")
	if hud.call("guide_visible"):
		hud.call("dismiss_guide")
	world.get("simulation_clock").set_paused(true)
	var actor := world.get_node("Colonists").get_child(0)
	var id: String = actor.stable_id
	world.select_colonist(0)
	if not ck(await wait_for(func(): return world.is_mineable_ore(START_ORE), 210), "natural starter iron becomes actually visible"):
		return
	var ore: Dictionary = world.surface_ore_info(START_ORE)
	var units: int = ore.get("remaining", 0)
	ck(units > 0 and world.ground_item_count(START_ORE, IRON) == 0 and own_iron(world, id) == 0,
		"opening reserve positive; no injected iron on ground or pawn")
	ck(world.map_memory().get_state(FAR_ORE) == Memory.UNEXPLORED, "next vein genuinely unknown at start")
	var key := "mine:%d,%d" % [START_ORE.x, START_ORE.y]
	await context(world, START_ORE)
	if not await button(hud, "Action_mine"):
		return
	if not ck(world.debug_claim_owner(key) == id and world.colonist_work_state(0).has_target, "actual menu reserves starter mining target"):
		return
	world.set_player_simulation_speed(3.0)
	world.get("simulation_clock").set_paused(false)
	if not ck(await wait_for(func():
		return not world.is_mineable_ore(START_ORE) and world.ground_item_count(START_ORE, IRON) == units),
		"natural vein fully depletes into matching real ground stack"):
		return
	ck(await wait_for(func(): return world.debug_claim_owner(key) == "", 30),
		"depleted tile releases manual reservation")
	world.get("simulation_clock").set_paused(true)
	print("MINE FIRST ", START_ORE, " produced=", units, " ground=", world.ground_item_count(START_ORE, IRON),
		" claim=", world.debug_claim_owner(key), " latest note=", world.debug_work_note(id),
		" feedback=", world.toast_text(), " finish recorded=", world.work_note_contains(id, "ore depleted"))
	ck(world.work_note_contains(id, "ore depleted") and world.toast_text() == "ore depleted"
		and hud.call("_toast_or_hint") == "ore depleted",
		"manual mine completion tells the player the vein is depleted")
	await capture(home, "natural-mining-depleted-900.png")
	await context(world, START_ORE)
	ck(hud.find_child("Action_mine", true, false) == null, "new context no longer offers depleted mine")
	if not await button(hud, "Action_pickup"):
		return
	ck(world.debug_claim_owner("pickup:%d,%d" % [START_ORE.x, START_ORE.y]) == id,
		"actual pickup acquires its own claim before movement")
	world.get("simulation_clock").set_paused(false)
	if not ck(await wait_for(func(): return own_iron(world, id) == units and world.ground_item_count(START_ORE, IRON) == 0, 240),
		"actual pick-up transfers exactly the ground ore into visible inventory ledger"):
		return
	world.get("simulation_clock").set_paused(true)
	ck(await wait_for(func(): return world.debug_claim_owner("pickup:%d,%d" % [START_ORE.x, START_ORE.y]) == "", 30), "pickup reservation clear")
	ck("Carrying %d iron ore" % units in str(hud.call("_colonist_text")), "player colony card shows exactly the carried iron inventory")
	await capture(home, "natural-mining-cargo-900.png")
	world.get("simulation_clock").set_paused(false)
	if not await visit(world, actor, Vector2i(3, -2)) or not await visit(world, actor, Vector2i(6, -4)) \
			or not await visit(world, actor, Vector2i(12, -9)):
		return
	if not ck(await wait_for(func(): return world.is_mineable_ore(FAR_ORE), 120), "scout finds previously unknown independent vein"):
		return
	var reserve: int = world.surface_ore_info(FAR_ORE).remaining
	world.get("simulation_clock").set_paused(true)
	await context(world, FAR_ORE)
	if not await button(hud, "Action_mine"):
		return
	var far_key := "mine:%d,%d" % [FAR_ORE.x, FAR_ORE.y]
	ck(world.debug_claim_owner(far_key) == id and world.debug_claim_owner(key) == "", "new vein claim succeeds without resurrecting old claim")
	world.get("simulation_clock").set_paused(false)
	if not ck(await wait_for(func(): return world.ground_item_count(FAR_ORE, IRON) > 0, 200),
			"second vein yields real new ore with previous inventory retained"):
		return
	var dropped: int = world.ground_item_count(FAR_ORE, IRON)
	var remaining: int = world.surface_ore_info(FAR_ORE).remaining
	ck(dropped + remaining == reserve and own_iron(world, id) == units, "second yield and first inventory conserve both independent ledgers")
	print("MINE SECOND ", FAR_ORE, " reserve=", reserve, " remaining=", remaining, " ground=", dropped, " carried from first=", units)
	complete = true

func run() -> void:
	var home := Guard.exact_home("uf-mine-flow-player.")
	var app := ProjectSettings.globalize_path("user://").trim_suffix("/")
	if home.is_empty() or DisplayServer.get_name() not in ["X11", "Wayland"] \
			or OS.get_environment("UF_MINE_QA_USER_DIR") != app or not Guard.safe_tree(app) \
			or DirAccess.dir_exists_absolute("user://saves") or FileAccess.file_exists("user://saves"):
		printerr("NATURAL-MINING-PLAYER refuses non-disposable rendered profile")
		quit(2)
		return
	await sample(home)
	ck(complete, "actual player mining loop reached next vein")
	print("NATURAL-MINING-PLAYER %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)
