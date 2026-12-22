extends SceneTree

## Controlled official colony scene; no native-window or free-play claim.
## Run per fresh UF_CI_ISOLATED_PROFILE: -- plank|meal|iron|authored.
## Authored case uses docs/creators/material-cabinet/garden.joinery.json in user://mods.

const Launch := preload("res://scripts/rules/world_launch.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const Jobs := preload("res://scripts/world/work_settings.gd")
const MOD := "garden.joinery"
const CASES := {
	"plank": ["selected_shared_plank", Buildings.TYPE_WOOD_WORKSHOP, Buildings.TYPE_WOOD_STORAGE],
	"meal": ["selected_shared_meal", Buildings.TYPE_WOOD_COOKSTOVE, Buildings.TYPE_WOOD_FOOD_BIN],
	"iron": ["selected_shared_iron", Buildings.TYPE_IRON_SMELTER, Buildings.TYPE_MINERAL_DEPOT],
	"authored": ["selected_authored_batch", "garden.pack_kit", ""],
}
var game: Node
var colony: Object
var lottery := ""
var n := 0
var passed := 0
var actor: Node2D
var who := ""
var key := ""
var bench := ""
var tile := Vector2i.ZERO
var item := ""
var need := 0
var dest := Vector2i.ZERO
var storage := ""
var scheduler: Object
var base_pile := 0
var output_item := ""
var output_count := 0

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, msg: String) -> bool:
	n += 1
	if ok:
		passed += 1
	print("CHECK ", ok, " ", msg)
	return ok

func finish() -> void:
	print("NAMED_REST_REPLAY case=", lottery, " ", passed, "/", n)
	quit(0 if n > 0 and passed == n else 2)

func frames(count: int) -> void:
	for _i in count:
		await process_frame

func snapshot() -> Dictionary:
	return {"rest": actor.get("is_resting"), "source": actor.get("work_source"),
		"work": actor.get("has_work_target"), "move": actor.get("has_move_target"),
		"slot_owner": scheduler.call("owner_of", key), "in_hand": colony.call("carried_count", who),
		"stored": 0 if storage.is_empty() else colony.call("storage_total", storage, item),
		"bill": colony.call("production_remaining", bench), "progress": colony.call("production_progress", bench),
		"out": output_nearby()}

func output_nearby() -> int:
	var count := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			count += int(game.call("ground_item_count", dest + Vector2i(x, y), output_item))
	return count

func ends_rest_on_work(state: Dictionary) -> bool:
	return not state.rest and state.work and state.slot_owner == who

func unchanged_stock_and_bill(now: Dictionary, before: Dictionary) -> bool:
	return now.in_hand == before.in_hand and now.stored == before.stored and now.bill == before.bill \
		and is_equal_approx(now.progress, before.progress) and now.out == before.out

func context(tile_at: Vector2i) -> Dictionary:
	var screen := root.get_canvas_transform() * Grid.tile_center_world(tile_at)
	return game.call("context_actions_at_screen", screen)

func ids_of(payload: Dictionary) -> Array:
	return (payload.get("actions", []) as Array).map(func(row: Dictionary): return row.get("id", ""))

func nearest_building(type_id: String, here: Vector2i, aside: Vector2i) -> Dictionary:
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius or (x * aside.x + y * aside.y) <= 0:
					continue
				var at := here + Vector2i(x, y)
				if int(game.call("tile_state", at)) != Grid.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.RIGHT)) != Grid.VISIBLE \
						or int(game.call("tile_state", at + Vector2i.DOWN)) != Grid.VISIBLE:
					continue
				if game.call("_colonist_on_tile", at) != null or game.call("_colonist_on_tile", at + Vector2i.RIGHT) != null:
					continue
				if not bool((game.call("_plan_direct", here, at + Vector2i.DOWN, 2000) as Dictionary).get("ok", false)):
					continue
				var placed: Dictionary = colony.call("place_building", type_id, at)
				if placed.get("ok", false):
					return {"id": placed.id, "tile": at}
	return {}

