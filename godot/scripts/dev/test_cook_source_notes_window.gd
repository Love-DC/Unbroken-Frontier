extends "res://scripts/dev/test_named_cabinet_window.gd"

const Text := preload("res://scripts/ui/player_text.gd")


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("COOK_SOURCE_NOTE %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_COOK_SOURCE_NOTE passed=%d total=%d" % [passed, total])
	quit(0 if passed == total and total == 3 else 1)


func exact_window() -> bool:
	return Guard.exact_native_window("uf-cook-source-note")


func rendered_note(expected: String) -> bool:
	var list: Control = hud.get("_context_rows")
	if list == null:
		return false
	for child: Node in list.get_children():
		if child is Label and child.is_visible_in_tree() and child.text == expected:
			return true
	return false


func dismiss_recipe_menu() -> bool:
	for held in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ESCAPE
		event.physical_keycode = KEY_ESCAPE
		event.pressed = held
		root.push_input(event, true)
		await process_frame
	return not bool(hud.call("context_menu_open"))


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {"garden.tableleaf": true, MOD: true}).ok \
			or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		finish()
		return
	await scene_changed
	game = current_scene
	hud = game.get_node("HUD")
	await frames(100)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var bid := str(ids[1])
	var b: Node2D = game.call("_colonist_by_id", bid)
	var here: Vector2i = b.call("world_tile")
	var colony: Object = game.call("colony_object")
	for resident: String in ids:
		var worker: Node2D = game.call("_colonist_by_id", resident)
		game.call("_release_auto", worker)
		worker.call("stop")
	var pantry := nearest_building(colony, Buildings.TYPE_WOOD_FOOD_BIN, here, Vector2i.LEFT)
	var other := nearest_building(colony, Buildings.TYPE_WOOD_FOOD_BIN, here, Vector2i.UP)
	var stove := nearest_building(colony, Buildings.TYPE_WOOD_COOKSTOVE, here, Vector2i.RIGHT)
	if pantry.is_empty() or other.is_empty() or stove.is_empty():
		finish()
		return
	var sid := str(pantry.id)
	var oid := str(other.id)
	var oven := str(stove.id)
	var key := "produce:" + oven
	var scheduler: Object = game.get("scheduler")
	var selected: bool = await choose_actor(b, bid)
	var rows: Array = await open_site(stove.tile)
	var row := row_index(rows, "alternate_recipe:" + MOD)
	if not selected or row < 0:
		finish()
		return
	await click_row(row)
	var qty := Recipes.input_count(MOD)
	var ingredient := Text.item_name(CROP)
	var absent := tr("The resident needs %d × %s. Carry the full batch or supply one visible store.") % [qty, ingredient]
	var multiple := tr("Several visible stores can supply %d × %s. Have the resident carry the full batch.") % [qty, ingredient]
	rows = await open_site(stove.tile)
	if not ck(qty > 0 and not ingredient.is_empty() and row_index(rows, "selected_alternate_meal") < 0 \
			and rendered_note(absent) and str(colony.call("production_recipe_of", oven)) == MOD \
			and int(colony.call("production_remaining", oven)) == 1 and str(scheduler.call("owner_of", key)).is_empty(),
			"real stove menu names the registered food and amount when the player cannot name an empty-handed cook"):
		finish()
		return
	if not await dismiss_recipe_menu():
		finish()
		return
	if int(colony.call("add_storage", sid, CROP, qty).get("accepted", 0)) != qty \
			or int(colony.call("add_storage", oid, CROP, qty).get("accepted", 0)) != qty:
		finish()
		return
	rows = await open_site(stove.tile)
	if not ck(row_index(rows, "selected_alternate_meal") < 0 and rendered_note(multiple) and not rendered_note(absent) \
			and str(scheduler.call("owner_of", key)).is_empty() and int(colony.call("production_remaining", oven)) == 1,
			"two eligible visible stores yield a different cause and do not silently choose a source"):
		finish()
		return
	if not await dismiss_recipe_menu():
		finish()
		return
	if int(colony.call("remove_storage", oid, CROP, qty).get("removed", 0)) != qty:
		finish()
		return
	rows = await open_site(stove.tile)
	row = row_index(rows, "selected_alternate_meal")
	if row < 0 or rendered_note(absent) or rendered_note(multiple):
		finish()
		return
	await click_row(row)
	ck(str(scheduler.call("owner_of", key)) == bid and str(b.get("work_kind")) == "produce_fetch" \
		and int(colony.call("storage_total", sid, CROP)) == qty and int(colony.call("production_remaining", oven)) == 1 \
		and str(colony.call("production_recipe_of", oven)) == MOD,
		"the real named action returns with one viable source; the same existing order is not restarted")
	finish()
