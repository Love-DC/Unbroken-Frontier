extends SceneTree

## Two-process fresh player entry with natural timber, construction, production, and hauling.
## Synthetic viewport input and normal player commands; never seeds world or inventory.
## Use a fresh canonical /tmp/uf-fresh-plank.XXXXXX XDG_DATA_HOME for both processes.
## Use --prepare-pending then --verify-pending to checkpoint before the first plank.
## Use --prepare then --verify for the established completed-order checkpoint.
## Append --build-storehouse to both phases to follow four stocked planks into a finished large wood storehouse.
## Optional: append --fog-on or --fog-off to both completed-order phases.
## Use a fresh isolated profile per arm; the default new-world seed and corruption ON must match.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const ArchitectInput := preload("res://scripts/dev/architect_input.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")
const Ore := preload("res://scripts/world/surface_ore.gd")
const Menu := "res://scenes/menus/main_menu/main_menu.tscn"
const WorldSave := preload("res://scripts/world/world_save.gd")
const BuildingTypes := preload("res://scripts/world/building_types.gd")
const STORE := "wood_storage"
const LARGE_STORE := "wood_storehouse"
const WORKSHOP := "wood_workshop"
const LOG := "wood.log"
const PLANK := "wood.plank"
const FOG := "uf.fog_of_war"
const CORRUPTION := "uf.corruption"
const FOG_BUTTON := "Mod_uf_fog_of_war"
const FOG_PAIR_SEED := 20261130
const WITNESS := "user://fresh-plank-witness.json"
var checks := 0
var failures := 0
var reading := false
var pending_order := false
var fog_mode := ""
var build_storehouse := false
var prove_iron_source := false
var prove_iron_depot := false
var prove_iron_supply := false
var prove_iron_smelter := false
var prove_reinforced := false
var reinforced_workshop := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	prove_reinforced = args in [PackedStringArray(["--prepare-reinforced"]), PackedStringArray(["--verify-reinforced"])]
	if prove_reinforced:
		args = PackedStringArray(["--prepare-iron-smelter" if args[0] == "--prepare-reinforced" else "--verify"])
	if args in [PackedStringArray(["--prepare-iron-source"]), PackedStringArray(["--prepare-iron-depot"]),
			PackedStringArray(["--prepare-iron-supply"]), PackedStringArray(["--prepare-iron-smelter"])]:
		prove_iron_smelter = args[0] == "--prepare-iron-smelter"
		prove_iron_supply = args[0] == "--prepare-iron-supply" or prove_iron_smelter
		prove_iron_depot = args[0] == "--prepare-iron-depot"
		prove_iron_source = true
		args = PackedStringArray(["--prepare"])
	if args.size() == 2 and args[0] in ["--prepare", "--verify"] \
			and args[1] in ["--fog-on", "--fog-off", "--build-storehouse"]:
		build_storehouse = args[1] == "--build-storehouse"
		if not build_storehouse:
			fog_mode = args[1]
		args.resize(1)
	pending_order = args in [PackedStringArray(["--prepare-pending"]), PackedStringArray(["--verify-pending"])]
	reading = args in [PackedStringArray(["--verify"]), PackedStringArray(["--verify-pending"])]
	if (not reading and args not in [PackedStringArray(["--prepare"]), PackedStringArray(["--prepare-pending"])]) \
			or Guard.exact_home("uf-fresh-plank.") == "" \
			or (reading != FileAccess.file_exists(WITNESS)) \
			or (not reading and DirAccess.dir_exists_absolute("user://saves")):
		printerr("UF_FRESH_PLANK_REFUSED")
		quit(2)
		return
	root.size = Vector2i(1280, 720)
	if not _check(change_scene_to_file(Menu) == OK, "formal menu"):
		_finish()
		return
	for _i in 18:
		await process_frame
	var witness: Dictionary = {}
	if reading:
		var decoded: Variant = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
		if not _check(decoded is Dictionary and str(decoded.get("slot", "")) == "colony_1" \
				and int(decoded.get("pid", 0)) > 0 and int(decoded.get("pid")) != OS.get_process_id(),
				"separately launched reader and same isolated slot"):
			_finish()
			return
		if bool(decoded.get("pending_order", false)) != pending_order:
			_check(false, "matching test checkpoint mode")
			_finish()
			return
		witness = decoded
		if bool(witness.get("reinforced", false)) != prove_reinforced:
			_check(false, "matching reinforced witness mode")
			_finish()
			return
		if bool(witness.get("build_storehouse", false)) != build_storehouse:
			_check(false, "matching storehouse witness mode")
			_finish()
			return
		if str(witness.get("fog_mode", "")) != fog_mode:
			_check(false, "matching fog witness arm")
			_finish()
			return
	elif not fog_mode.is_empty() and not await _select_fog_arm():
		_finish()
		return
	if not await _click_new_colony_button("ColoniesButton") \
			or not await _click_new_colony_button("Load_" + str(witness.slot) if reading else "CreateColony"):
		_finish()
		return
	if not _check(await _wait(func() -> bool:
		return current_scene != null and current_scene.name == "ColonyWorld" \
			and current_scene.call("colony_object") != null and current_scene.call("colonist_ids").size() == 2, 50),
			"playable colony with two founders"):
		_finish()
		return
	var world := current_scene
	if not _check(not bool(world.call("load_failed")) and str(world.call("session_slot")) == "colony_1",
			"normal session success"):
		_finish()
		return
	if not fog_mode.is_empty():
		var enabled: Dictionary = world.get("_session").call("get_bound_rules").get("enabled", {})
		var seed := int(world.call("get_streamer_stats").get("seed", -1))
		if not _check(enabled.get(FOG) == (fog_mode == "--fog-on") and enabled.get(CORRUPTION) == true \
				and seed == FOG_PAIR_SEED, "fog selection bound to session with fixed seed and corruption",
				"arm=%s seed=%s enabled=%s" % [fog_mode, seed, enabled]):
			_finish()
			return
	if reading:
		if prove_reinforced:
			await _verify_reinforced(world, witness)
		elif pending_order:
			await _verify_pending(world, witness)
		else:
			_verify(world, witness)
	else:
		await _produce(world)
	_finish()


