extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Items := preload("res://scripts/world/item_types.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const ACTION := "drop_one_own_carried"
var game: Node
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_PARTIAL_CARGO_DROP passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func menu(actor: Node2D) -> Dictionary:
	return game.call("context_actions_at_screen", root.get_canvas_transform() * actor.global_position)


func has_action(context: Dictionary, id: String) -> bool:
	for row: Dictionary in context.get("actions", []):
		if row.id == id:
			return true
	return false


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-partial-cargo-drop-") \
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
	if ids.is_empty():
		finish()
		return
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	actor.call("stop")
	game.call("_release_auto", actor)
	game.call("select_colonist", 0)
	game.call("debug_move_camera", actor.global_position)
	for _i in 15:
		await process_frame
	var here: Vector2i = actor.call("world_tile")
	var colony: Object = game.call("colony_object")
	var log_item := Items.ID_WOOD_LOG
	if not bool((game.call("_add_ground_items", here, log_item, 2) as Dictionary).get("ok", false)) \
			or not bool((colony.call("add_cargo", id, log_item, 3) as Dictionary).get("ok", false)) \
			or not has_action(menu(actor), ACTION):
		finish()
		return
	var first: Dictionary = colony.call("cargo_of", id)
	var dropped: Dictionary = game.call("execute_context_action", ACTION)
	var kept: Dictionary = colony.call("cargo_of", id)
	if dropped.get("ok", false) and int(dropped.dropped) == 1 and int(kept.get("count", 0)) == 2 \
			and kept.get("cargo_id") == first.get("cargo_id") and int(game.call("ground_item_count", here, log_item)) == 3:
		passed += 1
	if not has_action(menu(actor), ACTION):
		finish()
		return
	colony.call("remove_cargo", id, 2)
	colony.call("add_cargo", id, log_item, 2)
	var replacement: Dictionary = colony.call("cargo_of", id)
	var stale: Dictionary = game.call("execute_context_action", ACTION)
	if not stale.get("ok", false) and replacement.get("cargo_id") != kept.get("cargo_id") \
			and colony.call("cargo_of", id) == replacement and int(game.call("ground_item_count", here, log_item)) == 3:
		passed += 1
	var streamer: Object = game.get("_streamer")
	var old_group: Dictionary = streamer.call("capture_ground_items_at", here, log_item)
	if not has_action(menu(actor), ACTION):
		finish()
		return
	game.call("debug_inject_transfer_fault", "cargo_remove")
	var denied: Dictionary = game.call("execute_context_action", ACTION)
	game.call("debug_clear_transfer_fault")
	if not denied.get("ok", false) and colony.call("cargo_of", id) == replacement \
			and streamer.call("capture_ground_items_at", here, log_item) == old_group:
		passed += 1
	game.call("_add_ground_items", here, log_item, Items.MAX_STACK_COUNT - 3)
	var full := menu(actor)
	game.call("debug_remove_ground_items", here, log_item, 1)
	var space := menu(actor)
	var moving := false
	for step: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		if bool(game.call("command_selected_move", World.tile_center_world(here + step))) and bool(actor.get("has_move_target")):
			moving = true
			break
	var cached: Dictionary = game.call("execute_context_action", ACTION)
	if not has_action(full, ACTION) and has_action(full, "drop_own_carried_stack") and has_action(space, ACTION) \
			and moving and not bool(cached.get("ok", false)) and bool(actor.get("has_move_target")) \
			and colony.call("cargo_of", id) == replacement:
		passed += 1
	finish()
