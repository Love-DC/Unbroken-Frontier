extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const Recipe := preload("res://scripts/world/recipe_types.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
var game: Node2D
var power_events := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func finish() -> void:
	print("UF_SWITCHABLE_COPPER_LOADS passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-switchable-copper-loads-") \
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
	var maker: Node = game.call("_colonist_by_id", id)
	var here: Vector2i = maker.call("world_tile")
	var colony: Object = game.call("colony_object")
	colony.call("add_research_seconds", "deep_drilling", 10000.0)
	colony.call("add_research_seconds", "ground_penetrating_scanner", 10000.0)
	var site := layout(colony, here)
	if site.is_empty():
		print("UF_SWITCHABLE_COPPER_LOADS_GATE layout=0")
		finish()
		return
	var saw := str((colony.call("place_building", Buildings.TYPE_COPPER_SAWBENCH, site.saw) as Dictionary).get("id", ""))
	var generator := str((colony.call("place_building", Buildings.TYPE_BASIC_GENERATOR, site.generator) as Dictionary).get("id", ""))
	var lamp := str((colony.call("place_building", Buildings.TYPE_COPPER_WORK_LAMP, site.lamp) as Dictionary).get("id", ""))
	var drill := str((colony.call("place_building", Buildings.TYPE_DEEP_DRILLER, site.drill) as Dictionary).get("id", ""))
	if saw.is_empty() or generator.is_empty() or lamp.is_empty() or drill.is_empty():
		print("UF_SWITCHABLE_COPPER_LOADS_GATE placements=0")
		finish()
		return
	print("UF_SWITCHABLE_COPPER_LOADS_GATE placements=1")
	colony.connect("power_setting_changed", _power_changed)
	game.call("select_colonist", 0)
	if not powered(saw) and not powered(lamp) and not powered(drill) \
			and choose(site.lamp, "industrial_power_off") and power_events == 1 \
			and powered(saw) and powered(drill) and not powered(lamp):
		passed += 1
	print("UF_SWITCHABLE_COPPER_LOADS_GATE overload=%d" % int(passed == 1))
	game.call("debug_split_profiles")
	for resident in ids:
		var person := str(resident)
		var actor: Node = game.call("_colonist_by_id", person)
		actor.call("stop")
		game.call("_release_auto", actor)
		for job in Settings.KNOWN_JOBS:
			game.call("set_work_priority", person, job, 0)
		game.call("debug_set_food", person, 90.0)
	var work: Vector2i = colony.call("building_interact_tile", saw)
	game.call("teleport_colonist", 0, World.tile_center_world(work))
	game.get("fog").call("refresh_visible")
	game.call("set_work_priority", id, Settings.JOB_PRODUCTION, 2)
	if not bool((colony.call("add_cargo", id, Items.ID_WOOD_LOG, 1) as Dictionary).get("ok", false)) \
			or not bool((game.call("command_set_production", saw, true, 1) as Dictionary).get("ok", false)):
		finish()
		return
	var cargo_before: Dictionary = colony.call("cargo_of", id)
	game.call("_dispatch_pass")
	for _i in 180:
		if float(colony.call("production_progress", saw)) > 0.0:
			break
		game.call("debug_step_colonists", 0.05)
	var progress := float(colony.call("production_progress", saw))
	if not choose(site.saw, "industrial_power_off") or not choose(site.lamp, "industrial_power_on"):
		finish()
		return
	for _i in 100:
		game.call("debug_step_colonists", 0.05)
	if progress > 0.0 and progress < 4.0 and power_events == 3 \
			and not powered(saw) and powered(lamp) and powered(drill) \
			and float(colony.call("production_progress", saw)) == progress \
			and colony.call("cargo_of", id) == cargo_before and int(colony.call("production_remaining", saw)) == 1 \
			and _output(work) == 0:
		passed += 1
	var restored := Colony.new()
	if restored.deserialize(colony.call("serialize")) \
			and bool(restored.get_building(saw).get("power_disabled", false)) \
			and not bool(restored.get_building(lamp).get("power_disabled", false)) \
			and restored.production_remaining(saw) == 1 and restored.production_progress(saw) == progress:
		passed += 1
	if not choose(site.lamp, "industrial_power_off") or not choose(site.saw, "industrial_power_on"):
		finish()
		return
	game.call("_dispatch_pass")
	for _i in 480:
		if not bool(colony.call("production_enabled", saw)):
			break
		game.call("debug_step_colonists", 0.05)
	if power_events == 5 and powered(saw) and powered(drill) and not powered(lamp) \
			and not bool(colony.call("production_enabled", saw)) and _output(work) == 2 \
			and (colony.call("cargo_of", id) as Dictionary).is_empty():
		passed += 1
	finish()


func layout(colony: Object, here: Vector2i) -> Dictionary:
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var at := here + Vector2i(x, y)
				if int(game.call("tile_state", at + Vector2i.DOWN)) != World.VISIBLE \
						or game.call("_colonist_on_tile", at + Vector2i.DOWN) != null:
					continue
				var slots := {"saw": at, "generator": at + Vector2i(2, 0), "lamp": at + Vector2i(1, -1), "drill": at + Vector2i(4, 0)}
				var types := {"saw": Buildings.TYPE_COPPER_SAWBENCH, "generator": Buildings.TYPE_BASIC_GENERATOR,
					"lamp": Buildings.TYPE_COPPER_WORK_LAMP, "drill": Buildings.TYPE_DEEP_DRILLER}
				var footprints: Dictionary = {}
				for key: String in slots:
					for cell: Vector2i in Buildings.footprint_cells(types[key], slots[key]):
						footprints[cell] = key
				var good := true
				for key: String in slots:
					var origin: Vector2i = slots[key]
					var entry: Vector2i = Buildings.interact_tile(types[key], origin)
					if footprints.has(entry) and footprints[entry] != key:
						good = false
						break
					if not bool((colony.call("can_place", types[key], origin) as Dictionary).get("ok", false)):
						good = false
						break
					for cell: Vector2i in Buildings.footprint_cells(types[key], origin):
						if game.call("_colonist_on_tile", cell) != null or int(game.call("tile_state", cell)) != World.VISIBLE:
							good = false
							break
				if good and bool((game.call("_plan_direct", here, at + Vector2i.DOWN, 4096) as Dictionary).get("ok", false)):
					return slots
	return {}


func _power_changed() -> void:
	power_events += 1


func powered(id: String) -> bool:
	return bool(game.call("_industrial_powered", id))


func choose(tile: Vector2i, id: String) -> bool:
	var screen: Vector2 = game.get_global_transform_with_canvas() * World.tile_center_world(tile)
	var data: Dictionary = game.call("context_actions_at_screen", screen)
	for action: Dictionary in data.get("actions", []):
		if str(action.get("id", "")) == "industrial_operate":
			return false
	for action: Dictionary in data.get("actions", []):
		if str(action.get("id", "")) == id:
			return bool((game.call("execute_context_action", id) as Dictionary).get("ok", false))
	return false


func _output(finish_at: Vector2i) -> int:
	var count := 0
	for y in range(-1, 2):
		for x in range(-1, 2):
			count += maxi(0, int(game.call("ground_item_count", finish_at + Vector2i(x, y), Items.ID_WOOD_PLANK)))
	return count