func _select_fog_arm() -> bool:
	if not await _click_new_colony_button("ModsButton"):
		return false
	var toggle := current_scene.find_child(FOG_BUTTON, true, false) as CheckBox
	if not _check(toggle != null and toggle.button_pressed, "official fog defaults on"):
		return false
	var expect_on := fog_mode == "--fog-on"
	if not expect_on and not await _click_new_colony_button(FOG_BUTTON):
		return false
	return _check(toggle.button_pressed == expect_on, "official fog checkbox matches arm") \
			and await _click_new_colony_button("Apply")


func _produce(world: Node) -> void:
	var colony: Object = world.call("colony_object")
	var hud := world.get_node("HUD")
	var scout := world.get_node("Colonists").get_child(0)
	if not _check(world.call("building_ids").is_empty()
			and int(colony.call("storage_total_all", PLANK)) == 0, "no prebuilt facilities or planks"):
		return
	if hud.call("guide_visible"):
		hud.call("dismiss_guide")
	for _i in 4:
		await process_frame
	var speed: Rect2 = hud.call("time_control_button_rect", "3x")
	if not _check(speed.has_area(), "player 3x control exists"):
		return
	await _click(speed.get_center())
	if not _check(is_equal_approx(float(world.call("player_simulation_speed")), 3.0), "player chooses 3x"):
		return

	for id in world.call("colonist_ids"):
		for job in ["construction", "hauling", "production", "foraging", "chopping", "mining"]:
			world.call("set_work_priority", id, job, 3 if job == "chopping" else (0 if job == "mining" else 1))
	var timber := _visible_timber(world)
	if int(timber.trees) < 3 and int(timber.logs) < 14:
		world.call("select_colonist", 0)
		for target in [Vector2i(-3, 3), Vector2i(-6, 7), Vector2i(-7, 10)]:
			if not _check(bool(world.call("command_selected_move", Memory.tile_center_world(target))), "ordinary scout order"):
				return
			if not _check(await _wait(func(): return scout.call("world_tile") == target, 40), "scout travels normally"):
				return
	var sites := {}
	for type_id in [STORE, WORKSHOP]:
		await _key(KEY_B)
		var index := await ArchitectInput.find_row(world, type_id, _key)
		if not _check(index >= 0, "architect offers " + type_id):
			return
		await ArchitectInput.choose(world, index, _key)
		var origin := _pick_origin(colony, type_id, scout.call("world_tile"))
		if not _check(origin != Vector2i(32767, 32767), "naturally legal visible site " + type_id):
			return
		await _center(world, origin)
		await _click(_point(origin))
		var status: Dictionary = world.call("architect_status")
		var id := str(status.get("last_placed_id", ""))
		if not _check(not id.is_empty() and world.call("building_record", id).get("type") == type_id
				and world.call("building_state_of", id) == "blueprint", "mouse actually placed " + type_id):
			return
		sites[type_id] = id
		await _key(KEY_B)
	for type_id in [STORE, WORKSHOP]:
		var id: String = sites[type_id]
		if not _check(await _wait(func(): return world.call("is_building_complete", id), 140),
				"autonomous natural timber builds " + type_id):
			return

	var storage: String = sites[STORE]
	var workshop: String = sites[WORKSHOP]
	if not _check(await _wait(func(): return int(colony.call("storage_total", storage, LOG)) > 0, 100),
			"autonomous hauling stocks the real new warehouse"):
		return
	var door: Vector2i = colony.call("building_interact_tile", workshop)
	var origin: Vector2i = colony.call("building_origin", workshop)
	world.call("select_colonist", 0)
	if not _check(bool(world.call("command_selected_move", Memory.tile_center_world(door))), "ordinary move to workshop"):
		return
	if not _check(await _wait(func(): return scout.call("world_tile") == door, 40), "workshop reached normally"):
		return
	var pause: Rect2 = hud.call("time_control_button_rect", "pause")
	if not _check(pause.has_area(), "player pause control exists"):
		return
	if not world.call("is_simulation_paused"):
		await _click(pause.get_center())
	var batch_size := 4 if build_storehouse or prove_iron_source else 1
	var action := "production_%d" % batch_size
	var order_row := -1
	for camera_shift: Vector2 in [Vector2.ZERO, Vector2(-112, 64), Vector2(112, 64), Vector2(0, -96)]:
		world.call("debug_move_camera", Memory.tile_center_world(origin) + camera_shift)
		for _i in 4:
			await process_frame
		for cell: Vector2i in BuildingTypes.footprint_cells(WORKSHOP, origin):
			var point := _point(cell)
			var hit: Dictionary = world.call("world_hit_at_screen", point)
			if not root.get_visible_rect().has_point(point) or hit.get("kind") != "building" or hit.get("id") != workshop:
				continue
			await _click(point, MOUSE_BUTTON_RIGHT)
			var actions: Array = hud.call("context_menu_actions")
			for i in actions.size():
				if actions[i].get("id") == action:
					order_row = i
					break
			if order_row >= 0:
				break
			if hud.call("context_menu_open"):
				await _key(KEY_ESCAPE)
		if order_row >= 0:
			break
	if not _check(order_row >= 0, "real workshop menu offers %d plank(s)" % batch_size):
		return
	var row: Rect2 = hud.call("context_menu_row_rect", order_row)
	if not _check(row.has_area(), "finite batch row is visible"):
		return
	await _click(row.get_center())
	if not _check(bool(colony.call("production_enabled", workshop)) \
			and int(colony.call("production_remaining", workshop)) == batch_size, "actual finite %d-plank order" % batch_size):
		return
	if world.call("is_simulation_paused"):
		await _click(pause.get_center())
	if not _check(not bool(world.call("is_simulation_paused")), "simulation resumed through HUD"):
		return
	if pending_order:
		if not _check(await _wait(func(): return int(colony.call("cargo_total", LOG)) > 0 and int(colony.call("production_remaining", workshop)) == 1, 70),
				"worker takes timber before the finite order completes"):
			return
		world.call("set_simulation_paused", true)
		if not _check(int(colony.call("storage_total_all", PLANK)) == 0, "no finished plank at checkpoint"):
			return
	else:
		if not _check(await _wait(func(): return int(colony.call("storage_total", storage, PLANK)) == batch_size, 150),
				"workers actually produce and haul %d plank(s) into the warehouse" % batch_size):
			return
		if not world.call("is_simulation_paused"):
			await _click(pause.get_center())
		if not _check(_closed_with_one_plank(colony, workshop, storage, batch_size), "%d plank(s) and finite batch closed" % batch_size):
			return
	if prove_iron_source:
		if prove_reinforced:
			reinforced_workshop = workshop
		await _prove_iron_source(world, colony, hud, scout, storage)
		return
	var storehouse := ""
	if build_storehouse:
		storehouse = await _build_storehouse(world, colony, hud, scout, storage, workshop)
		if storehouse.is_empty():
			return
	var save_path := WorldSave.new("colony_1").save_path()
	var prior := FileAccess.get_sha256(save_path) if FileAccess.file_exists(save_path) else ""
	await _key(KEY_F5)
	if not _check(await _wait(func(): return FileAccess.file_exists(save_path) \
			and not FileAccess.get_sha256(save_path).is_empty() and FileAccess.get_sha256(save_path) != prior, 20),
			"normal player save writes the current slot"):
		return
	var file := FileAccess.open(WITNESS, FileAccess.WRITE)
	if _check(file != null, "write independent test witness"):
		var saved_witness := {"pid": OS.get_process_id(), "slot": "colony_1",
			"workshop": workshop, "storage": storage, "save_sha": FileAccess.get_sha256(save_path),
			"logs": int(colony.call("storage_total", storage, LOG)), "cargo_logs": int(colony.call("cargo_total", LOG)), "pending_order": pending_order}
		if build_storehouse:
			saved_witness["build_storehouse"] = true
			saved_witness["storehouse_id"] = storehouse
		if not fog_mode.is_empty():
			saved_witness["fog_mode"] = fog_mode
		file.store_string(JSON.stringify(saved_witness))
		file.close()


