extends SceneTree

## Controlled logistics test for a profile with one workshop, or two connected
## workshops in recipe order. Run in the isolated profile from check-mods.ps1.
## Facilities are placed as completed. For matching crops, select a real mature
## plant to harvest. Non-crop recipes start with a single injected ground stack.
## The ColonyWorld scheduler must fetch, work and haul every stack.
const Launch := preload("res://scripts/rules/world_launch.gd")
const Active := preload("res://scripts/rules/active_content.gd")
const Work := preload("res://scripts/world/work_settings.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Text := preload("res://scripts/ui/player_text.gd")

var checks := 0
var colony: Object
var worker: String
var sites := [Vector2i(8, 6), Vector2i(12, 6), Vector2i(10, 6),
	Vector2i(6, 8), Vector2i(4, 6), Vector2i(10, 10), Vector2i(6, 4), Vector2i(12, 10)]


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, label: String) -> bool:
	checks += 1
	if not condition:
		printerr("[MOD_FAILED] ", label)
	return condition


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		root.size = Vector2i(900, 600)
	if not "--creator-production" in OS.get_cmdline_user_args() or not FileAccess.file_exists("user://profile.json"):
		printerr("[MOD_FAILED] Use the isolated creator profile")
		quit(2)
		return
	var profile: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://profile.json"))
	if not (profile is Dictionary and Launch.stage_new(root, profile).ok) \
			or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		printerr("[MOD_FAILED] Could not stage a new colony")
		quit(1)
		return
	await scene_changed
	var success := await _produce()
	for i in 60:
		await process_frame
	if success:
		print("[MOD_PASS] production checks=%d" % checks)
	quit(0 if success else 1)


func _produce() -> bool:
	if not _check(not current_scene.call("load_failed") and Active.recipes.size() in [1, 2],
			"Expected a world with one or two additional workshops"):
		return false
	colony = current_scene.call("colony_object")
	current_scene.call("set_player_simulation_speed", 3.0)
	var workers: Array = current_scene.call("colonist_ids")
	worker = workers[0]
	for index in workers.size():
		current_scene.call("set_colonist_work_period", index, 0.12)
		for job in Work.KNOWN_JOBS:
			current_scene.call("set_work_priority", workers[index], job, 0)
	for i in 36:
		await process_frame
	var stores := {}
	var benches := {}
	for row in Active.recipes:
		if not await _menu_choice(row):
			return false
		benches[row.id] = _place(row.id)
		if not _check(benches[row.id] != "", "Could not place " + row.id):
			return false
		for item in [Recipes.input_item(row.id), Recipes.output_item(row.id)]:
			for depot in ["wood_storage", "wood_food_bin", "mineral_depot"]:
				if item in Buildings.storage_accepted_items(depot):
					if not stores.has(depot):
						stores[depot] = _place(depot)
					if not _check(stores[depot] != "", "Could not place " + depot):
						return false
					break
	var initial: String = Active.recipes[0].id
	var material := Recipes.input_item(initial)
	var quantity := Recipes.input_count(initial)
	current_scene.call("set_work_priority", worker, Work.JOB_HAULING, 1)
	if not await _supply(material, quantity):
		return false
	for row in Active.recipes:
		if not await _cycle(row.id, benches[row.id]):
			return false
	var stock: Array = colony.storage_report_as_array()
	var slot: String = current_scene.call("session_slot")
	if not _check(current_scene.call("save_slot", slot) and current_scene.call("load_slot", slot).ok,
			"Could not save and reload production"):
		return false
	colony = current_scene.call("colony_object")
	for id in benches:
		if not _check(colony.production_recipe_of(benches[id]) == id
				and not colony.production_enabled(benches[id]), "Stopped order after reload " + id):
			return false
	return _check(colony.storage_report_as_array() == stock, "Exact stock after reload")


