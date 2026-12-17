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