func _prove_iron_source(world: Node, colony: Object, hud: Node, scout: Node, storage: String) -> void:
	const IRON := "ore.iron"
	for id in world.call("colonist_ids"):
		world.call("set_work_priority", id, "mining", 0)
		world.call("set_work_priority", id, "hauling", 0)
	var pause: Rect2 = hud.call("time_control_button_rect", "pause")
	if world.call("is_simulation_paused"):
		await _click(pause.get_center())
	world.call("select_colonist", 0)
	if prove_iron_supply:
		await _prove_iron_supply(world, colony, hud, scout, storage)
		return
	var fog: Object = world.get("fog")
	var mined_by_tile: Dictionary = {}
	var mined_total := 0
	var start: Vector2i = scout.call("world_tile")
	for waypoint: Vector2i in [start, Vector2i(-3, 3), Vector2i(-6, 7), Vector2i(-7, 10),
			Vector2i(3, 4), Vector2i(6, 7)]:
		if waypoint != scout.call("world_tile"):
			if not bool(world.call("command_selected_move", Memory.tile_center_world(waypoint))):
				continue
			if not await _wait(func() -> bool: return scout.call("world_tile") == waypoint, 10):
				continue
		var targets: Array[Vector2i] = []
		for key in fog.state.visible_keys():
			var tile := Memory.tile_from_key(key)
			var info: Dictionary = world.call("surface_ore_info", tile)
			if int(info.get("ore_id", 0)) == Ore.ORE_IRON and int(info.get("remaining", 0)) > 0:
				targets.append(tile)
		targets.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.x < b.x or (a.x == b.x and a.y < b.y))
		for tile in targets:
			var before: Dictionary = world.call("surface_ore_info", tile)
			var ground_before := int(world.call("ground_item_count", tile, IRON))
			if ground_before < 0 or not bool(world.call("command_selected_mine", tile)):
				continue
			if prove_iron_depot:
				if not _check(await _wait(func() -> bool:
					var live: Dictionary = world.call("surface_ore_info", tile)
					return not live.is_empty() and int(live.get("remaining", -1)) == 0, 55),
						"one natural order mines the entire visible vein", str(tile)):
					return
				var extracted := int(world.call("ground_item_count", tile, IRON)) - ground_before
				if not _check(extracted > 0 and extracted == int(before.get("remaining", 0)),
						"depleted vein leaves exactly its iron on the ground", str(tile)):
					return
				mined_by_tile[tile] = int(mined_by_tile.get(tile, 0)) + extracted
				mined_total += extracted
				# The depot costs timber only; a full real vein is enough to prove its
				# delivery. Finding enough ore for the smelter is a separate gate.
				await _prove_iron_depot(world, colony, hud, scout, storage, mined_by_tile, mined_total)
				return
			if not _check(await _wait(func() -> bool: return int(world.call("ground_item_count", tile, IRON)) > ground_before, 25),
					"ordinary mining produces physical iron at a visible natural ore cell", "tile=%s initial=%s" % [tile, before]):
				return
			var ore_after: Dictionary = world.call("surface_ore_info", tile)
			var mined := int(world.call("ground_item_count", tile, IRON)) - ground_before
			_check(not ore_after.is_empty() and int(before.get("remaining", 0)) - int(ore_after.get("remaining", -1)) == mined,
					"ore overlay decreases by the quantity physically deposited")
			_check(int(colony.call("storage_total", storage, PLANK)) == 4, "four naturally produced planks remain available")
			return
	_check(false, "bounded scouting could not reach the requested natural iron", "mined=%d" % mined_total)