func _supply(material: String, quantity: int) -> bool:
	var species := []
	for plant in Active.plants:
		if Items.harvest_item_id(int(plant.id)) == material:
			species.append(int(plant.id))
	if species.is_empty():
		var seeded: Dictionary = current_scene.call("debug_add_ground_items", Vector2i(8, 7), material, quantity)
		print("[MOD_INPUT] seeded ", quantity, " ", material)
		return _check(seeded.ok and await _stocked(material, quantity), "Initial input not stored")
	for y in range(-4, 10):
		for x in range(-4, 14):
			var tile := Vector2i(x, y)
			var crop: Dictionary = current_scene.call("_forage_info", tile, true)
			if not crop.get("mature", false) or crop.species not in species or crop.biomass < quantity \
					or not current_scene.call("is_tile_walkable", tile):
				continue
			if not _check(current_scene.call("mark_berry_rect", tile, tile, false) == 1, "Crop designation"):
				return false
			current_scene.call("set_work_priority", worker, Work.JOB_FORAGING, 1)
			for i in 500:
				await process_frame
				var count: int = colony.storage_total_all(material)
				if count >= quantity:
					print("[MOD_HARVEST] ", crop.name, " at ", tile, " stored ", count, " ", material)
					current_scene.call("mark_berry_rect", tile, tile, true)
					current_scene.call("set_work_priority", worker, Work.JOB_FORAGING, 0)
					return true
			return _check(false, "Crop not harvested and stored at " + str(tile))
	return _check(false, "Need a visible mature crop with sufficient biomass for " + material)


func _place(id: String) -> String:
	while not sites.is_empty():
		var result: Dictionary = current_scene.call("place_building", id, sites.pop_front())
		if result.ok:
			return result.id
	return ""


func _menu_choice(row: Dictionary) -> bool:
	var hud := current_scene.get_node("HUD")
	if hud.call("guide_visible"):
		hud.call("dismiss_guide")
	current_scene.call("set_architect_category", "function")
	hud.call("_refresh")
	var scroll: ScrollContainer = hud.get("_architect_scroll")
	var rows: Array = current_scene.call("architect_status").rows
	var index := -1
	for control in hud.get("_architect_choices").get_children():
		if not control is Button:
			continue
		index += 1
		if rows[index].type_id != row.id or not control.text.contains(row.name):
			continue
		for i in 3:
			await process_frame
		scroll.ensure_control_visible(control)
		await process_frame
		print("[MOD_MENU] ", row.id, " scroll=", scroll.get_global_rect(), " row=", control.get_global_rect(),
			" visible=", control.is_visible_in_tree(), " viewport=", root.get_visible_rect())
		if not _check(control.is_visible_in_tree() and scroll.get_global_rect().encloses(control.get_global_rect()),
				"Workshop row must fit the scroll area " + row.id):
			return false
		control.pressed.emit()
		var selected: String = current_scene.call("architect_status").type_id
		current_scene.call("consume_architect_escape")
		current_scene.call("consume_architect_escape")
		return _check(selected == row.id, "Wrong workshop selected " + row.id)
	return _check(false, "Workshop missing from actual HUD " + row.id)


func _stocked(item: String, expected: int) -> bool:
	for i in 1200:
		await process_frame
		if colony.storage_total_all(item) == expected:
			return true
	return false


func _cycle(id: String, bench: String) -> bool:
	var source := Recipes.input_item(id)
	var product := Recipes.output_item(id)
	var need := Recipes.input_count(id)
	var made := Recipes.output_count(id)
	var before: int = colony.storage_total_all(source)
	var expected: int = colony.storage_total_all(product) + made
	if not _check(before >= need, "Chain must supply the next input " + source):
		return false
	var payload: Dictionary = current_scene.call("context_actions_for_target", {
		"kind": "building", "tile": colony.building_origin(bench), "visible": true, "building_id": bench})
	var label := "%d × %s" % [made, Text.item_name(product)]
	if not _check(payload.actions.any(func(action): return action.id == "production_1" and action.label == label),
			"Incorrect context action for " + id):
		return false
	current_scene.call("set_work_priority", worker, Work.JOB_PRODUCTION, 1)
	if not _check(current_scene.call("command_set_production", bench, true, 1).ok, "Order rejected " + id):
		return false
	if not _check(await _stocked(product, expected), "No output in storage " + id + str(current_scene.call("production_report"))):
		return false
	print("[MOD_CYCLE] ", id, " consumed ", need, " ", source, " stored ", made, " ", product)
	return _check(colony.storage_total_all(source) == before - need and colony.cargo_total(source) == 0
		and not colony.production_enabled(bench), "Consumption and finite order " + id)
