extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Fauna := preload("res://scripts/world/fauna_ecology.gd")
const Menu := preload("res://scripts/world/architect_menu.gd")
var game: Node
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_WOVEN_FENCE passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-woven-fence-") \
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
	var maker: Node = game.call("_colonist_by_id", a)
	var here: Vector2i = maker.call("world_tile")
	var colony: Object = game.call("colony_object")
	var chosen: Variant = null
	for y in range(-4, 5):
		for x in range(-4, 5):
			var tile := here + Vector2i(x, y)
			if chosen != null or absi(x) + absi(y) < 3:
				continue
			var clear := true
			for offset: Vector2i in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.DOWN, Vector2i(-1, 1),
					Vector2i.RIGHT, Vector2i.UP, Vector2i(-1, -1), Vector2i(-2, 0), Vector2i.LEFT + Vector2i.UP]:
				var at := tile + offset
				if int(game.call("tile_state", at)) != World.VISIBLE or game.call("_colonist_on_tile", at) != null \
						or not bool(game.call("is_tile_walkable", at)):
					clear = false
					break
			if clear and bool((colony.call("can_place", Buildings.TYPE_WOVEN_FENCE, tile) as Dictionary).get("ok", false)) \
					and bool((game.call("_plan_direct", here, tile, 4096) as Dictionary).get("ok", false)):
				chosen = tile
	if not chosen is Vector2i:
		finish()
		return
	var fence: Vector2i = chosen
	var outside := fence + Vector2i.DOWN
	var crop_side := fence + Vector2i.LEFT
	var ctx := {"terrain_at": _terrain, "blocked": Callable(game, "fauna_tile_blocked")}
	var plan: Dictionary = colony.call("place_blueprint", Buildings.TYPE_WOVEN_FENCE, fence)
	if not bool(plan.get("ok", false)):
		finish()
		return
	var site := str(plan.id)
	var arc: Dictionary = colony.call("build_materials", site)
	var fiber := Items.ID_PLANT_MATERIAL
	if int(arc.get(fiber, 0)) == 3 and Menu.label_for(Buildings.TYPE_WOVEN_FENCE) != Buildings.TYPE_WOVEN_FENCE \
			and Fauna._movement_edge_open(ctx, outside, fence) and Fauna._can_bite_through_edge(ctx, outside, crop_side):
		passed += 1
	game.call("debug_split_profiles")
	for resident in ids:
		var id := str(resident)
		var actor: Node = game.call("_colonist_by_id", id)
		actor.call("stop")
		game.call("_release_auto", actor)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
		game.call("debug_set_food", id, 90.0)
	game.call("set_work_priority", a, Settings.JOB_HAULING, 4)
	game.call("set_work_priority", a, Settings.JOB_CONSTRUCTION, 2)
	if not bool((colony.call("add_cargo", a, fiber, 3) as Dictionary).get("ok", false)):
		finish()
		return
	for _i in 3:
		if bool(colony.call("is_complete", site)):
			break
		game.call("_dispatch_pass")
		for _tick in 420:
			game.call("debug_step_colonists", 0.05)
	if bool(colony.call("is_complete", site)) and (colony.call("cargo_of", a) as Dictionary).is_empty() \
			and not Fauna._movement_edge_open(ctx, outside, fence) \
			and not Fauna._can_bite_through_edge(ctx, outside, crop_side):
		passed += 1
	var enclosed_walls := true
	for offset: Vector2i in [Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]:
		var wall: Dictionary = colony.call("place_building", Buildings.TYPE_WOOD_WALL, crop_side + offset)
		enclosed_walls = enclosed_walls and bool(wall.get("ok", false))
	var room: Dictionary = colony.call("room_at", crop_side)
	var walk: Dictionary = game.call("find_path", outside, fence, 80)
	if enclosed_walls and not bool(room.get("enclosed", false)) and bool(walk.get("ok", false)) \
			and bool(game.call("is_tile_walkable", fence)):
		passed += 1
	# Clear our temporary south-west wall before checking the same diagonal;
	# the fence is the only blocking edge whose lifetime this gate measures.
	var lower: Dictionary = game.call("building_at", crop_side + Vector2i.DOWN)
	game.call("demolish_building", str(lower.get("id", "")))
	if bool(game.call("demolish_building", site)) and Fauna._movement_edge_open(ctx, outside, fence) \
			and Fauna._can_bite_through_edge(ctx, outside, crop_side):
		passed += 1
	finish()


func _terrain(tile: Vector2i) -> int:
	var read: Dictionary = game.call("tile_walkability", tile)
	return int(read.get("terrain", -1))