func _prove_iron_supply(world: Node, colony: Object, hud: Node, scout: Node, storage: String) -> void:
	const IRON := "ore.iron"
	var fog: Object = world.get("fog")
	var start: Vector2i = scout.call("world_tile")
	var deadline := Time.get_ticks_msec() + 180_000
	var tried_moves := {}
	var tried_veins := {}
	var mined_by_tile := {}
	var mined_total := 0
	var arrived := 0
	var rejected_moves := 0
	var rejected_veins := 0
	var timed_out := 0
	var fallback_moves := 0

	while Time.get_ticks_msec() + 1000 <= deadline:
		var here: Vector2i = scout.call("world_tile")
		var targets: Array[Vector2i] = []
		var frontier: Array[Vector2i] = []
		var sight_edge: Array[Vector2i] = []
		# Test navigation has no terrain or ore oracle: only read live visible cells.
		for key in fog.state.visible_keys():
			var tile := Memory.tile_from_key(key)
			if not fog.state.is_visible(tile) or (tile - start).length_squared() > 4096:
				continue
			var ore: Dictionary = world.call("surface_ore_info", tile)
			if not tried_veins.has(tile) and int(ore.get("ore_id", 0)) == Ore.ORE_IRON \
					and int(ore.get("remaining", 0)) > 0:
				targets.append(tile)
			if tile == here or tried_moves.has(tile) or not bool(world.call("is_tile_walkable", tile)):
				continue
			var borders_lost_sight := false
			for d: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				if not fog.state.is_visible(tile + d):
					borders_lost_sight = true
				if not fog.state.is_explored(tile + d):
					frontier.append(tile)
					break
			if borders_lost_sight:
				sight_edge.append(tile)
		var nearer := func(a: Vector2i, b: Vector2i) -> bool:
			var da := (a - here).length_squared()
			var db := (b - here).length_squared()
			return da < db if da != db else (a.y < b.y or (a.y == b.y and a.x < b.x))
		targets.sort_custom(nearer)
		frontier.sort_custom(nearer)

		if not targets.is_empty() and tried_veins.size() < 8:
			var tile := targets[0]
			tried_veins[tile] = true
			if not fog.state.is_visible(tile):
				continue
			var before: Dictionary = world.call("surface_ore_info", tile)
			var pile := int(world.call("ground_item_count", tile, IRON))
			if pile < 0 or not bool(world.call("command_selected_mine", tile)):
				rejected_veins += 1
				continue
			var mine_budget := mini(55, int((deadline - Time.get_ticks_msec()) / 1000.0))
			if not _check(mine_budget > 0, "time remains to mine accepted natural vein", str(tile)):
				return
			if not _check(await _wait(func() -> bool:
				if not fog.state.is_visible(tile):
					return false
				var live: Dictionary = world.call("surface_ore_info", tile)
				return int(live.get("remaining", -1)) == 0, mine_budget),
					"accepted natural iron order exhausts the vein", str(tile)):
				return
			var extracted := int(world.call("ground_item_count", tile, IRON)) - pile
			if not _check(extracted > 0 and extracted == int(before.get("remaining", 0)),
					"vein reduction equals physical ore deposited", str(tile)):
				return
			mined_by_tile[tile] = extracted
			mined_total += extracted
			if mined_total >= 8:
				await _prove_iron_depot(world, colony, hud, scout, storage, mined_by_tile, mined_total)
				return
			continue

		if tried_moves.size() >= 16:
			break
		# Woodworking has already explored the starting neighborhood. Move to a
		# currently visible edge to refresh sight before looking for new frontier.
		if frontier.is_empty():
			if sight_edge.is_empty():
				break
			sight_edge.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
				var da := (a - start).length_squared()
				var db := (b - start).length_squared()
				return da > db if da != db else nearer.call(a, b))
			frontier = sight_edge
			fallback_moves += 1
		var waypoint := frontier[0]
		tried_moves[waypoint] = true
		if not bool(world.call("command_selected_move", Memory.tile_center_world(waypoint))):
			rejected_moves += 1
			continue
		var move_budget := mini(12, int((deadline - Time.get_ticks_msec()) / 1000.0))
		if move_budget <= 0:
			break
		if await _wait(func() -> bool: return scout.call("world_tile") == waypoint, move_budget):
			arrived += 1
			await process_frame
		else:
			timed_out += 1

	_check(false, "bounded visible exploration supplies eight natural iron",
			"mined=%d arrivals=%d rejected_moves=%d move_timeouts=%d veins_tried=%d rejected_veins=%d fallback_moves=%d"
			% [mined_total, arrived, rejected_moves, timed_out, tried_veins.size(), rejected_veins, fallback_moves])