func advance_one() -> void:
	game.call("set_simulation_paused", false)
	game.call("_advance_simulation", 1.0 / 30.0)
	game.call("set_simulation_paused", true)

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var home := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/")
	if args.size() != 1 or not CASES.has(args[0]) or not home.is_absolute_path() \
			or home != home.simplify_path() or not actual.begins_with(home + "/") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	lottery = args[0]
	var spec: Array = CASES[lottery]
	var profile: Dictionary = {MOD: true} if lottery == "authored" else {}
	var launch := Launch.stage_new(root, profile)
	if not ck(launch.get("ok", false), "isolated exact WorldLaunch " + str(launch)):
		finish()
		return
	if change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	await frames(90)
	game = current_scene
	game.call("set_simulation_paused", true)
	game.set_process(false)
	game.get_node("HUD").call("dismiss_guide")
	colony = game.call("colony_object")
	scheduler = game.get("scheduler")
	var residents: Array = game.call("_living_ids")
	if not ck(residents.size() == 2 and not bool(game.call("load_failed")), "real colony and two residents"):
		finish()
		return
	for id: String in residents:
		var a: Node = game.call("_colonist_by_id", id)
		a.call("stop")
		game.call("_release_auto", a)
		game.call("debug_set_food", id, 90.0)
		game.call("debug_set_energy", id, 12.0)
		for job: String in Jobs.KNOWN_JOBS:
			game.call("set_work_priority", id, job, 0)
	game.call("select_colonist", 0)
	who = str(game.call("selected_colonist_id"))
	actor = game.call("_colonist_by_id", who)
	var from: Vector2i = actor.call("world_tile")
	var building := nearest_building(spec[1], from, Vector2i.RIGHT)
	if not ck(not building.is_empty(), "visible reachable workstation fixture"):
		finish()
		return
	bench = building.id
	tile = building.tile
	key = "produce:" + bench
	dest = colony.call("building_interact_tile", bench)
	var recipe := str(colony.call("production_recipe_of", bench))
	item = Recipes.input_item(recipe)
	need = Recipes.input_count(recipe)
	output_item = Recipes.output_item(recipe)
	output_count = Recipes.output_count(recipe)
	if not ck(not item.is_empty() and need > 0 and output_count > 0, "authoritative recipe available"):
		finish()
		return
	if str(spec[2]) != "":
		var depot := nearest_building(spec[2], from, Vector2i.LEFT)
		if not ck(not depot.is_empty(), "visible reachable input storage fixture"):
			finish()
			return
		storage = depot.id
		if not ck(int(colony.call("add_storage", storage, item, need).get("accepted", 0)) == need, "exact input stocked"):
			finish()
			return
	elif not ck(colony.call("add_cargo", who, item, need).get("ok", false), "exact authored input carried"):
		finish()
		return
	base_pile = output_nearby()
	game.call("debug_move_camera", Grid.tile_center_world(tile))
	await frames(8)
	game.call("debug_set_energy", who, 12.0)
	advance_one()
	if not ck(bool(actor.get("is_resting")) and not bool(actor.get("has_work_target")), "actual low-energy simulation starts ordinary rest"):
		finish()
		return
	var queued := context(tile)
	print("QUEUED TARGET ", queued.get("target", {}), " ACTIONS ", ids_of(queued))
	if not ck(ids_of(queued).has("production_4"), "real context offers shared four-batch command"):
		finish()
		return
	if not ck(game.call("execute_context_action", "production_4").get("ok", false), "shared order accepted"):
		finish()
		return
	game.call("set_work_priority", who, Jobs.JOB_PRODUCTION, 4)
	advance_one()
	var before := snapshot()
	print("QUEUED_STATE ", before)
	ck(before.rest and not before.work and before.slot_owner == "" and before.bill == 4 \
		and before.stored + before.in_hand == need and before.out == base_pile, "shared bill queues without waking, claiming, or consuming")
	if not candidate_negatives(before, spec[0]):
		finish()
		return
	var offer := context(tile)
	if not ck(ids_of(offer).has(spec[0]), "all four workplaces can name a resident in ordinary rest"):
		finish()
		return
	var submit: Dictionary = game.call("execute_context_action", spec[0])
	var current := snapshot()
	var first_trip: Dictionary = (game.get("_auto_assignments") as Dictionary).get(who, {})
	ck(first_trip.get("named_production", false) \
		and str(actor.get("work_kind")) == ("produce" if storage.is_empty() else "produce_fetch"), \
		"only the accepted player-named trip carries the rest exemption")
	print("NAMED_ACCEPTED ", current)
	ck(submit.get("ok", false) and ends_rest_on_work(current) and current.source == "auto" \
		and unchanged_stock_and_bill(current, before), "named batch wakes resident using the original route and reservations")
	advance_one()
	var after := snapshot()
	print("NAMED_POST_TICK ", after)
	ck(ends_rest_on_work(after) and unchanged_stock_and_bill(after, before), \
		"first positive step preserves the named trip without early material or bill mutations")
	var saw_bench_leg := false
	for _i in range(1800):
		advance_one()
		if str(actor.get("work_kind")) == "produce":
			var current_trip: Dictionary = (game.get("_auto_assignments") as Dictionary).get(who, {})
			saw_bench_leg = saw_bench_leg or (is_same(first_trip, current_trip) \
				and current_trip.get("named_production", false) and scheduler.call("owner_of", key) == who \
				and int(colony.call("carried_count", who)) == need)
		if int(colony.call("production_remaining", bench)) == 3 or not actor.get("has_work_target"):
			break
	ck(saw_bench_leg, "production leg preserves the original named assignment, claim and exact carried input")
	advance_one()
	var done := snapshot()
	print("NAMED_DONE ", done)
	ck(done.rest and done.bill == 3 and done.slot_owner == "" and not done.work \
		and not (game.get("_auto_assignments") as Dictionary).has(who) \
		and done.in_hand + done.stored == 0 and done.out == base_pile + output_count, \
		"tired worker completes only the named batch, releases it and returns to rest")
	finish()


