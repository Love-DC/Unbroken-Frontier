extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Fog := preload("res://scripts/world/exploration_state.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const SCENE := "res://scenes/game/colony_world.tscn"
const EDGE := "Map edge. Choose a tile inside the map."
const OUTSIDE := Vector2i(-129, 3)
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, name: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", name)
	return ok

func frames(count: int) -> void:
	for _i in count:
		await process_frame

func stage(finite: bool) -> Node:
	if not Launch.stage_new(root, {"uf.finite_world": finite}).ok:
		return null
	if change_scene_to_file(SCENE) != OK:
		return null
	await frames(18)
	if current_scene == null or not current_scene.has_method("session_slot") or current_scene.load_failed():
		return null
	return current_scene

func click(screen: Vector2, button_index: MouseButton) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button_index
	ev.position = screen
	ev.global_position = screen
	ev.pressed = true
	Input.parse_input_event(ev)
	await frames(2)
	ev = ev.duplicate() as InputEventMouseButton
	ev.pressed = false
	Input.parse_input_event(ev)
	await frames(5)

func menu_text(hud: Node) -> Array[String]:
	var text: Array[String] = []
	for item in hud.get("_context_rows").get_children():
		if item is Label:
			text.append(item.text)
	return text

func finish() -> void:
	print("WORLD-EDGE-PLAYER %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)

func run() -> void:
	var home := Guard.exact_home("uf-world-edge-player.")
	var app := ProjectSettings.globalize_path("user://").trim_suffix("/")
	if home.is_empty() or DisplayServer.get_name() not in ["X11", "Wayland"] \
			or OS.get_environment("UF_EDGE_QA_USER_DIR") != app \
			or not Guard.safe_tree(app) or DirAccess.dir_exists_absolute("user://saves") \
			or FileAccess.file_exists("user://saves"):
		printerr("WORLD-EDGE-PLAYER refuses non-disposable rendered profile")
		quit(2)
		return
	TranslationServer.set_locale("zh_CN")
	var world := await stage(true)
	if not check(world != null, "finite world enters real scene"):
		finish()
		return
	world.get("simulation_clock").set_paused(true)
	world.select_colonist(0)
	var hud := world.get_node("HUD")
	if hud.call("guide_visible"):
		hud.call("dismiss_guide")
	# Start a real existing mine order before panning; the script does not move
	# the actor or seed deposits. Pausing prevents it finishing during clicks.
	var ore := Vector2i(2, 3)
	for _tick in 240:
		if world.is_mineable_ore(ore):
			break
		await process_frame
	if not check(world.is_mineable_ore(ore) and world.command_selected_mine(ore)
			and world.colonist_work_state(0).has_target and not world.work_claims().is_empty(),
			"genuine in-bounds mine order owns a work target before edge click"):
		finish()
		return
	var before_work: Dictionary = world.colonist_work_state(0)
	var claims: Dictionary = world.work_claims()
	# Camera setup uses the same pan API as keys/drag. Actors are untouched.
	world.pan_camera(Fog.tile_center_world(Vector2i(-128, 3)) - world.camera_position())
	await frames(8)
	var screen: Vector2 = root.get_canvas_transform() * Fog.tile_center_world(OUTSIDE)
	if not check(root.get_visible_rect().has_point(screen), "exterior tile is a real visible screen pixel"):
		finish()
		return
	var ids: Array = world.colonist_ids()
	var first_position: Vector2i = world.get_node("Colonists").get_child(0).world_tile()
	var before: Dictionary = world.colonist_navigation_state(0)
	await click(screen, MOUSE_BUTTON_RIGHT)
	check(hud.get("_context_menu_open") and hud.get("_context_actions").is_empty(), "real outside right-click offers no move or other action")
	var expected := "已到地图边界。请选择地图内的地块。"
	check(menu_text(hud) == [expected], "real Chinese note tells player to click inside")
	check(world.colonist_ids() == ids and world.get_node("Colonists").get_child(0).world_tile() == first_position
		and world.colonist_navigation_state(0) == before, "deflected outside click does not alter selected colonist route")
	check(world.colonist_work_state(0) == before_work and world.work_claims() == claims,
		"actual edge click preserves prior mining work and claims")
	var hit: Dictionary = world.world_hit_at_screen(screen)
	check(not hit.visible and hit.id == "" and hit.kind == "tile" and not hit.has("walkable"),
		"outside hit offers no object or walkability metadata")
	check(root.get_visible_rect().encloses((hud.get("_context_panel") as Control).get_global_rect()),
		"localized note fits compact actual window")
	var grab := home.path_join("world-edge-zh-900.png")
	await RenderingServer.frame_post_draw
	if Guard.no_links(grab) and not FileAccess.file_exists(grab) and not DirAccess.dir_exists_absolute(grab):
		root.get_texture().get_image().save_png(grab)
	hud.close_context_menu()
	world.prepare_combat_position("hold")
	await click(screen, MOUSE_BUTTON_RIGHT)
	check(world.combat_pending() == "hold" and world.get("_toast_text") == expected,
		"outside click preserves pending order and says why")
	world.cancel_combat_position()

	world = await stage(false)
	if not check(world != null, "default unbounded world enters real scene"):
		finish()
		return
	world.get("simulation_clock").set_paused(true)
	hud = world.get_node("HUD")
	if hud.call("guide_visible"):
		hud.call("dismiss_guide")
	world.pan_camera(Fog.tile_center_world(Vector2i(-128, 3)) - world.camera_position())
	await frames(8)
	screen = root.get_canvas_transform() * Fog.tile_center_world(OUTSIDE)
	await click(screen, MOUSE_BUTTON_RIGHT)
	check(menu_text(hud) == ["当前不可见"] or
		menu_text(hud) == [TranslationServer.translate("Not currently visible")],
		"same coordinates are ordinary fog in unbounded world, not map edge")
	check(TranslationServer.translate(EDGE) == expected,
		"Chinese reference copy is present")
	finish()
