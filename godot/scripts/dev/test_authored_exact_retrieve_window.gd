extends "res://scripts/dev/test_authored_cabinet_window.gd"

## Opt-in Windows probe on the same exact isolated profile/fixture used by that cabinet.
func finish() -> void:
	print("UF_AUTHORED_EXACT_RETRIEVE passed=%d total=%d" % [passed, total])
	quit(0 if passed == 3 and total == 3 else 1)


func prepare_two_material_fixture() -> bool:
	var manifest_path := "user://mods/garden.joinery.json"
	var f := FileAccess.open(manifest_path, FileAccess.READ)
	if f == null:
		return false
	var raw: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not raw is Dictionary or raw.get("id") != MOD or not raw.get("buildings") is Array \
			or raw.buildings.size() != 1 or raw.buildings[0].get("id") != CABINET \
			or raw.buildings[0].get("accepts") != [PEG]:
		return false
	raw.buildings[0].accepts = [PEG, KIT]
	f = FileAccess.open(manifest_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(raw))
	f.close()
	return true


func run() -> void:
	if not exact_window() or OS.get_cmdline_user_args() != PackedStringArray(["--authored-exact-retrieve"]) \
			or DirAccess.dir_exists_absolute("user://saves") or not prepare_two_material_fixture():
		quit(2)
		return
	if not Launch.stage_new(root, {MOD: true}).ok or change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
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
	var id := str(ids[0])
	var actor: Node2D = game.call("_colonist_by_id", id)
	var colony: Object = game.call("colony_object")
	var here: Vector2i = actor.call("world_tile")
	var cabinet := nearest_building(colony, CABINET, here, Vector2i.DOWN)
	if cabinet.is_empty() or not await choose_actor(actor, id):
		finish()
		return
	var box := str(cabinet.id)
	for item: String in [KIT, PEG]:
		if not bool(colony.call("add_storage", box, item, 1).get("ok", false)):
			finish()
			return
	var rows := await open_site(cabinet.tile)
	var primary := row_index(rows, "retrieve")
	var exact := row_index(rows, "retrieve_authored:" + PEG)
	if not ck(primary >= 0 and exact >= 0
			and str(rows[primary].label).contains("Joinery kit")
			and str(rows[exact].label).contains("Wood peg"), "one cabinet separately offers both stocked types"):
		finish()
		return
	if not bool(colony.call("remove_storage", box, PEG, 1).get("ok", false)):
		finish()
		return
	await click_row(exact)
	if not ck(int(colony.call("storage_total", box, KIT)) == 1
			and str(actor.get("work_kind")) != "retrieve", "removed alternate stock cannot silently retrieve the first type"):
		finish()
		return
	if not bool(colony.call("add_storage", box, PEG, 1).get("ok", false)):
		finish()
		return
	rows = await open_site(cabinet.tile)
	exact = row_index(rows, "retrieve_authored:" + PEG)
	if exact < 0:
		finish()
		return
	await click_row(exact)
	var orders: Dictionary = game.get("_retrieve_orders")
	if str(actor.get("work_kind")) != "retrieve" or not orders.has(id):
		finish()
		return
	var drop: Vector2i = orders[id].tile
	game.call("set_simulation_paused", false)
	var deadline := Time.get_ticks_msec() + 24000
	while int(game.call("ground_item_count", drop, PEG)) < 1 and Time.get_ticks_msec() < deadline:
		await process_frame
	game.call("set_simulation_paused", true)
	ck(int(game.call("ground_item_count", drop, PEG)) == 1
		and int(colony.call("storage_total", box, PEG)) == 0
		and int(colony.call("storage_total", box, KIT)) == 1,
		"selected resident retrieves exactly the chosen peg and places it on the ground")
	finish()
