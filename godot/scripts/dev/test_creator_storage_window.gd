extends "res://scripts/rules/test_creator_pack.gd"

## Opt-in normal opening for one data-only storage variant, not a production fixture.

const CRATE := "garden.log_crate"

func _run() -> void:
	var isolate := OS.get_environment("XDG_DATA_HOME").simplify_path()
	var actual := ProjectSettings.globalize_path("user://").simplify_path()
	if OS.get_name() != "Linux" or not isolate.is_absolute_path() \
			or not isolate.get_file().begins_with("uf-creator-storage-") \
			or not actual.begins_with(isolate + "/") \
			or OS.get_environment("UF_CREATOR_FLOW_PROFILE").simplify_path() != actual:
		quit(2)
		return
	await super._run()


func _window_production(_stream: Node) -> bool:
	var world := current_scene
	var colony: Object = world.call("colony_object")
	var hud: Node = world.get_node("HUD")
	if not _check(colony != null and Active.buildings.size() == 1, "manifest registered one storage building"):
		return false
	if not _check(Buildings.footprint(CRATE) == Vector2i(1,1)
			and Buildings.interact_tile(CRATE,Vector2i.ZERO) == Vector2i(0,1)
			and Buildings.build_materials(CRATE) == {"wood.log":4}
			and Buildings.storage_capacity(CRATE) == 80 and not Buildings.is_production_type(CRATE)
			and Buildings.storage_accepted_items(CRATE) == ["wood.log"]
			and Buildings.storage_accepted_items("wood_storage").has("wood.log")
			and Buildings.storage_accepted_items("wood_storage").has("wood.plank"),
			"variant inherits footprint, approach, cost and capacity; original wood storage still accepts planks"):
		return false
	var art: Node = world.get("_building_view")
	if not _check(art != null and art.call("texture_path_for",CRATE) == art.call("texture_path_for","wood_storage"),
			"variant draws using existing wood crate art"):
		return false
	if hud.call("guide_visible"):
		hud.call("dismiss_guide")
	world.call("set_player_simulation_speed",3.0)
	for id in world.call("colonist_ids"):
		for job in ["chopping", "hauling", "construction", "production"]:
			world.call("set_work_priority", id, job, 3 if job == "chopping" else 1)
	if not await _scout(world):
		return false

	var crate := await _stock_blueprint(world,colony,CRATE)
	if crate.is_empty():
		return false
	var stock_id: String = crate.id
	if not _check(await _wait_for(func():return world.call("is_building_complete",stock_id) and colony.call("storage_total",stock_id,"wood.log")>=4,180),
			"natural logs constructed crate and real surplus was hauled into its own ledger"):
		return false
	_check(not world.call("is_tile_walkable",crate.origin)
			and world.call("is_tile_walkable",Buildings.interact_tile(CRATE,crate.origin)),
			"normal finished building collision and south approach hold")
	await _capture("log-crate-stock")
	var workshop := await _stock_blueprint(world,colony,"wood_workshop")
	var old := await _stock_blueprint(world,colony,"wood_storage")
	if workshop.is_empty() or old.is_empty():
		return false
	var maker: String = workshop.id
	var old_id: String = old.id
	if not _check(await _wait_for(func():return world.call("is_building_complete",maker) and world.call("is_building_complete",old_id) and colony.call("storage_total_all","wood.log")>=2,220),
			"built native workshop and storage from the same natural opening"):
		return false
	var actor: Node = world.get_node("Colonists").get_child(0)
	var area: Vector2i = workshop.origin
	var door := Buildings.interact_tile("wood_workshop",area)
	await _center(world,area)
	world.call("select_colonist",0)
	if actor.call("world_tile") != door:
		if not _check(world.call("command_selected_move",Memory.tile_center_world(door)), "reachable stock workshop"):
			return false
		if not _check(await _wait_for(func():return actor.call("world_tile")==door,45),"player approaches workshop"):
			return false
	var screen := _tile_point(area)
	if not _check(world.call("world_hit_at_screen",screen).get("id")==maker,"target built native workshop"):
		return false
	await _click(screen,MOUSE_BUTTON_RIGHT)
	var row := -1
	var rows: Array = hud.call("context_menu_actions")
	for i in rows.size():
		if rows[i].get("id")=="production_1":
			row=i
			break
	if not _check(row>=0,"real one-plank menu action"):
		return false
	await _click((hud.call("context_menu_row_rect",row) as Rect2).get_center())
	if not _check(await _wait_for(func():return colony.call("storage_total",old_id,"wood.plank")>=1 and not colony.call("production_enabled",maker) and colony.call("storage_total",stock_id,"wood.log")>=1,180),
			"actual crafted plank hauled to native storage, while actual logs remain in dedicated crate"):
		return false
	_check(colony.call("storage_total",stock_id,"wood.plank")==0, "same-scenario plank never entered dedicated crate")
	var witness:=FileAccess.open("user://creator-window-evidence.json",FileAccess.WRITE)
	if not _check(witness!=null,"write independent reload witness"):
		return false
	witness.store_string(JSON.stringify({"crate":stock_id,"native":old_id,"workshop":maker,
		"logs":colony.call("storage_total",stock_id,"wood.log"),
		"planks":colony.call("storage_total",old_id,"wood.plank"),"pid":OS.get_process_id()}))
	witness.close()
	await _capture("stock-routing")
	return true


