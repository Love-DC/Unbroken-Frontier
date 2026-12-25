extends SceneTree
## Run with a fresh isolated XDG_DATA_HOME (Linux) or APPDATA (Windows)
## whose basename starts with uf-map-clock.; set UF_MAP_CLOCK_QA_USER_DIR
## to the expected absolute user:// directory in that profile.
const Launch := preload("res://scripts/rules/world_launch.gd")
const MapMemory := preload("res://scripts/world/exploration_state.gd")
const WORLD := "res://scenes/game/colony_world.tscn"
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.pressed = down
		Input.parse_input_event(event)
		await frames(2)

func click(at: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	root.push_input(motion, true)
	await frames(2)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = at
		event.global_position = at
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event, true)
		await frames(2)


func map_toolbar_fits(hud: Node) -> bool:
	var previous := Rect2()
	var viewport := root.get_visible_rect()
	for path: String in ["_map_home", "_map_focus", "_map_pause", "_map_close"]:
		var button := hud.get(path) as Button
		if button == null or not button.is_visible_in_tree():
			return false
		var bounds := button.get_global_rect()
		if bounds.size.x < 44.0 or bounds.size.y < 32.0 or not viewport.encloses(bounds) \
				or previous.end.x > bounds.position.x:
			return false
		previous = bounds
	return true


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func run() -> void:
	var home := OS.get_environment("APPDATA" if OS.get_name() == "Windows" else "XDG_DATA_HOME").replace("\\", "/").simplify_path().trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if not home.get_file().begins_with("uf-map-clock.") or not app.begins_with(home + "/") \
			or OS.get_environment("UF_MAP_CLOCK_QA_USER_DIR").replace("\\", "/").trim_suffix("/") != app \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file(WORLD) != OK:
		quit(2)
		return
	await frames(20)
	var world := current_scene
	var hud := world.get_node("HUD")
	if hud.guide_visible():
		hud.dismiss_guide()
	await key(KEY_M)
	var label: Label = hud.get("_map_title")
	check(hud.world_map_open() and label.is_visible_in_tree(), "actual HUD map title is visible")
	# Keep the map open while toggling the real clock to verify live refresh.
	for row in [
		["en", "Exploration map - time paused", "Exploration map - time continues"],
		["zh_CN", "探索地图 — 时间已暂停", "探索地图 — 时间继续流逝"],
	]:
		TranslationServer.set_locale(row[0])
		for paused in [true, false]:
			world.set_simulation_paused(paused)
			await frames(20)
			check(world.is_simulation_paused() == paused and hud.world_map_open(),
				"map doesn't change actual clock state")
			var expected: String = row[1] if paused else row[2]
			check(label.text == expected, "%s paused=%s: '%s', expected '%s'" % [row[0], paused, label.text, expected])
	# The visible toolbar must remain reachable at the narrow desktop size.
	var pause_button := hud.get("_map_pause") as Button
	check(map_toolbar_fits(hud) and pause_button != null and not pause_button.disabled,
		"all four toolbar controls fit the viewport without overlap")
	if pause_button == null:
		quit(1)
		return
	var command_canvas: Control = hud.get("_map_canvas")
	var command_center: Vector2i = command_canvas.get("_center")
	var command_camera: Vector2 = world.camera_position()
	world.set_player_simulation_speed(2.0)
	await frames(20)
	for paused in [true, false]:
		var active_text: String = "暂停" if paused else "继续"
		var label_before: String = pause_button.text
		await click(pause_button.get_global_rect().get_center())
		await frames(6)
		var expected_after: String = "继续" if paused else "暂停"
		check(label_before == active_text and pause_button.text == expected_after
			and world.is_simulation_paused() == paused and hud.world_map_open()
			and command_canvas.get("_center") == command_center
			and world.camera_position().is_equal_approx(command_camera)
			and is_equal_approx(world.player_simulation_speed(), 2.0),
			"visible map button changes only the clock and label (paused=%s)" % paused)
	# At either supported viewport, the actual keyboard commands must close
	# and reopen the map without moving the camera or unpausing the world.
	world.set_simulation_paused(true)
	var original_camera: Vector2 = world.camera_position()
	await key(KEY_ESCAPE)
	check(not hud.world_map_open() and world.camera_position().is_equal_approx(original_camera)
		and world.is_simulation_paused(), "Escape closes only the map")
	world.pan_camera(Vector2(128.0, 96.0))
	var camera: Vector2 = world.camera_position()
	await key(KEY_M)
	var canvas: Control = hud.get("_map_canvas")
	var close: Control = hud.get("_map_close")
	var viewport := root.get_visible_rect()
	check(hud.world_map_open() and canvas.get("_center") == MapMemory.world_pos_to_tile(camera)
		and world.camera_position().is_equal_approx(camera), "M reopens centered on the current camera")
	check(close.is_visible_in_tree() and viewport.encloses(close.get_global_rect()),
		"close command remains visible inside viewport")
	await key(KEY_M)
	check(not hud.world_map_open() and world.is_simulation_paused(), "M closes without resuming time")
	print("World map clock: %d/%d passed (%s)" % [checks - failures, checks, DisplayServer.get_name()])
	quit(1 if failures else 0)
