extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const ACTION := "toggle_automatic_duty"
var game: Node
var passed := 0
var checked := 0


func _initialize() -> void:
	run.call_deferred()


func check_stage(stage: String, ok: bool) -> void:
	checked += 1
	if ok:
		passed += 1
	print("UF_AUTOMATIC_DUTY_STAGE %s %s" % [stage, "PASS" if ok else "FAIL"])


func finish() -> void:
	print("UF_AUTOMATIC_DUTY passed=%d total=6" % passed)
	quit(0 if passed == 6 and checked == 6 else 1)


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



func toggle(actor: Node2D) -> bool:
	game.call("debug_move_camera", actor.global_position)
	for _i in 12:
		await process_frame
	var menu: Dictionary = game.call("context_actions_at_screen", root.get_canvas_transform() * actor.global_position)
	for choice: Dictionary in menu.get("actions", []):
		if choice.id == ACTION:
			return bool((game.call("execute_context_action", ACTION) as Dictionary).get("ok", false))
	return false


func run_batch(colony: Object, site: String) -> void:
	for _i in 500:
		if not bool(colony.call("production_enabled", site)):
			return
		game.call("debug_step_colonists", 0.05)


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-automatic-duty-") \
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
	var first: Node2D = game.call("_colonist_by_id", a)
	var second: Node2D = game.call("_colonist_by_id", b)
	var here: Vector2i = first.call("world_tile")
	var second_start: Vector2i = second.call("world_tile")
	var colony: Object = game.call("colony_object")
	var bench := nearest_building(colony, Buildings.TYPE_WOOD_WORKSHOP, here, Vector2i.RIGHT)
	if bench.is_empty():
		finish()
		return
	var site := str(bench.id)
	var shared := str(game.call("work_profile_of", a))
	if shared.is_empty() or str(game.call("work_profile_of", b)) != shared:
		finish()
		return
	for job in Settings.KNOWN_JOBS:
		game.call("set_work_priority", a, job, 2 if job == Settings.JOB_PRODUCTION else 0)
	for id in [a, b]:
		var actor: Node = game.call("_colonist_by_id", id)
		actor.call("stop")
		game.call("_release_auto", actor)
		game.call("debug_set_food", id, 90.0)
		game.call("debug_set_energy", id, 90.0)
	var log_item := Items.ID_WOOD_LOG
	if not bool((colony.call("add_cargo", a, log_item, 2) as Dictionary).get("ok", false)) \
			or not bool((game.call("command_set_production", site, true, 1) as Dictionary).get("ok", false)):
		finish()
		return
	var scheduler: Object = game.get("scheduler")
	var key := "produce:" + site
	game.call("_dispatch_pass")
	if str(scheduler.call("owner_of", key)) != a:
		finish()
		return
	game.call("select_colonist", 0)
	check_stage("toggle_keeps_active_batch", await toggle(first) and str(scheduler.call("owner_of", key)) == a
			and str(first.get("work_building_id")) == site and str(game.call("work_profile_of", b)) == shared)
	run_batch(colony, site)
	game.call("debug_set_energy", a, 5.0)
	game.call("_evaluate_rest")
	check_stage("off_duty_can_finish_and_rest", int(colony.call("production_remaining", site)) == 0
			and int(colony.call("carried_count", a)) == 1 and bool(first.get("is_resting")))
	first.call("stop_rest")
	game.call("debug_set_energy", a, 90.0)
	var walked := bool(game.call("command_selected_move", World.tile_center_world(here)))
	for _i in 240:
		if not bool(first.get("has_move_target")):
			break
		game.call("debug_step_colonists", 0.05)
	if not bool((game.call("command_set_production", site, true, 1) as Dictionary).get("ok", false)):
		finish()
		return
	# Off-duty A is the only worker carrying a log; no assignment holds it.
	# The idle bench needs input, rather than wrongly advertising A's cargo.
	var report: Array = game.call("production_report", site)
	check_stage("off_duty_cargo_not_advertised", report.size() == 1
			and str(report[0].get("status", "")) == "waiting for input")
	var stocked: Dictionary = colony.call("add_cargo", b, log_item, 1)
	if not stocked.get("ok", false):
		finish()
		return
	game.call("_dispatch_pass")
	var second_finished := false
	if str(scheduler.call("owner_of", key)) == b and str(second.get("work_building_id")) == site:
		run_batch(colony, site)
		second_finished = int(colony.call("carried_count", b)) == 0 and int(colony.call("carried_count", a)) == 1 \
				and walked and first.call("world_tile") == here
	check_stage("second_worker_produces_while_first_walks", second_finished)
	game.call("teleport_colonist", 1, World.tile_center_world(second_start))
	var first_resumed := false
	if await toggle(first) and bool((game.call("command_set_production", site, true, 1) as Dictionary).get("ok", false)):
		game.call("_dispatch_pass")
		if str(scheduler.call("owner_of", key)) == a and str(game.call("work_profile_of", a)) == shared:
			run_batch(colony, site)
			first_resumed = int(colony.call("carried_count", a)) == 0 \
					and int(colony.call("production_remaining", site)) == 0
	check_stage("first_worker_resumes_and_produces", first_resumed)
	# A different slot adopts that slot's own world. Save and load the live
	# slot, then verify our specific bench and edited priorities survived.
	var slot := str(game.call("session_slot"))
	var same_world := false
	if await toggle(first) and (game.get("_off_duty_workers") as Dictionary).has(a) and not slot.is_empty():
		if bool(game.call("save_slot", slot)):
			var loaded: Dictionary = game.call("load_slot", slot)
			if bool(loaded.get("ok", false)):
				var restored: Object = game.call("colony_object")
				same_world = restored != null and bool(restored.call("has_building", site)) \
						and str(game.call("session_slot")) == slot \
						and (game.get("_off_duty_workers") as Dictionary).is_empty() \
						and str(game.call("work_profile_of", a)) == shared and str(game.call("work_profile_of", b)) == shared \
						and int(game.call("work_priority_of", a, Settings.JOB_PRODUCTION)) == 2 \
						and int(game.call("work_priority_of", b, Settings.JOB_PRODUCTION)) == 2
	check_stage("same_slot_keeps_role_clears_temporary_duty_flag", same_world)
	finish()
