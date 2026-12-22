extends SceneTree

## Windowed only, use an isolated user directory for the playable scene.
## Same world and camera, no accelerated simulation or gameplay changes.
const Clock := preload("res://scripts/world/simulation_clock.gd")
const Scene = preload("res://scenes/game/colony_world.tscn")
var failed := false


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, description: String) -> void:
	if not condition:
		push_error(description)
		failed = true


func _capture(seconds: float, label: String) -> Image:
	_check(current_scene.simulation_clock.restore_time(seconds), "time restore")
	for i in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	var out := OS.get_environment("UF_ART_OUTPUT")
	if not out.is_empty() and not label.is_empty():
		_check(frame.save_png(out.path_join(label + ".png")) == OK, "save " + label)
	return frame


func _run() -> void:
	root.size = Vector2i(1280, 720)
	change_scene_to_packed(Scene)
	await scene_changed
	var world := current_scene
	world.debug_set_camera_zoom(3.)
	var hud := world.get_node("HUD")
	hud.dismiss_guide()
	for i in 75:
		await process_frame
	world.set_simulation_paused(true)
	hud.refresh_now()
	hud.set_process(false)
	var clock: float = world.simulation_time()
	for i in 6:
		await process_frame
	_check(clock == world.simulation_time(), "paused clock drifted")
	world.set_process(false)
	var cycle: float = Clock.SECONDS_PER_COLONY_DAY
	var noon := await _capture(cycle * .12, "noon")
	var dusk := await _capture(cycle * .37, "dusk")
	var night := await _capture(cycle * .62, "night")
	var dawn := await _capture(cycle * .87, "dawn")
	var again := await _capture(cycle * 1.12, "")
	var rewind := await _capture(cycle * .62, "")
	_check(noon.get_data() == again.get_data(), "cycle wrap")
	_check(night.get_data() == rewind.get_data(), "clock rewind")
	var panel := Rect2i(16, 12, 184, 59)
	_check(noon.get_region(panel).get_data() == night.get_region(panel).get_data(), "HUD tint")
	var centre := Vector2i(640, 360)
	var sun := noon.get_pixelv(centre)
	var dark := night.get_pixelv(centre)
	_check(sun.v > dark.v and dark.v > .08, "night terrain contrast")
	_check(dusk.get_pixelv(centre).b < dawn.get_pixelv(centre).b, "dusk warmth")
	print("LIGHT RESULT ", not failed)
	quit(1 if failed else 0)