func _prove_iron_depot(world: Node, colony: Object, hud: Node, scout: Node, storage: String,
		mined_by_tile: Dictionary, mined_total: int) -> void:
	const DEPOT := "mineral_depot"
	const IRON := "ore.iron"
	var pause: Rect2 = hud.call("time_control_button_rect", "pause")
	if not world.call("is_simulation_paused"):
		await _click(pause.get_center())
	var ground_total := 0
	for tile: Vector2i in mined_by_tile:
		var on_tile := int(world.call("ground_item_count", tile, IRON))
		if not _check(on_tile == int(mined_by_tile[tile]), "mined ore is still physically on its source tile", str(tile)):
			return
		ground_total += on_tile
	if not _check(bool(world.call("is_simulation_paused")) and ground_total == mined_total
			and int(colony.call("storage_total_all", IRON)) == 0 and int(colony.call("cargo_total", IRON)) == 0,
			"no ore was hauled before the source snapshot"):
		return
	await _key(KEY_B)
	var row := await ArchitectInput.find_row(world, DEPOT, _key)
	if not _check(row >= 0, "normal Architect offers the mineral depot"):
		return
	await ArchitectInput.choose(world, row, _key)
	var origin := _pick_origin(colony, DEPOT, scout.call("world_tile"), mined_by_tile)
	if not _check(origin != Vector2i(32767, 32767)
			and bool(world.call("blueprint_preview_at", origin).get("valid", false)), "legal depot footprint avoids ore source piles"):
		return
	await _center(world, origin)
	await _click(_point(origin))
	var site := str(world.call("architect_status").get("last_placed_id", ""))
	if not _check(not site.is_empty() and world.call("building_record", site).get("type") == DEPOT
			and world.call("building_state_of", site) == "blueprint"
			and int(colony.call("missing_materials", site).get(LOG, 0)) == 6, "real depot blueprint owes six logs"):
		return
	await _key(KEY_B)
	for id in world.call("colonist_ids"):
		world.call("set_work_priority", id, "hauling", 1)
		world.call("set_work_priority", id, "construction", 1)
		world.call("set_work_priority", id, "production", 0)
	await _click(pause.get_center())
	if not _check(await _wait(func() -> bool: return world.call("is_building_complete", site), 100),
			"same depot is built from real logs"):
		return
	if not _check(await _wait(func() -> bool: return int(colony.call("storage_total", site, IRON)) == mined_total, 110),
			"all mined iron reaches the actual depot", "mined=%d" % mined_total):
		return
	for tile: Vector2i in mined_by_tile:
		if not _check(int(world.call("ground_item_count", tile, IRON)) == 0,
				"source pile was transferred, not duplicated", str(tile)):
			return
	if not _check(int(colony.call("cargo_total", IRON)) == 0 and int(colony.call("storage_total_all", IRON)) == mined_total
			and int(colony.call("storage_total", storage, PLANK)) == 4,
			"iron conserved; four planks remain in the original warehouse"):
		return
	if prove_iron_smelter:
		await _prove_iron_smelter(world, colony, hud, scout, storage, site, mined_total)


func _prove_iron_smelter(world: Node, colony: Object, hud: Node, scout: Node, storage: String,
		depot: String, mined_total: int) -> void:
	const SMELTER := "iron_smelter"
	const IRON := "ore.iron"
	const INGOT := "metal.iron"
	var pause: Rect2 = hud.call("time_control_button_rect", "pause")
	if not world.call("is_simulation_paused"):
		await _click(pause.get_center())
	if not _check(bool(world.call("is_simulation_paused")) and mined_total >= 8
			and int(colony.call("storage_total", depot, IRON)) == mined_total
			and int(colony.call("storage_total_all", INGOT)) == 0
			and int(colony.call("cargo_total", INGOT)) == 0, "real stocked ore and no starting ingots"):
		return
	await _key(KEY_B)
	var build_row := await ArchitectInput.find_row(world, SMELTER, _key)
	if not _check(build_row >= 0, "normal Architect offers the iron smelter"):
		return
	await ArchitectInput.choose(world, build_row, _key)
	var origin := Vector2i(32767, 32767)
	var center: Vector2i = scout.call("world_tile")
	var fog: Object = world.get("fog")
	for radius in range(1, 7):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := center + Vector2i(x, y)
				if not BuildingTypes.footprint_cells(SMELTER, tile).all(
						func(cell: Vector2i) -> bool: return fog.state.is_visible(cell)):
					continue
				var door := tile + Vector2i.DOWN
				if not fog.state.is_visible(door) or not bool(world.call("is_tile_walkable", door)):
					continue
				if bool(world.call("blueprint_preview_at", tile).get("valid", false)):
					origin = tile
					break
			if origin != Vector2i(32767, 32767):
				break
		if origin != Vector2i(32767, 32767):
			break
	if not _check(origin != Vector2i(32767, 32767), "visible legal smelter footprint"):
		return
	await _center(world, origin)
	await _click(_point(origin))
	var smelter := str(world.call("architect_status").get("last_placed_id", ""))
	if not _check(not smelter.is_empty() and world.call("building_record", smelter).get("type") == SMELTER
			and world.call("building_state_of", smelter) == "blueprint"
			and colony.call("missing_materials", smelter) == {LOG: 8, IRON: 4},
			"real smelter blueprint owes eight logs and four ore"):
		return
	await _key(KEY_B)
	await _click(pause.get_center())
	if not _check(await _wait(func() -> bool: return bool(world.call("is_building_complete", smelter)), 100),
			"residents build the same smelter from real supplies"):
		return
	if not _check(str(colony.call("production_recipe_of", smelter)) == "iron_ingot"
			and int(colony.call("storage_total", depot, IRON)) == mined_total - 4
			and int(colony.call("cargo_total", IRON)) == 0, "completed furnace consumes exactly four ore"):
		return
	for id in world.call("colonist_ids"):
		world.call("set_work_priority", id, "production", 1)
	for output_count in range(1, 3):
		if not world.call("is_simulation_paused"):
			await _click(pause.get_center())
		var opened := await _order_single_iron(world, colony, hud, smelter, origin)
		if not _check(opened, "the smelter menu starts one real finite iron order", str(output_count)):
			return
		await _click(pause.get_center())
		if not _check(await _wait(func() -> bool:
			return int(colony.call("storage_total", depot, INGOT)) == output_count \
				and not bool(colony.call("production_enabled", smelter)), 110),
				"each order closes and its iron ingot reaches the actual depot", str(output_count)):
			return
		if not _check(int(colony.call("storage_total", depot, IRON)) == mined_total - 4 - 2 * output_count
				and int(colony.call("storage_total_all", INGOT)) == output_count
				and int(colony.call("cargo_total", IRON)) == 0 and int(colony.call("cargo_total", INGOT)) == 0,
				"each closed order consumes exactly two ore with no extra stored or carried output", str(output_count)):
			return
	if not _check(int(colony.call("storage_total", storage, PLANK)) == 4, "smelting leaves the original four boards in stock"):
		return
	if prove_reinforced:
		await _build_reinforced(world, colony, hud, storage, depot, smelter, mined_total - 8)


