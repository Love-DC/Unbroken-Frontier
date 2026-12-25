extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Research := preload("res://scripts/world/research_tree.gd")
const World := preload("res://scripts/world/exploration_state.gd")
var game: Node
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_RESEARCH_WORKROOM passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-research-workroom-") \
			or not ProjectSettings.globalize_path("user://").replace("\\", "/").to_lower().begins_with(home.to_lower() + "/") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	game.call("set_simulation_paused", true)
	for _i in 100:
		await process_frame
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var a := str(ids[0])
	var actor: Node = game.call("_colonist_by_id", a)
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var origin := here
	for distance in range(2, 7):
		for y in range(-distance, distance + 1):
			for x in range(-distance, distance + 1):
				if maxi(absi(x), absi(y)) == distance and _fit(colony, here + Vector2i(x, y)):
					origin = here + Vector2i(x, y)
					break
			if origin != here:
				break
		if origin != here:
			break
	if origin == here:
		finish()
		return
	var bench_place: Dictionary = colony.call("place_building", Buildings.TYPE_RESEARCH_BENCH, origin)
	if not bool(bench_place.get("ok", false)):
		finish()
		return
	var bench := str(bench_place.id)
	var station: Vector2i = colony.call("building_interact_tile", bench)
	for y in range(-1, 3):
		for x in range(-1, 3):
			if x in [-1, 2] or y in [-1, 2]:
				var kind := Buildings.TYPE_WOOD_DOOR if x == 0 and y == 2 else Buildings.TYPE_WOOD_WALL
				if not bool((colony.call("place_building", kind, origin + Vector2i(x, y)) as Dictionary).get("ok", false)):
					finish()
					return
	for offset: Vector2i in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.ONE]:
		if not bool((colony.call("place_building", Buildings.TYPE_WOOD_ROOF, origin + offset) as Dictionary).get("ok", false)):
			finish()
			return
	var roof: Dictionary = colony.call("place_blueprint", Buildings.TYPE_WOOD_ROOF, station)
	if not bool(roof.get("ok", false)):
		finish()
		return
	var roof_id := str(roof.id)
	game.call("teleport_colonist", 0, World.tile_center_world(station))
	game.get("fog").call("refresh_visible")
	game.call("select_colonist", 0)
	var tech := Research.TECH_STOCK_PLANNING
	var command: Dictionary = game.call("command_selected_research", bench, tech)
	if not bool(command.get("ok", false)):
		finish()
		return
	var period := float(actor.get("work_period"))
	var initial: Dictionary = colony.call("room_at", station)
	game.call("_apply_research_cycle", actor, station)
	var first := float(colony.call("progress_of", tech))
	if bool(initial.get("enclosed", false)) and not bool(initial.get("sheltered", false)) \
			and is_equal_approx(first, period) and not bool(colony.call("is_unlocked", tech)):
		passed += 1
	var materials: Dictionary = colony.call("build_materials", roof_id)
	for item: String in materials:
		var delivered: Dictionary = colony.call("deliver_material", roof_id, item, int(materials[item]))
		if int(delivered.get("accepted", 0)) != int(materials[item]):
			finish()
			return
	var finished: Dictionary = colony.call("advance_construction", roof_id, 60.0)
	game.call("_apply_research_cycle", actor, station)
	var second := float(colony.call("progress_of", tech))
	if bool(finished.get("completed", false)) and is_equal_approx(second - first, period * 1.25) \
			and str(actor.get("work_building_id")) == bench:
		passed += 1
	var removed := bool(game.call("demolish_building", roof_id))
	var already := float(colony.call("progress_of", tech))
	game.call("_apply_research_cycle", actor, station)
	var third := float(colony.call("progress_of", tech))
	if removed and is_equal_approx(already, second) and is_equal_approx(third - second, period) \
			and not bool(colony.call("is_unlocked", tech)):
		passed += 1
	for _i in 24:
		if bool(colony.call("is_unlocked", tech)):
			break
		game.call("_apply_research_cycle", actor, station)
	if bool(colony.call("is_unlocked", tech)) and is_equal_approx(float(colony.call("progress_of", tech)), Research.required_seconds(tech)):
		passed += 1
	finish()


func _fit(colony: Object, at: Vector2i) -> bool:
	for y in range(-1, 3):
		for x in range(-1, 3):
			var area := at + Vector2i(x, y)
			if int(game.call("tile_state", area)) != World.VISIBLE or not bool(game.call("is_tile_walkable", area)) \
					or game.call("_colonist_on_tile", area) != null or not (game.call("building_at", area) as Dictionary).is_empty():
				return false
	return bool((colony.call("can_place", Buildings.TYPE_RESEARCH_BENCH, at) as Dictionary).get("ok", false))
