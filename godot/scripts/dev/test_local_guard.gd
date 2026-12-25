extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const Threats := preload("res://scripts/world/frontier_threats.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const ACTION := "guard_until_clear"
var game: Node
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_LOCAL_GUARD passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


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
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-local-guard-") \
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
	var guard: Node2D = game.call("_colonist_by_id", a)
	var other: Node2D = game.call("_colonist_by_id", b)
	var here: Vector2i = guard.call("world_tile")
	var other_tile: Vector2i = other.call("world_tile")
	var colony: Object = game.call("colony_object")
	var bench := nearest_building(colony, Buildings.TYPE_WOOD_WORKSHOP, here, Vector2i.RIGHT)
	if bench.is_empty():
		finish()
		return
	var site := str(bench.id)
	var output_origin: Vector2i = colony.call("building_interact_tile", site)
	for job in Settings.KNOWN_JOBS:
		game.call("set_work_priority", a, job, 2 if job == Settings.JOB_PRODUCTION else 0)
	for id: String in [a, b]:
		var actor: Node = game.call("_colonist_by_id", id)
		actor.call("stop")
		game.call("_release_auto", actor)
		game.call("debug_set_food", id, 90.0)
	if not bool((colony.call("add_cargo", a, Items.ID_WOOD_LOG, 1) as Dictionary).get("ok", false)) \
			or not bool((game.call("command_set_production", site, true, 1) as Dictionary).get("ok", false)):
		finish()
		return
	var enemy: Dictionary = {}
	for y in range(-12, 13):
		for x in range(-12, 13):
			enemy = Threats.candidate(Vector2i(x, y))
			if not enemy.is_empty():
				break
		if not enemy.is_empty():
			break
	if enemy.is_empty() or not bool(colony.call("introduce_monster", enemy)):
		finish()
		return
	var foe := str(enemy.id)
	var near := here + Vector2i(0, -3)
	if not bool(colony.call("move_monster", foe, near)):
		finish()
		return
	game.get("fog").call("refresh_visible")
	game.call("select_colonist", 1)
	if int(game.call("issue_combat_position", "hold", other_tile)) != 1:
		finish()
		return
	game.call("select_colonist", 0)
	game.call("debug_move_camera", guard.global_position)
	for _i in 12:
		await process_frame
	var context: Dictionary = game.call("context_actions_at_screen", root.get_canvas_transform() * guard.global_position)
	var offered := false
	for row: Dictionary in context.get("actions", []):
		if row.id == ACTION:
			offered = true
			break
	var ordered: Dictionary = game.call("execute_context_action", ACTION)
	if not offered or not bool(ordered.get("ok", false)):
		finish()
		return
	game.call("debug_step_colonists", 0.05)
	if str(game.call("combat_mode", a)) == "hold_until_clear" and str(game.call("combat_mode", b)) == "hold":
		passed += 1
	game.call("_dispatch_pass")
	game.call("_tick_combat_orders")
	game.call("_tick_combat_orders")
	var before: Dictionary = colony.call("monster_record", foe)
	colony.call("move_monster", foe, here + Vector2i.UP)
	game.call("_tick_combat_orders")
	var after: Dictionary = colony.call("monster_record", foe)
	var scheduler: Object = game.get("scheduler")
	var order_key := "produce:" + site
	if str(game.call("combat_mode", a)) == "hold_until_clear" \
			and str(scheduler.call("owner_of", order_key)).is_empty() and int(after.hp) < int(before.hp):
		passed += 1
	colony.call("move_monster", foe, here + Vector2i(30, 0))
	game.call("_tick_combat_orders")
	var still_guarding := str(game.call("combat_mode", a)) == "hold_until_clear"
	game.call("_tick_combat_orders")
	if still_guarding and str(game.call("combat_mode", a)).is_empty() and str(game.call("combat_mode", b)) == "hold":
		passed += 1
	game.call("_dispatch_pass")
	if str(scheduler.call("owner_of", order_key)) != a:
		finish()
		return
	for _i in 480:
		if not bool(colony.call("production_enabled", site)):
			break
		game.call("debug_step_colonists", 0.05)
	var planks := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			planks += int(game.call("ground_item_count", output_origin + Vector2i(x, y), Items.ID_WOOD_PLANK))
	if planks == 1 and int(colony.call("production_remaining", site)) == 0 and str(game.call("combat_mode", b)) == "hold":
		passed += 1
	finish()