func _build_reinforced(world: Node, colony: Object, hud: Node, storage: String,
		depot: String, smelter: String, ore_left: int) -> void:
	const TYPE := "reinforced_storehouse"
	const INGOT := "metal.iron"
	var pause: Rect2 = hud.call("time_control_button_rect", "pause")
	if not world.call("is_simulation_paused"):
		await _click(pause.get_center())
	if not _check(bool(world.call("is_simulation_paused")), "pause before planning the reinforced storehouse"):
		return
	for id in world.call("colonist_ids"):
		world.call("set_work_priority", id, "production", 0)
	await _key(KEY_B)
	var row := await ArchitectInput.find_row(world, TYPE, _key)
	if not _check(row >= 0, "Architect offers reinforced storehouse"):
		return
	await ArchitectInput.choose(world, row, _key)
	var center: Vector2i = colony.call("building_origin", smelter)
	var fog: Object = world.get("fog")
	var candidates: Array[Vector2i] = []
	for key in fog.state.visible_keys():
		var tile := Memory.tile_from_key(key)
		if (tile - center).length_squared() <= 100:
			candidates.append(tile)
	candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := (a - center).length_squared()
		var db := (b - center).length_squared()
		return da < db if da != db else (a.y < b.y or (a.y == b.y and a.x < b.x)))
	var origin := Vector2i(32767, 32767)
	for tile in candidates:
		if BuildingTypes.footprint_cells(TYPE, tile).all(
				func(cell: Vector2i) -> bool: return fog.state.is_visible(cell)) \
				and fog.state.is_visible(tile + Vector2i.DOWN) \
				and bool(world.call("is_tile_walkable", tile + Vector2i.DOWN)) \
				and bool(world.call("blueprint_preview_at", tile).get("valid", false)):
			origin = tile
			break
	if not _check(origin != Vector2i(32767, 32767), "visible legal reinforced footprint"):
		return
	await _center(world, origin)
	await _click(_point(origin))
	var site := str(world.call("architect_status").get("last_placed_id", ""))
	if not _check(not site.is_empty() and world.call("building_record", site).get("type") == TYPE
			and world.call("building_state_of", site) == "blueprint"
			and colony.call("missing_materials", site) == {PLANK: 4, INGOT: 2}
			and int(colony.call("storage_total", storage, PLANK)) == 4
			and int(colony.call("storage_total", depot, INGOT)) == 2,
			"real blueprint owes four original boards and two original ingots without debiting placement"):
		return
	await _key(KEY_B)
	await _click(pause.get_center())
	if not _check(await _wait(func() -> bool: return bool(world.call("is_building_complete", site)), 120),
			"same reinforced storehouse really completes"):
		return
	if not world.call("is_simulation_paused"):
		await _click(pause.get_center())
	var witness := {"pid": OS.get_process_id(), "slot": "colony_1", "reinforced": true,
			"site": site, "depot": depot, "smelter": smelter, "storage": storage,
			"workshop": reinforced_workshop, "ore_left": ore_left}
	if not _check(_reinforced_ledger(world, witness), "paid 4 boards and 2 ingots, capacity 360, conserved ore and closed orders"):
		return
	var save_path := WorldSave.new("colony_1").save_path()
	var prior := FileAccess.get_sha256(save_path) if FileAccess.file_exists(save_path) else ""
	await _key(KEY_F5)
	if not _check(await _wait(func() -> bool:
		return FileAccess.file_exists(save_path) \
			and not FileAccess.get_sha256(save_path).is_empty() \
			and FileAccess.get_sha256(save_path) != prior, 20), "F5 writes the reinforced checkpoint"):
		return
	witness["save_sha"] = FileAccess.get_sha256(save_path)
	var file := FileAccess.open(WITNESS, FileAccess.WRITE)
	if _check(file != null, "write separate-process reinforced witness"):
		file.store_string(JSON.stringify(witness))
		file.close()


func _reinforced_ledger(world: Node, witness: Dictionary) -> bool:
	var colony: Object = world.call("colony_object")
	var site := str(witness.get("site", ""))
	var ore_left := int(witness.get("ore_left", -1))
	if site.is_empty() or ore_left < 0 or world.call("building_record", site).get("type") != "reinforced_storehouse" \
			or not world.call("is_building_complete", site) or int(colony.call("storage_capacity", site)) != 360 \
			or colony.call("delivered_of", site) != {PLANK: 4, "metal.iron": 2}:
		return false
	var expected := {"depot": "mineral_depot", "smelter": "iron_smelter", "storage": STORE, "workshop": WORKSHOP}
	for role in expected:
		var id := str(witness.get(role, ""))
		if id.is_empty() or world.call("building_record", id).get("type") != expected[role] \
				or not world.call("is_building_complete", id):
			return false
		if role in ["smelter", "workshop"] and (bool(colony.call("production_enabled", id))
				or int(colony.call("production_remaining", id)) != 0):
			return false
	return int(colony.call("storage_total", str(witness.depot), "ore.iron")) == ore_left \
		and int(colony.call("storage_total_all", "ore.iron")) == ore_left \
		and int(colony.call("cargo_total", "ore.iron")) == 0 \
		and int(colony.call("storage_total_all", PLANK)) == 0 and int(colony.call("cargo_total", PLANK)) == 0 \
		and int(colony.call("storage_total_all", "metal.iron")) == 0 and int(colony.call("cargo_total", "metal.iron")) == 0


