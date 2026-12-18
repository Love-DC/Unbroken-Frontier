extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CURRENT := "Map: currently visible"
const LAST := "Map: last seen (not current)"
const UNKNOWN := "Map: unexplored"
var attempts := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, detail: String) -> bool:
	attempts += 1
	if not ok:
		failures += 1
		printerr("FAIL ", detail)
	return ok

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func click_button(node: Node, name: String) -> bool:
	var button := node.find_child(name, true, false) as BaseButton
	if not ck(button != null and button.is_visible_in_tree(), "click live " + name):
		return false
	var point := button.get_global_rect().get_center()
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.position = point
		ev.global_position = point
		ev.pressed = down
		Input.parse_input_event(ev)
		await frames(4)
	return true

func walk(world: Node, actor: Node, target: Vector2i) -> bool:
	if not world.command_selected_move(Memory.tile_center_world(target)):
		return false
	for frame in 360:
		if frame % 90 == 0:
			print("WALK TRACE ",actor.world_tile()," → ",target," nav=",world.colonist_navigation_state(0)," sim=",world.simulation_time())
		if actor.world_tile() == target:
			return true
		await process_frame
	return false

func scout_step(world: Node, actor: Node, mem: Object) -> bool:
	var here: Vector2i = actor.world_tile()
	for offset in [Vector2i(6, -5), Vector2i(5, -5), Vector2i(3, -6), Vector2i(6, -2), Vector2i(3, -4)]:
		var target: Vector2i = here + offset
		if mem.is_visible(target) and world.find_path(here, target).ok:
			print("SCOUT WALK ", here, " → ", target)
			return await walk(world, actor, target)
	return false

func local_for(canvas: Control, tile: Vector2i) -> Vector2:
	var rect: Rect2 = canvas.call("map_rect")
	var box: Rect2i = canvas.call("bounds")
	return rect.position + (Vector2(tile - box.position) + Vector2(0.5, 0.5)) * rect.size / float(box.size.x)

func open_camera_map(world: Node, point: Vector2i) -> Control:
	var hud := world.get_node("HUD")
	world.pan_camera(Memory.tile_center_world(point) - world.camera_position())
	await frames(6)
	if not await click_button(hud, "MapButton"):
		return null
	return hud.find_child("MapCanvas", true, false) as Control

func popup_text(node: Node) -> String:
	if node is Label and node.is_visible_in_tree() and ("Iron vein" in node.text or "Copper vein" in node.text):
		return node.text
	for child in node.get_children(true):
		var found := popup_text(child)
		if not found.is_empty():
			return found
	return ""

func hover_at(canvas: Control, local: Vector2) -> void:
	var mouse: Vector2 = canvas.get_global_transform_with_canvas() * local
	var event := InputEventMouseMotion.new()
	event.position = mouse
	event.global_position = mouse
	Input.parse_input_event(event)

func screenshot(canvas: Control, local: Vector2, home: String) -> void:
	var mouse: Vector2 = canvas.get_global_transform_with_canvas() * local
	var event := InputEventMouseMotion.new()
	event.position = mouse
	event.global_position = mouse
	Input.parse_input_event(event)
	await create_timer(1.2).timeout
	await RenderingServer.frame_post_draw
	var path := home.path_join("map-resource-900.png")
	if Guard.no_links(path) and not FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(path):
		root.get_texture().get_image().save_png(path)

func find_live_ore(mem: Object, initial: Dictionary) -> Variant:
	for tile in mem.remembered_ore_tiles():
		if not initial.has(Memory.key(tile)) and mem.is_visible(tile):
			var info: Dictionary = mem.get_remembered_ore(tile)
			if info.ore_remaining > 0 and info.ore_id in [1, 2]:
				return tile
	return null

