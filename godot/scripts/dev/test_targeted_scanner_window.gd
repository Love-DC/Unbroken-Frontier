extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Ledger := preload("res://scripts/world/underground_ledger.gd")
const Geology := preload("res://scripts/world/underground_geology.gd")
const Surface := preload("res://scripts/world/surface_ore.gd")
const Chunks := preload("res://scripts/world/chunk_coords.gd")
var game: Node
var passed := 0

class IronPatchBounds extends RefCounted:
	var allowed: Dictionary = {}

	func contains_tile(tile: Vector2i) -> bool:
		return allowed.has(tile)


func _initialize() -> void:
	_run.call_deferred()


func _finish() -> void:
	print("UF_TARGETED_SCANNER passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)


func _run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	if not home.is_absolute_path() or not home.get_file().begins_with("uf-targeted-scanner-") \
			or not ProjectSettings.globalize_path("user://").replace("\\", "/").to_lower().begins_with(home.to_lower() + "/") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		_finish()
		return
	await scene_changed
	game = current_scene
	game.call("set_simulation_paused", true)
	for _i in 100:
		await process_frame
	var colony: Object = game.call("colony_object")
	var ids: Array = game.call("_living_ids")
	if ids.is_empty():
		_finish()
		return
	var id := str(ids[0])
	var worker: Node = game.call("_colonist_by_id", id)
	var here: Vector2i = worker.call("world_tile")
	colony.call("add_research_seconds", "deep_drilling", 10000.0)
	colony.call("add_research_seconds", "ground_penetrating_scanner", 10000.0)
	var pending := "building:%d" % int(colony.get("next_building_id"))
	var session: Object = game.get("_session")
	var real_bounds: Object = game.call("_session_extent", session)
	var site: Dictionary = {}
	for radius in range(2, 6):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if not site.is_empty() or maxi(absi(x), absi(y)) != radius:
					continue
				var candidate := here + Vector2i(x, y)
				var gen := candidate + Vector2i(2, 0)
				if not _fit(colony, Buildings.TYPE_UNDERGROUND_SCANNER, candidate) \
						or not _fit(colony, Buildings.TYPE_BASIC_GENERATOR, gen):
					continue
				var expected := _ordinary_geology_candidates(pending, candidate, real_bounds)
				if not expected.is_empty():
					site = {"at": candidate, "gen": gen, "copper": expected.copper, "iron": expected.iron}
	if site.is_empty() or session == null:
		_finish()
		return
	var machine: Dictionary = colony.call("place_building", Buildings.TYPE_UNDERGROUND_SCANNER, site.at)
	var generator: Dictionary = colony.call("place_building", Buildings.TYPE_BASIC_GENERATOR, site.gen)
	if str(machine.get("id", "")) != pending or not generator.get("ok", false):
		_finish()
		return
	var supply := str(generator.id)
	var goal: Vector2i = colony.call("building_interact_tile", pending)
	game.call("teleport_colonist", 0, World.tile_center_world(goal))
	game.get("fog").call("refresh_visible")
	game.call("select_colonist", 0)
	game.call("debug_move_camera", World.tile_center_world(site.at))
	for _frame in 14:
		await process_frame
	var scheduler: Object = game.get("scheduler")
	var key := "industrial:" + pending
	var scan := "industrial_scan_once:" + Items.ID_COPPER_ORE
	var ledger: Object = colony.get("_underground")
	var before: Dictionary = ledger.call("serialize")
	colony.call("set_industrial_power_disabled", supply, true)
	if not _choose(site.at, scan):
		_finish()
		return
	game.call("_apply_industrial_cycle", worker, goal)
	if not bool(game.call("_industrial_powered", pending)) and str(scheduler.call("owner_of", key)) == id \
			and ledger.call("serialize") == before:
		passed += 1
	colony.call("set_industrial_power_disabled", supply, false)
	# Isolate the negative case to a real, nonmatching natural iron patch.
	# Temporarily restrict only the scene's existing deposit bounds adapter;
	# no false geology, rows or depletion are written to the live ledger.
	var only_iron := IronPatchBounds.new()
	for cell: Dictionary in site.iron.cells:
		only_iron.allowed[Vector2i(int(cell.x), int(cell.y))] = true
	session.set("_finite_policy", only_iron)
	game.call("_apply_industrial_cycle", worker, goal)
	session.set("_finite_policy", real_bounds)
	if str(scheduler.call("owner_of", key)).is_empty() and not bool(worker.get("has_work_target")) \
			and ledger.call("serialize") == before:
		passed += 1
	if not _choose(site.at, scan):
		_finish()
		return
	game.call("_apply_industrial_cycle", worker, goal)
	var actual: Array = ledger.call("deposits")
	if actual.size() == 1 and actual[0] == site.copper and int(actual[0].ore_id) == Surface.ORE_COPPER \
			and str(scheduler.call("owner_of", key)).is_empty() and int(ledger.call("next_index", pending)) == 1:
		passed += 1
	var reference := Ledger.new()
	if reference.deserialize(ledger.call("serialize")):
		var expected: Dictionary = reference.discover(Chunks.SEED, pending, site.at, real_bounds)
		if not expected.is_empty() and _choose(site.at, "industrial_operate"):
			game.call("_apply_industrial_cycle", worker, goal)
			if ledger.call("serialize") == reference.serialize() and str(scheduler.call("owner_of", key)) == id:
				passed += 1
	_finish()


func _fit(colony: Object, type_id: String, origin: Vector2i) -> bool:
	if not bool((colony.call("can_place", type_id, origin) as Dictionary).get("ok", false)):
		return false
	for cell: Vector2i in Buildings.footprint_cells(type_id, origin):
		if int(game.call("tile_state", cell)) != World.VISIBLE or game.call("_colonist_on_tile", cell) != null:
			return false
	return true


func _ordinary_geology_candidates(scanner: String, origin: Vector2i, bounds: Object) -> Dictionary:
	var found := {}
	for attempt in range(Geology.MAX_ATTEMPTS):
		var row := Geology.candidate(Chunks.SEED, scanner, 0, origin, attempt)
		if row.is_empty():
			continue
		var key := "copper" if int(row.ore_id) == Surface.ORE_COPPER else "iron"
		if found.has(key):
			continue
		var legal := true
		if bounds != null:
			for cell: Dictionary in row.cells:
				if not bool(bounds.call("contains_tile", Vector2i(int(cell.x), int(cell.y)))):
					legal = false
					break
		if legal:
			found[key] = row
		if found.size() == 2:
			return found
	return {}


func _choose(at: Vector2i, action_id: String) -> bool:
	var menu: Dictionary = game.call("context_actions_at_screen", root.get_canvas_transform() * World.tile_center_world(at))
	for action: Dictionary in menu.get("actions", []):
		if str(action.get("id", "")) == action_id:
			return bool((game.call("execute_context_action", action_id) as Dictionary).get("ok", false))
	return false