func _verify_reinforced(world: Node, witness: Dictionary) -> void:
	if not _check(_reinforced_ledger(world, witness), "Continue restores same completed site, bill, ore balance and closed orders"):
		return
	var save_path := WorldSave.new("colony_1").save_path()
	_check(FileAccess.get_sha256(save_path) == str(witness.get("save_sha", "")), "Continue preserves original save bytes")
	world.call("set_simulation_paused", false)
	var until := float(world.call("simulation_time")) + 12.0
	if not _check(await _wait(func() -> bool: return float(world.call("simulation_time")) >= until, 40),
			"resumed simulation advances past one iron order duration"):
		return
	_check(_reinforced_ledger(world, witness), "subsequent simulation does not repeat settlement or material delivery")


func _order_single_iron(world: Node, colony: Object, hud: Node, smelter: String, origin: Vector2i) -> bool:
	for shift: Vector2 in [Vector2.ZERO, Vector2(-112, 64), Vector2(112, 64), Vector2(0, -96)]:
		world.call("debug_move_camera", Memory.tile_center_world(origin) + shift)
		for _i in 4:
			await process_frame
		for cell: Vector2i in BuildingTypes.footprint_cells("iron_smelter", origin):
			var point := _point(cell)
			if not root.get_visible_rect().has_point(point):
				continue
			var hit: Dictionary = world.call("world_hit_at_screen", point)
			if hit.get("kind") != "building" or hit.get("id") != smelter:
				continue
			await _click(point, MOUSE_BUTTON_RIGHT)
			var actions: Array = hud.call("context_menu_actions")
			for i in actions.size():
				if actions[i].get("id") != "production_1":
					continue
				var row: Rect2 = hud.call("context_menu_row_rect", i)
				if not row.has_area():
					continue
				await _click(row.get_center())
				return bool(colony.call("production_enabled", smelter)) \
					and int(colony.call("production_remaining", smelter)) == 1
			if hud.call("context_menu_open"):
				await _key(KEY_ESCAPE)
	return false


func _build_storehouse(world: Node, colony: Object, hud: Node, scout: Node, storage: String, workshop: String) -> String:
	if not _check(int(colony.call("cargo_total", PLANK)) == 0, "no plank remains in cargo at the four-stock checkpoint"):
		return ""
	for id in world.call("colonist_ids"):
		world.call("set_work_priority", id, "production", 0)
	await _key(KEY_B)
	var row := await ArchitectInput.find_row(world, LARGE_STORE, _key)
	if not _check(row >= 0, "normal Architect offers unlocked large wood storehouse"):
		return ""
	await ArchitectInput.choose(world, row, _key)
	var origin := _pick_origin(colony, LARGE_STORE, scout.call("world_tile"))
	if not _check(origin != Vector2i(32767, 32767), "natural legal site for large wood storehouse"):
		return ""
	await _center(world, origin)
	await _click(_point(origin))
	var site := str(world.call("architect_status").get("last_placed_id", ""))
	if not _check(not site.is_empty() and world.call("building_record", site).get("type") == LARGE_STORE
			and world.call("building_state_of", site) == "blueprint"
			and int(colony.call("missing_materials", site).get(PLANK, 0)) == 4
			and int(colony.call("storage_total", storage, PLANK)) == 4, "new normal blueprint owes four, still physically stocked"):
		return ""
	await _key(KEY_B)
	var before_paid: int = int(colony.call("delivered_of", site).get(PLANK, 0))
	var pause: Rect2 = hud.call("time_control_button_rect", "pause")
	if world.call("is_simulation_paused"):
		await _click(pause.get_center())
	if not _check(await _wait(func() -> bool:
		var stocked := int(colony.call("storage_total", storage, PLANK))
		var carried := int(colony.call("cargo_total", PLANK))
		return stocked < 4 and carried > 0 and stocked + carried + int(colony.call("delivered_of", site).get(PLANK, 0)) == 4,
		90), "first physical transfer from original warehouse to construction",
		"stock=%d cargo=%d paid-before=%d" % [colony.call("storage_total", storage, PLANK), colony.call("cargo_total", PLANK), before_paid]):
		return ""
	if not _check(await _wait(func() -> bool: return world.call("is_building_complete", site), 100), "same large storehouse actually completes",
		"state=%s paid=%s" % [world.call("building_state_of", site), colony.call("delivered_of", site)]):
		return ""
	if not world.call("is_simulation_paused"):
		await _click(pause.get_center())
	if not _check(_completed_storehouse(world, colony, site, storage, workshop),
			"completed same ID, bill paid exactly four, original storage/cargo empty, order closed"):
		return ""
	return site


func _completed_storehouse(world: Node, colony: Object, site: String, storage: String, workshop: String) -> bool:
	return not site.is_empty() and world.call("building_record", site).get("type") == LARGE_STORE \
		and world.call("is_building_complete", site) and int(colony.call("storage_capacity", site)) == 200 \
		and int(colony.call("delivered_of", site).get(PLANK, 0)) == 4 \
		and int(colony.call("storage_total", storage, PLANK)) == 0 \
		and int(colony.call("storage_total_all", PLANK)) == 0 and int(colony.call("cargo_total", PLANK)) == 0 \
		and int(colony.call("production_remaining", workshop)) == 0 \
		and not bool(colony.call("production_enabled", workshop))