func sample(home: String) -> void:
	TranslationServer.set_locale("en")
	change_scene_to_file(MENU)
	await frames(14)
	if not await click_button(current_scene, "ColoniesButton") or not await click_button(current_scene, "CreateColony"):
		return
	for _i in 160:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var world := current_scene
	if not ck(world != null and world.has_method("session_slot") and not world.load_failed(), "formal new colony successfully enters"):
		return
	var hud := world.get_node("HUD")
	if hud.call("guide_visible"):
		hud.call("dismiss_guide")
	var stream := world.get_node("ChunkStreamer")
	for _i in 300:
		if stream.is_chunk_active(Vector2i.ZERO):
			break
		await process_frame
	await frames(10)
	var mem: Object = world.map_memory()
	var initial: Dictionary = {}
	for key in mem.explored_keys():
		initial[key] = true
	var actor := world.get_node("Colonists").get_child(0)
	var origin: Vector2i = actor.world_tile()
	world.select_colonist(0)
	world.set_player_simulation_speed(3.0)
	var ore: Variant = null
	var walked := 0
	for _i in 16:
		if not await scout_step(world, actor, mem):
			break
		walked += 1
		await frames(3)
		var candidate: Variant = find_live_ore(mem, initial)
		if candidate is Vector2i and candidate.distance_to(origin) > 15.0:
			ore = candidate
			break
	if not ck(walked > 0 and ore is Vector2i and not initial.has(Memory.key(ore)),
			"normal starting scout actually reveals a new distant ore"):
		return
	var ore_info: Dictionary = mem.get_remembered_ore(ore)
	var label := "Iron vein" if ore_info.ore_id == 1 else "Copper vein"
	print("MAP NEW ORE actor ", actor.world_tile(), " resource=", ore, " observed=", ore_info, " legs=", walked)
	world.get("simulation_clock").set_paused(true)
	var canvas := await open_camera_map(world, ore)
	if not ck(canvas != null and hud.world_map_open(), "actual map opens at naturally observed resource"):
		return
	var now_text: String = canvas.get_tooltip(local_for(canvas, ore))
	ck(now_text.contains(CURRENT) and now_text.contains(label), "current tooltip reads actual known ore")
	hover_at(canvas, local_for(canvas, ore))
	await create_timer(0.9).timeout
	var native_now := popup_text(root)
	print("NATIVE CURRENT ", native_now.replace("\n", " / "))
	ck(native_now.contains(CURRENT), "native tooltip actually visible while cursor stationary")
	world.get("simulation_clock").set_paused(false)
	if not ck(await walk(world, actor, origin), "walk back to actual starting tile"):
		return
	await frames(6)
	world.get("simulation_clock").set_paused(true)
	if not ck(mem.get_state(ore) == Memory.EXPLORED and mem.get_remembered_ore(ore) == ore_info,
			"newly discovered deposit is now true historical observation"):
		return
	await frames(8)
	var native_later := popup_text(root)
	print("NATIVE AFTER ", native_later.replace("\n", " / "))
	ck(native_later.contains(LAST) and not native_later.contains(CURRENT),
		"native tooltip becomes historical without moving pointer")
	var historical: String = canvas.get_tooltip(local_for(canvas, ore))
	ck(historical.contains(LAST) and historical.contains(label) and not historical.contains(CURRENT),
		"map tooltip explicitly identifies resource as last seen, not live")
	var unknown := Vector2i(40, 35)
	if not canvas.call("bounds").has_point(unknown) or mem.get_state(unknown) != Memory.UNEXPLORED:
		var view: Rect2i = canvas.call("bounds")
		unknown = view.position
	ck(mem.get_state(unknown) == Memory.UNEXPLORED, "tooltip test uses truly unknown coordinate")
	var hidden: String = canvas.get_tooltip(local_for(canvas, unknown))
	ck(hidden == UNKNOWN, "unknown tooltip reveals neither hazard nor resource")
	var before_hover: Dictionary = mem.serialize()
	await screenshot(canvas, local_for(canvas, ore), home)
	hover_at(canvas, Vector2(1, 1))
	await create_timer(0.6).timeout
	ck(popup_text(root).is_empty(), "moving into map letterbox dismisses native popup")
	hover_at(canvas, local_for(canvas, ore))
	await create_timer(0.9).timeout
	ck(popup_text(root).contains(LAST), "re-entering hovered historical cell shows historical state")
	if await click_button(hud, "MapClose"):
		await frames(12)
		ck(not hud.world_map_open() and popup_text(root).is_empty(), "closing map removes its native popup")
	ck(mem.serialize() == before_hover and not mem.has_observation(unknown),
		"paused tooltip and dismissal leave observations identical")

func run() -> void:
	var home := Guard.exact_home("uf-map-resource-player.")
	var app := ProjectSettings.globalize_path("user://").trim_suffix("/")
	if home.is_empty() or DisplayServer.get_name() not in ["X11", "Wayland"] \
			or OS.get_environment("UF_MAP_RESOURCE_QA_USER_DIR") != app or not Guard.safe_tree(app) \
			or DirAccess.dir_exists_absolute("user://saves") or FileAccess.file_exists("user://saves"):
		printerr("MAP-RESOURCE-PLAYER refuses non-disposable rendered profile")
		quit(2)
		return
	await sample(home)
	print("MAP-RESOURCE-PLAYER %d/%d" % [attempts - failures, attempts])
	quit(1 if failures else 0)
