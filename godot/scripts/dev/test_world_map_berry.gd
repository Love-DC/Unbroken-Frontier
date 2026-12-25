extends SceneTree
## Real rendered first colony inspection. Run with a fresh isolated
## XDG_DATA_HOME (Linux) or APPDATA (Windows) named uf-map-berry.*
const Launch := preload("res://scripts/rules/world_launch.gd")
const World := "res://scenes/game/colony_world.tscn"
const Plants := preload("res://scripts/world/plant_types.gd")
const State := preload("res://scripts/world/exploration_state.gd")

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func tooltip_at(canvas: Control, tile: Vector2i) -> String:
	var view: Rect2 = canvas.map_rect()
	var b: Rect2i = canvas.bounds()
	var point := view.position + (Vector2(tile - b.position) + Vector2(0.5, 0.5)) * view.size / float(canvas.span())
	return canvas.call("_get_tooltip", point)

func run() -> void:
	var home := OS.get_environment("APPDATA" if OS.get_name() == "Windows" else "XDG_DATA_HOME").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if not home.get_file().begins_with("uf-map-berry.") or not app.begins_with(home + "/") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file(World) != OK:
		quit(2)
		return
	await frames(50)
	var world := current_scene
	var hud := world.get_node("HUD")
	if hud.guide_visible():
		hud.dismiss_guide()
	world.set_simulation_paused(true)
	hud.toggle_world_map()
	await frames(60)
	if not hud.world_map_open():
		quit(2)
		return
	var canvas: Control = hud.get("_map_canvas")
	var memory: Object = world.map_memory()
	var bounds: Rect2i = canvas.bounds()
	var berry = null
	var unknown = null
	var other = null
	for y in range(bounds.position.y, bounds.end.y):
		for x in range(bounds.position.x, bounds.end.x):
			var t := Vector2i(x, y)
			if memory.get_state(t) == State.UNEXPLORED:
				if unknown == null: unknown = t
			elif memory.get_remembered_plant(t).get("species", 0) == Plants.BERRY_BUSH:
				if berry == null: berry = t
			elif other == null:
				other = t
	if berry == null or unknown == null or other == null:
		printerr("Map berry scenario requires observed natural berry from normal opening and contrast tiles")
		quit(2)
		return
	var failures := 0
	var checks := 0
	for pair in [["en", "Berry bush"], ["zh_CN", "浆果灌木"]]:
		TranslationServer.set_locale(pair[0])
		await frames(2)
		var label: String = pair[1]
		for choice in [[berry, true], [unknown, false], [other, false]]:
			checks += 1
			var tip := tooltip_at(canvas, choice[0])
			if tip.contains(label) != choice[1]:
				failures += 1
				printerr(pair[0], " at ", choice[0], ": ", tip)
	print("World map berries: %d/%d passed (%s); natural berry %s" % [checks - failures, checks, DisplayServer.get_name(), berry])
	quit(1 if failures else 0)
