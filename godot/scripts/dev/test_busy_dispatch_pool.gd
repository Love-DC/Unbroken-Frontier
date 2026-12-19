extends SceneTree

const WorldScene := preload("res://scenes/game/colony_world.tscn")
const Exploration := preload("res://scripts/world/exploration_state.gd")
var checks := 0

# Count only real ordinary enumeration; do not change what it produces.
class CountingWorld extends "res://scripts/dev/colony_exploration.gd":
	var pool_scans := 0

	func _work_candidates(ids: Array) -> Array:
		pool_scans += 1
		return super._work_candidates(ids)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if not _isolated() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var world := WorldScene.instantiate()
	# The original script allocates these two Nodes before _ready parents them.
	# Replacing that script on an unparented scene would orphan both at exit.
	for key in [&"_frontier_view", &"_underground_view"]:
		var abandoned := world.get(key) as Node
		if is_instance_valid(abandoned) and abandoned.get_parent() == null:
			abandoned.free()
	world.set_script(CountingWorld)
	world.set("autoload_save_if_exists", false)
	root.add_child(world)
	current_scene = world
	world.call("set_simulation_paused", true)
	var actor := world.get_node("Colonists").get_child(0) as Node2D
	var other := world.get_node("Colonists").get_child(1) as Node2D
	var id := str(actor.get("stable_id"))
	var other_id := str(other.get("stable_id"))
	var colony: Object = world.call("colony_object")
	var settings: Object = world.call("work_settings_object")
	var site := ""
	for attempt in range(150):
		site = _supplied_reachable_site(world, colony, actor.call("world_tile"))
		if not site.is_empty():
			break
		await process_frame
	_check(not site.is_empty(), "reachable supplied construction fixture")
	if site.is_empty():
		_finish()
		return
	var profile := str(settings.call("create_profile", "Builder", {"construction": 1}))
	settings.call("assign", id, profile)
	settings.call("assign", other_id, profile)
	world.set("pool_scans", 0)
	var start_pass := int(world.get("_dispatch_passes"))
	actor.call("start_rest")
	other.call("start_rest")
	world.call("_dispatch_pass")
	_check(int(world.get("pool_scans")) == 0 and int(world.get("_dispatch_passes")) == start_pass + 1
		and bool(actor.get("is_resting")) and bool(other.get("is_resting")),
		"all resting skips work scan and preserves pass cadence")
	actor.call("stop_rest")
	actor.set("has_move_target", true)
	other.call("stop_rest")
	colony.call("apply_damage", other_id, 100.0)
	world.call("_dispatch_pass")
	_check(int(world.get("pool_scans")) == 0 and bool(actor.get("has_move_target"))
		and not bool(colony.call("is_alive", other_id))
		and str(world.call("debug_claim_owner", "build:" + site)).is_empty(),
		"walking resident and dead idle resident cannot trigger scans or claim a site")
	actor.call("stop")
	world.call("_dispatch_pass")
	var held := str(world.call("debug_claim_owner", "build:" + site)) == id
	_check(int(world.get("pool_scans")) == 1 and held
		and str(actor.get("work_building_id")) == site and str(actor.get("work_source")) == "auto",
		"first idle resident receives the real construction assignment")
	world.call("set_simulation_paused", false)
	world.call("set_player_simulation_speed", 3.0)
	var deadline := Time.get_ticks_msec() + 7000
	while Time.get_ticks_msec() < deadline and float(colony.call("construction_fraction", site)) <= 0.0:
		await process_frame
	_check(float(colony.call("construction_fraction", site)) > 0.0,
		"assigned resident arrives and physically starts construction")
	_finish()


func _supplied_reachable_site(world: Node, colony: Object, here: Vector2i) -> String:
	for x in range(-3, 4):
		for y in range(-3, 4):
			if maxi(absi(x), absi(y)) < 2:
				continue
			var tile := here + Vector2i(x, y)
			if world.call("tile_state", tile) != Exploration.VISIBLE:
				continue
			if not bool((colony.call("can_place", "wood_wall", tile) as Dictionary).get("ok", false)):
				continue
			var path: Dictionary = world.call("_plan_adjacent", here, tile, 8, 2000, {}, {tile: true})
			if not bool(path.get("ok", false)):
				continue
			var blueprint: Dictionary = colony.call("place_blueprint", "wood_wall", tile)
			if bool(blueprint.get("ok", false)):
				var id: String = blueprint.id
				var bill: Dictionary = colony.call("build_materials", id)
				var delivered: Dictionary = colony.call("deliver_material", id, "wood.log", int(bill.get("wood.log", 0)))
				return id if bool(delivered.get("ok", false)) else ""
	return ""


func _isolated() -> bool:
	var home := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return home.is_absolute_path() and home == home.simplify_path() \
		and home.get_file().begins_with("uf-busy-dispatch-") \
		and actual.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func _check(ok: bool, rule: String) -> void:
	if ok:
		checks += 1
	if not ok:
		push_error(rule)


func _finish() -> void:
	print("UF_BUSY_DISPATCH_POOL checks=%d/5" % checks)
	quit(0 if checks == 5 else 1)