func candidate_negatives(before: Dictionary, action: String) -> bool:
	var other := "Colonist1"
	if not ck(bool(scheduler.call("claim", key, other)), "other worker owns a real production claim"):
		return false
	ck(not ids_of(context(tile)).has(action) and scheduler.call("owner_of", key) == other,
		"named command will not steal another worker's assignment")
	scheduler.call("release", key, other)
	var from: Vector2i = actor.call("world_tile")
	var home: Vector2 = actor.global_position
	var plan: Dictionary = game.call("_plan_direct", from, dest, 2000)
	if not ck(plan.get("ok", false) and plan.path.size() > 1, "negative fixture has a real manual route"):
		return false
	if not ck(bool(actor.call("command_path", plan.path, Grid.tile_center_world(dest), dest, 2000)), "ordinary manual route accepted"):
		return false
	advance_one()
	ck(actor.get("work_source") == "manual" and not actor.get("is_resting") \
		and actor.get("has_move_target") and not ids_of(context(tile)).has(action) \
		and unchanged_stock_and_bill(snapshot(), before), "manual movement remains active and cannot be replaced by named production")
	actor.call("stop")
	actor.global_position = home
	advance_one()
	if not ck(ids_of(context(tile)).has(action), "resting resident is offered a named batch before changing hunger"):
		return false
	game.call("debug_set_food", who, 1.0)
	var stale: Dictionary = game.call("execute_context_action", action)
	ck(not stale.get("ok", false) and snapshot().rest and snapshot().slot_owner == "" \
		and unchanged_stock_and_bill(snapshot(), before), "stale menu rejects newly hungry resident with no claim or transfer")
	game.call("debug_set_food", who, 90.0)
	if not ck(ids_of(context(tile)).has(action) and game.call("execute_context_action", action).get("ok", false),
			"new named assignment accepted before hunger interrupts"):
		return false
	game.call("debug_set_food", who, 1.0)
	advance_one()
	ck(not actor.get("has_work_target") and snapshot().slot_owner == "" and unchanged_stock_and_bill(snapshot(), before), \
		"urgent hunger still interrupts an active named batch and protects its materials")
	game.call("debug_set_food", who, 90.0)
	actor.call("stop")
	actor.global_position = home
	advance_one()

	# Real chosen medical rest, not just an injected string. Teleport only the
	# tired resident's fixture position so this tests in-bed, not travel.
	var bed := nearest_building(Buildings.TYPE_WOOD_BED, from, Vector2i.UP)
	if not ck(not bed.is_empty(), "medical rest uses a real reachable bed fixture"):
		return false
	actor.call("stop")
	actor.global_position = Grid.tile_center_world(bed.tile)
	colony.call("apply_damage", who, 15.0)
	if not ck(bool(game.call("_command_selected_rest_at_bed", bed.id, true)) \
			and actor.get("is_resting") and actor.get("work_source") == "chosen_recovery_bed_rest", "real chosen medical order starts in bed"):
		return false
	ck(not ids_of(context(tile)).has(action) and actor.get("is_resting") and snapshot().slot_owner == "" \
		and unchanged_stock_and_bill(snapshot(), before), "medical recovery cannot be displaced by named production")
	game.call("_stop_recovery_bed", actor, who)
	colony.call("remove_building", bed.id)
	colony.call("recover_health", who, 15.0)
	actor.global_position = home
	advance_one()

	if not ck(ids_of(context(tile)).has(action) and game.call("execute_context_action", action).get("ok", false), \
			"fresh named trip before cancellation"):
		return false
	ck(not game.call("execute_context_action", action).get("ok", false) and ends_rest_on_work(snapshot()), \
		"repeating the spent menu neither starts a new batch nor drops the current one")
	if not ck(ids_of(context(tile)).has("production_toggle") \
			and game.call("execute_context_action", "production_toggle").get("ok", false) \
			and not bool(colony.call("production_enabled", bench)), "ordinary pause cancels the named trip"):
		return false
	advance_one()
	ck(snapshot().rest and snapshot().slot_owner == "" and not (game.get("_auto_assignments") as Dictionary).has(who) \
		and unchanged_stock_and_bill(snapshot(), before), \
		"pause releases the trip, preserves its bill and materials and lets the resident rest")
	if not ck(ids_of(context(tile)).has("production_toggle") \
			and game.call("execute_context_action", "production_toggle").get("ok", false) \
			and bool(colony.call("production_enabled", bench)) \
			and snapshot().rest and snapshot().slot_owner == "" \
			and unchanged_stock_and_bill(snapshot(), before), "resuming the shared bill does not itself wake the named resident"):
		return false
	return true