func _verify(world: Node, witness: Dictionary) -> void:
	var colony: Object = world.call("colony_object")
	var save_path := WorldSave.new("colony_1").save_path()
	var workshop := str(witness.get("workshop", ""))
	var storage := str(witness.get("storage", ""))
	_check(not workshop.is_empty() and not storage.is_empty() \
		and world.call("building_record", workshop).get("type") == WORKSHOP \
		and world.call("building_record", storage).get("type") == STORE
		and world.call("is_building_complete", workshop) and world.call("is_building_complete", storage),
		"same finished buildings by identity")
	if build_storehouse:
		_check(_completed_storehouse(world, colony, str(witness.get("storehouse_id", "")), storage, workshop),
			"same completed large storehouse ID and four-plank bill, with no duplicated stock or cargo")
	else:
		_check(_closed_with_one_plank(colony, workshop, storage), "same stored plank and completed finite order")
	_check(int(colony.call("storage_total", storage, LOG)) == int(witness.get("logs", -1)),
		"same warehouse raw-log stock")
	_check(FileAccess.file_exists(save_path) and FileAccess.get_sha256(save_path) == str(witness.get("save_sha", "")),
		"fresh Continue left original save bytes intact")


func _verify_pending(world: Node, witness: Dictionary) -> void:
	var colony: Object = world.call("colony_object")
	var save_path := WorldSave.new("colony_1").save_path()
	var workshop := str(witness.get("workshop", ""))
	var storage := str(witness.get("storage", ""))
	_check(not workshop.is_empty() and not storage.is_empty() \
		and world.call("building_record", workshop).get("type") == WORKSHOP \
		and world.call("building_record", storage).get("type") == STORE
		and world.call("is_building_complete", workshop) and world.call("is_building_complete", storage),
		"same finished buildings by identity")
	_check(int(colony.call("cargo_total", LOG)) == int(witness.get("cargo_logs", -1)), "same quantity of carried timber")
	_check(colony.call("production_enabled", workshop) and int(colony.call("production_remaining", workshop)) == 1,
		"same active finite order awaiting completion")
	_check(int(colony.call("storage_total", storage, LOG)) == int(witness.get("logs", -1)),
		"same warehouse raw-log stock")
	_check(FileAccess.file_exists(save_path) and FileAccess.get_sha256(save_path) == str(witness.get("save_sha", "")),
		"fresh Continue left original save bytes intact")
	world.call("set_simulation_paused", false)
	if not _check(await _wait(func(): return _closed_with_one_plank(colony, workshop, storage), 150),
			"resumed production creates one plank and closes the original order"):
		return
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		await process_frame
	_check(_closed_with_one_plank(colony, workshop, storage), "later dispatch did not duplicate the batch")


func _closed_with_one_plank(colony: Object, workshop: String, storage: String, count := 1) -> bool:
	return int(colony.call("storage_total", storage, PLANK)) == count \
		and int(colony.call("storage_total_all", PLANK)) == count \
		and not bool(colony.call("production_enabled", workshop)) \
		and int(colony.call("production_remaining", workshop)) == 0


func _click_new_colony_button(name: String) -> bool:
	var button := current_scene.find_child(name, true, false) as BaseButton
	if not _check(button != null and button.is_visible_in_tree(), "formal menu button " + name):
		return false
	await _click(button.get_global_rect().get_center())
	return true

func _pick_origin(colony: Object, type_id: String, center: Vector2i, excluded: Dictionary = {}) -> Vector2i:
	for radius in range(2, 11):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius:
					continue
				var tile := center + Vector2i(x, y)
				if not excluded.is_empty() and BuildingTypes.footprint_cells(type_id, tile).any(
						func(cell: Vector2i) -> bool: return excluded.has(cell)):
					continue
				if bool(colony.call("can_place", type_id, tile).get("ok", false)):
					return tile
	return Vector2i(32767, 32767)

func _visible_timber(world: Node) -> Dictionary:
	var fog: Object = world.get("fog")
	var trees := 0
	var logs := 0
	for key in fog.state.visible_keys():
		var tile := Memory.tile_from_key(key)
		var tree: Dictionary = world.call("tree_info", tile)
		if tree.get("mature", false) and not tree.get("corrupted", true):
			trees += 1
		logs += maxi(0, int(world.call("ground_item_count", tile, "wood.log")))
	return {"trees": trees, "logs": logs}

func _point(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * Memory.tile_center_world(tile)

func _center(world: Node, tile: Vector2i) -> void:
	# Camera only; workers traverse normally.
	world.call("debug_move_camera", Memory.tile_center_world(tile))
	for _n in 4:
		await process_frame

func _click(point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion, true)
	await process_frame
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = button
		event.pressed = pressed
		if pressed:
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		root.push_input(event, true)
		await process_frame

func _key(code: int) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		Input.parse_input_event(event)
		await process_frame

func _wait(predicate: Callable, seconds: int) -> bool:
	var deadline := Time.get_ticks_msec() + seconds * 1000
	var report := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		if predicate.call():
			return true
		var now := Time.get_ticks_msec()
		if now >= report and current_scene != null and current_scene.has_method("work_report"):
			print("[UF_FRESH_PLANK_PROGRESS] sim=", current_scene.call("simulation_time"),
				" speed=", current_scene.call("player_simulation_speed"), " frame=", Engine.get_process_frames(),
				" work=", current_scene.call("work_report"))
			report = now + 15000
		await process_frame
	return false

func _check(ok: bool, label: String, detail: String = "") -> bool:
	checks += 1
	if ok:
		print("[UF_FRESH_PLANK_PASS] ", label, " ", detail)
	else:
		failures += 1
		printerr("[UF_FRESH_PLANK_FAILED] ", label, " ", detail)
	return ok

func _finish() -> void:
	var phase := "iron-smelter" if prove_iron_smelter else ("iron-supply" if prove_iron_supply else ("iron-depot" if prove_iron_depot else ("iron-source" if prove_iron_source else ("verify" if reading else "prepare"))))
	if prove_reinforced:
		phase = "reinforced-verify" if reading else "reinforced-prepare"
	print("UF_FRESH_PLANK phase=", phase, " passed=", checks - failures,
		" total=", checks, " failed=", failures)
	quit(0 if failures == 0 and checks > 0 else 1)
