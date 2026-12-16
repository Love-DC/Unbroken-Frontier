extends SceneTree

## Contract test for the creator kit. Run via tools/check-mods.ps1. Controlled
## button activation in the actual menu; no developer launch or pre-set world.
const Mods := preload("res://scripts/rules/official_mods.gd")
const Snapshots := preload("res://scripts/rules/official_mod_save.gd")
const Slots := preload("res://scripts/world/world_save.gd")
const Active := preload("res://scripts/rules/active_content.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")
const Plants := preload("res://scripts/world/plant_types.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const ArchitectInput := preload("res://scripts/dev/architect_input.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const SLOT := "colony_1"

var window_production := false
var checks := 0
var failures := 0


func _initialize() -> void:
	if DisplayServer.get_name() == "headless":
		root.size = Vector2i(1280, 720)
	_run.call_deferred()


func _check(value: bool, label: String) -> bool:
	checks += 1
	if not value:
		failures += 1
		printerr("[MOD_FAILED] ", label)
	return value


func _button(id: String) -> bool:
	var button := current_scene.find_child(id, true, false) as BaseButton
	if not _check(is_instance_valid(button) and button.is_visible_in_tree() and not button.disabled, id):
		return false
	if window_production:
		await _click(button.get_global_rect().get_center())
	else:
		button.pressed.emit()
	return true


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	window_production = "--creator-player-flow" in args
	if window_production:
		var profile_root := OS.get_environment("UF_CREATOR_FLOW_PROFILE").replace("\\", "/").simplify_path().trim_suffix("/")
		var actual_root := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path().trim_suffix("/")
		if DisplayServer.get_name() == "headless" or profile_root.is_empty() or profile_root != actual_root:
			printerr("[MOD_FAILED] Player flow requires a rendered window and an isolated runner profile")
			quit(2)
			return
	var reload := "--creator-reload" in args
	var phase := "reload" if reload else "create"
	if (not reload and not "--creator-create" in OS.get_cmdline_user_args()) \
			or not FileAccess.file_exists("user://profile.json") or Slots.new(SLOT).has_save_file() != reload:
		printerr("[MOD_FAILED] Run with a fresh test profile via tools/check-mods.ps1")
		quit(2)
		return
	var profile: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://profile.json"))
	if not _check(profile is Dictionary, "profile.json must contain an object"):
		quit(2)
		return
	var plan := Mods.resolve(profile)
	if not _check(plan.ok, plan.error):
		quit(1)
		return
	print("[MOD_PLAN] ", plan.order, " sight=", plan.visibility, " production=", plan.content.work_time_factor)
	await _play(plan, reload)
	if failures == 0 and checks > 0:
		print("[MOD_PASS] %s checks=%d" % [phase, checks])
	quit(0 if failures == 0 else 1)


func _play(plan: Dictionary, reload: bool) -> void:
	if not _check(change_scene_to_file(MENU) == OK, "load menu"):
		return
	for i in 6:
		await process_frame
	if not reload:
		if not await _button("ModsButton"):
			return
		for id: String in plan.enabled:
			var key := id.replace(".", "_" if id == "uf.fog_of_war" else "--")
			var row := current_scene.find_child("Mod_" + key, true, false) as CheckBox
			if not _check(is_instance_valid(row) and not row.disabled, "manager row " + id):
				return
			if window_production:
				if row.button_pressed != plan.enabled[id]:
					await _click(row.get_global_rect().get_center())
				if not _check(row.button_pressed == plan.enabled[id], "actual MOD checkbox " + id):
					return
			else:
				row.button_pressed = plan.enabled[id]
		if DisplayServer.get_name() != "headless":
			for frame in 4:
				await process_frame
			await RenderingServer.frame_post_draw
			_check(root.get_texture().get_image().save_png("user://manager.png") == OK, "capture manager")
		if not await _button("Apply"):
			return
		await process_frame
	if not await _button("ColoniesButton") or not await _button("Load_" + SLOT if reload else "CreateColony"):
		return
	for i in 480:
		await process_frame
		if is_instance_valid(current_scene) and current_scene.has_method("session_slot"):
			break
	if not _check(is_instance_valid(current_scene) and current_scene.has_method("session_slot")
			and current_scene.call("session_slot") == SLOT and not current_scene.call("load_failed"), "enter colony"):
		return
	var stream := current_scene.get_node("ChunkStreamer")
	for i in 240:
		await process_frame
		if (stream.call("active_chunk_keys") as Array).size() >= 9:
			break
	_check(not stream.call("active_chunk_keys").is_empty(), "generated terrain")
	var fog: Object = current_scene.get("fog")
	var rule: Dictionary = plan.visibility
	_check(fog.vision_radius == rule.get("radius", current_scene.get("vision_radius")), "bound sight radius")
	var actor: Node = current_scene.get_node("Colonists").get_child(0)
	var origin: Vector2i = actor.call("world_tile")
	if not rule.is_empty():
		# Compare the real union across all workers, not just an option value.
		fog.refresh_visible()
		var sight := {}
		var r: int = fog.vision_radius
		for worker in current_scene.get_node("Colonists").get_children():
			var center: Vector2i = worker.call("world_tile")
			for dx in range(-r, r + 1):
				for dy in range(-r, r + 1):
					if rule.shape == "diamond" and absi(dx) + absi(dy) > r:
						continue
					if rule.shape == "circle" and dx * dx + dy * dy > r * r:
						continue
					sight[Memory.key(center + Vector2i(dx, dy))] = true
		var actual: Array = fog.state.visible_keys()
		_check(actual.size() == sight.size() and sight.has_all(actual), "live visibility footprint")
		print("[MOD_VIEW] ", rule.shape, " visible=", actual.size())
	var far := origin + Vector2i(14, 14)
	if stream.call("has_active_chunk_at", far) and fog.vision_radius <= 10:
		_check(fog.state.is_visible(far) == rule.is_empty(), "resident sight at distance")
	for plant in plan.content.plants:
		var count := 0
		for key in stream.call("active_chunk_keys"):
			var chunk: Object = stream.call("get_active_chunk", Memory.tile_from_key(key))
			count += (chunk.plant_type as PackedByteArray).count(int(plant.id))
		print("[MOD_PLANT] ", plant.name, " generated=", count)
		_check(Plants.is_valid(int(plant.id)) and Plants.name_for(int(plant.id)) == plant.name.strip_edges(), "species registration")
	_check(is_equal_approx(Recipes.seconds_of("plank"), 4.0 * plan.content.work_time_factor), "work time modifier")
	for row in plan.content.recipes:
		print("[MOD_RECIPE] ", row.id, " ", Recipes.input_of(row.id), " -> ", Recipes.output_of(row.id))
		_check(Buildings.is_placeable(row.id) and Buildings.production_recipe(row.id) == row.id, "buildable " + row.id)
		# JSON counts are floats, whereas the production ledger exposes integers.
		_check(Recipes.input_count(row.id) == row.input.get(Recipes.input_item(row.id), -1)
			and Recipes.output_count(row.id) == row.output.get(Recipes.output_item(row.id), -1)
			and is_equal_approx(Recipes.seconds_of(row.id), row.seconds * plan.content.work_time_factor), "recipe " + row.id)
	if plan.content.recipes.size() > 32:
		if not _check_pages():
			return
	if window_production:
		if reload:
			if not _window_verify_reload():
				return
			await _capture("reload")
		elif not await _window_production(stream):
			return
	if not reload:
		if not _check(current_scene.call("player_save").get("ok", false), "save colony"):
			return
	var result := Slots.new(SLOT).load_world()
	var bound: Dictionary = result.get("official_mod_rules", {})
	_check(result.ok and bound.get("enabled") == plan.enabled and bound.get("digests") == plan.digests, "disk snapshot")
	if result.ok and not plan.digests.is_empty():
		var id: String = plan.digests.keys()[0]
		var snapshot: Dictionary = bound.payload.duplicate(true)
		var probe := {"version": Snapshots.MOD_WORLD_VERSION, Snapshots.FIELD: snapshot}
		snapshot.digests[id] = "modified"
		_check(not Snapshots.from_world(probe).ok, "reject changes within the same version")
		snapshot.digests[id] = plan.digests[id]
		snapshot.versions[id] += 1
		_check(not Snapshots.from_world(probe).ok, "reject incompatible version")
		snapshot.versions[id] -= 1
		snapshot.enabled["uninstalled.missing"] = true
		_check(not Snapshots.from_world(probe).ok, "reject missing module")
		_check(Snapshots.from_world({"version": 4}).enabled == {"uf.fog_of_war": true}, "legacy isolation")
	_check(Active.plants == plan.content.plants and Active.recipes == plan.content.recipes, "preflight isolation")
	_check(change_scene_to_file(MENU) == OK, "return to menu")
	for i in 4:
		await process_frame
	_check(Active.plants.is_empty() and Active.recipes.is_empty() and Active.work_time_factor == 1.0, "deactivate on exit")

# Opt-in, rendered acceptance. No completed buildings/resources are seeded.
func _check_pages() -> bool:
	var hud := current_scene.get_node("HUD")
	if hud.call("guide_visible"):
		hud.call("dismiss_guide")
	current_scene.call("set_architect_category", "function")
	hud.call("_refresh")
	var choices: Node = hud.get("_architect_choices")
	var status: Dictionary = current_scene.call("architect_status")
	var rows: Array = status.rows
	var seen := []
	while seen.size() < rows.size():
		var before := seen.size()
		for button in choices.get_children():
			if button.has_meta("building_id"):
				seen.append(button.get_meta("building_id"))
		if not _check(seen.size() > before and seen.size() - before <= 24, "bounded page"):
			return false
		var next := choices.get_node_or_null("Pages/Next") as Button
		if not _check(next != null and next.disabled == (seen.size() == rows.size()), "page boundary"):
			return false
		if not next.disabled:
			next.pressed.emit()
	if not _check(seen == rows.map(func(row): return row.type_id), "all workshops reachable in order"):
		return false
	var last: int = current_scene.call("architect_status").selected_index
	choices.get_node("Pages/Previous").pressed.emit()
	return _check(current_scene.call("architect_status").selected_index == last - 24, "previous page")


func _window_production(stream: Node) -> bool:
	var world := current_scene
	var colony: Object = world.call("colony_object")
	var hud: Node = world.get_node("HUD")
	if not _check(colony != null and Active.recipes.size() == 2, "Mistvale production world"):
		return false
	if hud.call("guide_visible"):
		hud.call("dismiss_guide")
	world.call("set_player_simulation_speed", 3.0)
	# The same settings action as the work panel; real jobs still schedule,
	# acquire material, walk and work at normal stock work periods.
	for id in world.call("colonist_ids"):
		for job in ["chopping", "hauling", "construction", "foraging", "production"]:
			world.call("set_work_priority", id, job, 3 if job == "chopping" else 1)
	var scout_first := int(world.get("fog").vision_radius) <= 4
	if scout_first and not await _scout(world):
		return false
	var benches := {}
	var origins := {}
	for type_id in ["wood_storage", "wood_food_bin", "mistvale.ripen", "mistvale.steam"]:
		if not _check(not (world.call("building_ids") as Array).any(
				func(id): return world.call("building_record", id).get("type") == type_id),
				"no prebuilt " + type_id):
			return false
		await _key(KEY_B)
		var index := await ArchitectInput.find_row(world, type_id, _key)
		if not _check(index >= 0, "visible architect row " + type_id):
			return false
		await ArchitectInput.choose(world, index, _key)
		var center: Vector2i = world.get_node("Colonists").get_child(0).call("world_tile")
		var origin := Vector2i(32767, 32767)
		for radius in range(2, 13):
			for y in range(-radius, radius + 1):
				for x in range(-radius, radius + 1):
					if maxi(absi(x), absi(y)) != radius:
						continue
					var tile := center + Vector2i(x, y)
					if colony.call("can_place", type_id, tile).get("ok", false):
						origin = tile
						break
				if origin.x != 32767:
					break
			if origin.x != 32767:
				break
		if not _check(origin.x != 32767, "legal site " + type_id):
			return false
		await _center(world, origin)
		await _click(_tile_point(origin))
		var entry: Dictionary = world.call("architect_status")
		var building_id := str(entry.get("last_placed_id", ""))
		if not _check(building_id != "" and world.call("building_record", building_id).get("type") == type_id
				and world.call("building_state_of", building_id) == "blueprint", "player blueprint " + type_id):
			return false
		origins[type_id] = origin
		benches[type_id] = building_id
		await _key(KEY_B)
		print("[MOD_BLUEPRINT] ", type_id, " ", origin)
	await _capture("sites")
	if not scout_first and not await _scout(world):
		return false
	for type_id in benches:
		var id: String = benches[type_id]
		if not _check(await _wait_for(func(): return world.call("is_building_complete", id), 180),
				"construction from naturally gathered resources " + type_id):
			return false
		await _center(world, origins[type_id])
		await _capture("built-" + type_id)
	var raw := "crop.lanternberry"
	# Select only naturally grown, visible harvestable tiles. Use the existing
	# designation control and actual jobs, not simulated basket additions.
	var actor: Node = world.get_node("Colonists").get_child(0)
	var total := 0.0
	var harvest_center: Vector2i = actor.call("world_tile")
	for delta in range(0, 15):
		var center := harvest_center
		for y in range(-delta, delta + 1):
			for x in range(-delta, delta + 1):
				if maxi(absi(x), absi(y)) != delta:
					continue
				var tile := center + Vector2i(x, y)
				if not stream.call("has_active_chunk_at", tile) or not world.call("is_tile_walkable", tile):
					continue
				var plant: Dictionary = world.call("_forage_info", tile, true)
				if not plant.get("mature", false) or Items.harvest_item_id(int(plant.get("species", 0))) != raw:
					continue
				if world.call("mark_berry_rect", tile, tile, false) == 1:
					total += float(plant.get("biomass", 0.0))
				if total >= 16.0:
					break
			if total >= 16.0:
				break
		if total >= 16.0:
			break
	if not _check(total >= 8.0 and await _wait_for(func(): return colony.call("storage_total_all", raw) >= 8, 180),
			"real crop harvested and hauled"):
		return false
	for recipe in ["mistvale.ripen", "mistvale.steam"]:
		var id: String = benches[recipe]
		var origin: Vector2i = origins[recipe]
		var item := Recipes.output_item(recipe)
		var goal: int = colony.call("storage_total_all", item) + Recipes.output_count(recipe)
		await _center(world, origin)
		# Camera movement does not grant sight. Workers may have left the
		# workshop while gathering. Return to its door before right-clicking.
		var can_target := func() -> bool:
			return world.call("world_hit_at_screen", _tile_point(origin)).get("id") == id
		if scout_first or not can_target.call():
			var door := Buildings.interact_tile(recipe, origin)
			world.call("select_colonist", 0)
			print("[MOD_RETURN] ", recipe, " ", door)
			if not _check(actor.call("world_tile") == door or world.call("command_selected_move", Memory.tile_center_world(door)),
					"walk back to " + recipe):
				return false
			var arrived := func() -> bool:
				return actor.call("world_tile") == door and can_target.call()
			if not _check(await _wait_for(arrived, 45), "visible workshop " + recipe):
				return false
		await _click(_tile_point(origin), MOUSE_BUTTON_RIGHT)
		var rows: Array = hud.call("context_menu_actions")
		var row := -1
		for i in rows.size():
			if rows[i].get("id") == "production_1":
				row = i
				break
		if not _check(row >= 0, "real recipe menu action " + recipe):
			return false
		await _click((hud.call("context_menu_row_rect", row) as Rect2).get_center())
		var finished := func() -> bool:
			return colony.call("storage_total_all", item) >= goal and not colony.call("production_enabled", id)
		if not _check(await _wait_for(finished, 180), "produced and stored " + item):
			return false
		await _capture("stock-" + recipe)
	var stock := {
		"buildings": benches,
		"meal_count": colony.call("storage_total_all", "food.meal"),
	}
	var witness := FileAccess.open("user://creator-window-evidence.json", FileAccess.WRITE)
	if not _check(witness != null, "write reload witness"):
		return false
	witness.store_string(JSON.stringify(stock))
	witness.close()
	return true


func _scout(world: Node) -> bool:
	# The default spawn has no mature trees inside a four-cell square.
	# Walk to the south-west grove via player movement orders.
	world.call("select_colonist", 0)
	for point in [Vector2i(-3, 3), Vector2i(-6, 7), Vector2i(-7, 10)]:
		var scout := world.get_node("Colonists").get_child(0)
		if not _check(world.call("command_selected_move", Memory.tile_center_world(point)),
				"walk to " + str(point)):
			return false
		if not _check(await _wait_for(func(): return scout.call("world_tile") == point, 25), "reach " + str(point)):
			return false
	await _capture("scout")
	return true


func _window_verify_reload() -> bool:
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://creator-window-evidence.json"))
	if not _check(saved is Dictionary and saved.get("meal_count", 0) >= 2, "prior process witness"):
		return false
	var colony: Object = current_scene.call("colony_object")
	for type_id in saved.buildings:
		var building_id: String = saved.buildings[type_id]
		if not _check(current_scene.call("building_record", building_id).get("type") == type_id
				and current_scene.call("is_building_complete", building_id), "retained building " + type_id):
			return false
	return _check(colony.call("storage_total_all", "food.meal") == int(saved.meal_count), "retained cooked stock")


func _tile_point(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * Memory.tile_center_world(tile)


func _center(world: Node, tile: Vector2i) -> void:
	# Position the viewing camera only; do not change colonists or world state.
	world.call("debug_move_camera", Memory.tile_center_world(tile))
	for frame in 4:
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


func _wait_for(predicate: Callable, seconds: int) -> bool:
	var deadline := Time.get_ticks_msec() + seconds * 1000
	var report := 0
	while Time.get_ticks_msec() < deadline:
		if predicate.call():
			return true
		if Time.get_ticks_msec() > report:
			for row in current_scene.call("work_report"):
				print("[MOD_WAIT] ", row.id, " ", row.state, " ", row.job, " ", row.target, " ", row.reason)
			report = Time.get_ticks_msec() + 15000
		await process_frame
	return false


func _capture(name: String) -> void:
	await RenderingServer.frame_post_draw
	_check(root.get_texture().get_image().save_png("user://creator-" + name + ".png") == OK, "capture " + name)
