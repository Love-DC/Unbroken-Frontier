extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const ACTION := "toggle_wood_stockpile_mode"
var game: Node
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_WOOD_STOCKPILE_MODE passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func menu(tile: Vector2i) -> Dictionary:
	return game.call("context_actions_at_screen", root.get_canvas_transform() * World.tile_center_world(tile))


func has_mode(context: Dictionary) -> bool:
	for row: Dictionary in context.get("actions", []):
		if row.id == ACTION:
			return true
	return false


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-wood-stockpile-mode-") \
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
	var id := str(ids[0])
	var actor: Node = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var chosen := here
	for offset: Vector2i in [Vector2i(2, 0), Vector2i(0, 2), Vector2i(-2, 0), Vector2i(0, -2), Vector2i(3, 1)]:
		var at := here + offset
		if bool(game.call("_stockpile_ground", at)) and game.call("_colonist_on_tile", at) == null \
				and not bool(game.call("has_ground_items", at)) and bool((game.call("_plan_direct", here, at, 2000) as Dictionary).get("ok", false)):
			chosen = at
			break
	if chosen == here or int(game.call("mark_stockpile_rect", chosen, chosen, false)) != 1:
		finish()
		return
	game.call("debug_move_camera", World.tile_center_world(chosen))
	for _i in 12:
		await process_frame
	var colony: Object = game.call("colony_object")
	var settings: Object = game.get("work_settings")
	game.call("debug_split_profiles")
	for resident in ids:
		var node: Node = game.call("_colonist_by_id", str(resident))
		node.call("stop")
		game.call("_release_auto", node)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", str(resident), job, 0)
		game.call("debug_set_food", str(resident), 90.0)
	game.call("set_work_priority", id, Settings.JOB_HAULING, 3)
	var berry := Food.FOOD_ITEM_ID
	var log_item := Items.ID_WOOD_LOG
	if not bool((colony.call("add_cargo", id, berry, 2) as Dictionary).get("ok", false)):
		finish()
		return
	var before: Dictionary = colony.call("cargo_of", id)
	var scheduler: Object = game.get("scheduler")
	var job := "stockpile:deliver:%d,%d:%s" % [chosen.x, chosen.y, id]
	game.call("_dispatch_pass")
	if str(scheduler.call("owner_of", job)) == id and has_mode(menu(chosen)):
		passed += 1
	var switched: Dictionary = game.call("execute_context_action", ACTION)
	if not bool(switched.get("ok", false)):
		finish()
		return
	for _i in 300:
		if str(scheduler.call("owner_of", job)).is_empty():
			break
		game.call("debug_step_colonists", 0.05)
	game.call("_dispatch_pass")
	if str(scheduler.call("owner_of", job)).is_empty() and colony.call("cargo_of", id) == before \
			and int(game.call("ground_item_count", chosen, berry)) == 0:
		passed += 1
	colony.call("remove_cargo", id, 2)
	colony.call("add_cargo", id, log_item, 1)
	game.call("_dispatch_pass")
	if str(scheduler.call("owner_of", job)) == id:
		for _i in 300:
			if str(scheduler.call("owner_of", job)).is_empty():
				break
			game.call("debug_step_colonists", 0.05)
	if (colony.call("cargo_of", id) as Dictionary).is_empty() and int(game.call("ground_item_count", chosen, log_item)) == 1:
		passed += 1
	var persisted: Dictionary = settings.call("serialize")
	var replica := Settings.new()
	var decoded := replica.deserialize(JSON.parse_string(JSON.stringify(persisted)))
	var erase := int(game.call("mark_stockpile_rect", chosen, chosen, true))
	var readd := int(game.call("mark_stockpile_rect", chosen, chosen, false))
	if decoded and replica.stockpile_requires_wood(chosen) and erase == 1 and readd == 1 \
			and not bool(settings.call("stockpile_requires_wood", chosen)):
		passed += 1
	finish()
