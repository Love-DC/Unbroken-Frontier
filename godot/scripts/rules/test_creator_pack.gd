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
const Recipes := preload("res://scripts/world/recipe_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const SLOT := "colony_1"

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
	button.pressed.emit()
	return true


func _run() -> void:
	var reload := "--creator-reload" in OS.get_cmdline_user_args()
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
		if not _button("ModsButton"):
			return
		for id: String in plan.enabled:
			var key := id.replace(".", "_" if id == "uf.fog_of_war" else "--")
			var row := current_scene.find_child("Mod_" + key, true, false) as CheckBox
			if not _check(is_instance_valid(row) and not row.disabled, "manager row " + id):
				return
			row.button_pressed = plan.enabled[id]
		if DisplayServer.get_name() != "headless":
			for frame in 4:
				await process_frame
			await RenderingServer.frame_post_draw
			_check(root.get_texture().get_image().save_png("user://manager.png") == OK, "capture manager")
		if not _button("Apply"):
			return
		await process_frame
	if not _button("ColoniesButton") or not _button("Load_" + SLOT if reload else "CreateColony"):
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