func _stock_blueprint(world: Node, colony:Object, type_id:String) -> Dictionary:
	if not _check(not (world.call("building_ids") as Array).any(
			func(id):return world.call("building_record",id).get("type")==type_id), "no prebuilt "+type_id):
		return {}
	await _key(KEY_B)
	var row:=await ArchitectInput.find_row(world,type_id,_key)
	if not _check(row>=0,"real Architect menu row "+type_id):
		return {}
	await ArchitectInput.choose(world,row,_key)
	var center:Vector2i=world.get_node("Colonists").get_child(0).call("world_tile")
	for radius in range(2,13):
		for y in range(-radius,radius+1):
			for x in range(-radius,radius+1):
				if maxi(absi(x),absi(y))!=radius:
					continue
				var tile:=center+Vector2i(x,y)
				if not colony.call("can_place",type_id,tile).get("ok",false):
					continue
				await _center(world,tile)
				await _click(_tile_point(tile))
				var entry:Dictionary=world.call("architect_status")
				var id:=str(entry.get("last_placed_id",""))
				if not _check(id!="" and world.call("building_record",id).get("type")==type_id
						and world.call("building_state_of",id)=="blueprint","real blueprint "+type_id):
					return {}
				await _key(KEY_B)
				print("[BLUEPRINT] ",type_id," ",tile," ",id)
				return {"id":id,"origin":tile}
	_check(false,"legal placement unavailable "+type_id)
	return {}


func _window_verify_reload() -> bool:
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://creator-window-evidence.json"))
	if not _check(saved is Dictionary and saved.pid!=OS.get_process_id() and saved.logs>=1 and saved.planks>=1,"prior process real stock witness"):
		return false
	var colony:Object=current_scene.call("colony_object")
	for key in ["crate","native","workshop"]:
		var id:String=saved[key]
		var expected:String={"crate":CRATE,"native":"wood_storage","workshop":"wood_workshop"}[key]
		if not _check(current_scene.call("building_record",id).get("type")==expected
				and current_scene.call("is_building_complete",id),"cold Continue retains exact "+expected+" "+id):
			return false
	return _check(colony.call("storage_total",saved.crate,"wood.log")==int(saved.logs)
		and colony.call("storage_total",saved.crate,"wood.plank")==0
		and colony.call("storage_total",saved.native,"wood.plank")==int(saved.planks),
		"cold Continue preserves exact crate logs and native-only planks")



func _check(value: bool, label: String) -> bool:
	if label == "legacy isolation":
		# The inherited pre-corruption check only covered the fog toggle.
		# Verify both historical defaults and absence of any new crate pin.
		var legacy := Snapshots.from_world({"version":4})
		var legacy_content: Dictionary = legacy.get("content",{})
		var previous := Active.swap(legacy_content)
		var no_crate := not Buildings.is_placeable(CRATE)
		Active.swap(previous)
		value = legacy.ok and legacy.enabled == {"uf.fog_of_war":true,"uf.corruption":true} \
			and not legacy.versions.has(CRATE) and legacy.digests.is_empty() \
			and not legacy_content.has("buildings") and no_crate
	elif label == "preflight isolation":
		value = value and Buildings.is_placeable(CRATE) and Active.buildings.size() == 1
	elif label == "deactivate on exit":
		value = value and not Buildings.is_placeable(CRATE) and Active.buildings.is_empty()
	return super._check(value,label)
