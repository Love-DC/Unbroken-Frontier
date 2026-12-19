extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const ACTION := "bed_reassign_preference"
var game: Node
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_BED_REASSIGNMENT passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func menu(tile: Vector2i) -> Dictionary:
	return game.call("context_actions_at_screen", root.get_canvas_transform() * World.tile_center_world(tile))


func reassignment(context: Dictionary) -> Dictionary:
	for action: Dictionary in context.get("actions", []):
		if action.id == ACTION:
			return action
	return {}


func nearest_building(colony: Object, type_id: String, here: Vector2i, aside: Vector2i) -> Dictionary:
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius or (x * aside.x + y * aside.y) <= 0:
					continue
				var at := here + Vector2i(x, y)
				if int(game.call("tile_state", at)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.RIGHT)) != World.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.DOWN)) != World.VISIBLE:
					continue
				if game.call("_colonist_on_tile", at) != null or game.call("_colonist_on_tile", at + Vector2i.RIGHT) != null:
					continue
				if not bool((game.call("_plan_direct", here, at + Vector2i.DOWN, 2000) as Dictionary).get("ok", false)):
					continue
				var placed: Dictionary = colony.call("place_building", type_id, at)
				if bool(placed.get("ok", false)):
					return {"id": str(placed.id), "tile": at}
	return {}



func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-bed-reassignment-") \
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
	var b := str(ids[1])
	var actor_a: Node = game.call("_colonist_by_id", a)
	var actor_b: Node = game.call("_colonist_by_id", b)
	var here: Vector2i = actor_a.call("world_tile")
	var other_start: Vector2i = actor_b.call("world_tile")
	var colony: Object = game.call("colony_object")
	var first := nearest_building(colony, Buildings.TYPE_WOOD_BED, here, Vector2i.LEFT)
	var old := nearest_building(colony, Buildings.TYPE_WOOD_BED, here, Vector2i.RIGHT)
	var spare := nearest_building(colony, Buildings.TYPE_WOOD_BED, here, Vector2i.UP)
	if first.is_empty() or old.is_empty() or spare.is_empty():
		finish()
		return
	var target := str(first.id)
	var former := str(old.id)
	var tile: Vector2i = first.tile
	if not bool(colony.call("set_bed_preference", target, a, true)) \
			or not bool(colony.call("set_bed_preference", former, b, true)):
		finish()
		return
	game.call("debug_set_food", a, 90.0)
	game.call("debug_set_food", b, 90.0)
	game.call("debug_move_camera", World.tile_center_world(tile))
	game.call("teleport_colonist", 0, World.tile_center_world(tile))
	actor_a.call("start_rest")
	game.call("select_colonist", 1)
	for _i in 12:
		await process_frame
	var occupied_rejected := reassignment(menu(tile)).is_empty()
	game.call("teleport_colonist", 0, World.tile_center_world(here))
	actor_a.call("stop")
	game.call("debug_set_energy", a, 40.0)
	game.call("select_colonist", 0)
	var on_way := bool(game.call("_command_selected_rest_at_bed", target))
	game.call("select_colonist", 1)
	if occupied_rejected and on_way and reassignment(menu(tile)).is_empty() \
			and str(colony.call("bed_preference_owner", target)) == a:
		passed += 1
	actor_a.call("stop")
	game.call("teleport_colonist", 1, World.tile_center_world(old.tile))
	actor_b.call("start_rest")
	if reassignment(menu(tile)).is_empty() and str(colony.call("bed_preference_owner", former)) == b:
		passed += 1
	game.call("teleport_colonist", 1, World.tile_center_world(other_start))
	actor_b.call("stop")
	game.get("fog").call("refresh_visible")
	var choices := reassignment(menu(tile))
	if choices.is_empty() or str(choices.offer.former) != a or str(choices.offer.resident) != b:
		finish()
		return
	var committed: Dictionary = game.call("execute_context_action", ACTION)
	if committed.ok and str(colony.call("bed_preference_owner", target)) == b \
			and str(colony.call("bed_preference_owner", former)).is_empty() \
			and str(colony.call("bed_preference_owner", str(spare.id))).is_empty() \
			and not bool(actor_a.get("has_move_target")) and not bool(actor_b.get("has_move_target")):
		passed += 1
	game.call("debug_set_energy", a, 90.0)
	game.call("debug_set_energy", b, 5.0)
	game.call("_evaluate_rest")
	if bool(actor_b.get("has_move_target")) and str(actor_b.get("work_source")) == "rest_travel" \
			and actor_b.get("path_goal_tile") == tile and not bool(actor_a.get("has_move_target")):
		passed += 1
	finish()
