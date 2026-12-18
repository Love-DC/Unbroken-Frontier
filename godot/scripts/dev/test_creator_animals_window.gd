extends SceneTree
const MOD := "garden.field_grazer"
const PACK := "user://mods/garden.field_grazer.json"
const WITNESS := "user://animal-pack-witness.json"
const Mods := preload("res://scripts/rules/official_mods.gd")
const Active := preload("res://scripts/rules/active_content.gd")
const Types := preload("res://scripts/world/fauna_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const Saves := preload("res://scripts/world/world_save.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")
const Fauna := preload("res://scripts/world/fauna_ecology.gd")
var f := 0
var n := 0

func _initialize() -> void:
	run.call_deferred()

func ck(v: bool, why: String) -> bool:
	n += 1
	f += 0 if v else 1
	print("[CHECK] ", v, " ", why)
	return v

func find_control(id: String) -> Control:
	return current_scene.find_child(id,true,false) as Control

func frames(count: int) -> void:
	for i in count: await process_frame

func click(c: Control) -> bool:
	if not c or not c.is_visible_in_tree():
		return ck(false,"control unavailable")
	var at := c.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	root.push_input(motion,true)
	await process_frame
	for state in [true,false]:
		var e := InputEventMouseButton.new()
		e.position = at
		e.global_position = at
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = state
		if state: e.button_mask = MOUSE_BUTTON_MASK_LEFT
		root.push_input(e,true)
		await process_frame
	await frames(5)
	return true

func run() -> void:
	var data_root := OS.get_environment("XDG_DATA_HOME").simplify_path()
	var profile := OS.get_environment("UF_FAUNA_PUBLIC_PROFILE").simplify_path()
	var actual := ProjectSettings.globalize_path("user://").simplify_path()
	if OS.get_name() != "Linux" or not data_root.is_absolute_path() \
			or not data_root.get_file().begins_with("uf-creator-animals-") \
			or not actual.begins_with(data_root + "/") or actual != profile \
			or not FileAccess.file_exists(PACK):
		quit(2)
		return
	var args:=OS.get_cmdline_user_args()
	if "--create" in args:
		if FileAccess.file_exists(WITNESS) or DirAccess.dir_exists_absolute(actual.path_join("saves")):
			quit(2)
			return
		await play(false)
	elif "--reload" in args:
		await play(true)
	elif "--reject" in args:
		var slot := Saves.new("colony_1")
		var witness: Variant = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
		var actual_hash := FileAccess.get_sha256(slot.save_path())
		if not witness is Dictionary or actual_hash.is_empty() or witness.get("hash") != actual_hash:
			quit(2)
			return
		reject_phase()
	else:
		ck(false,"unknown fixture phase")
	print("[RESULT] ",n-f,"/",n)
	quit(0 if f==0 else 1)

func play(reload: bool) -> void:
	if DisplayServer.get_name()=="headless":
		ck(false,"player route requires X11")
		return
	var slot := Saves.new("colony_1")
	var witness: Dictionary = {}
	if reload:
		witness=JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
		ck(witness.pid!=OS.get_process_id() and not Types.is_valid(2),"independent process starts with built-in definitions only")
		var staged:=slot.load_world()
		ck(staged.ok and not Types.is_valid(2) and Active.fauna.is_empty(),"actual save probe validates target content and restores inactive registry")
	else:
		var vanilla:=Mods.resolve({})
		ck(vanilla.ok and not vanilla.enabled.has(MOD) and not vanilla.content.has("fauna")
			and vanilla.enabled.get("uf.fog_of_war",false) and not Types.is_valid(2),"normal built-in mods plan remains unchanged with installed unselected pack")
	if not ck(change_scene_to_file(MENU)==OK,"actual game main menu"):
		return
	await frames(12)
	if not reload:
		if not await click(find_control("ModsButton")):return
		var row:=find_control("Mod_garden--field_grazer") as CheckBox
		if not ck(row!=null and not row.button_pressed,"exact public manifest is opt-in in menu"):return
		if not await click(row) or not await click(find_control("Apply")):return
	if not await click(find_control("ColoniesButton")) or not await click(find_control("Load_colony_1" if reload else "CreateColony")):return
	for i in 480:
		await process_frame
		if is_instance_valid(current_scene) and current_scene.has_method("session_slot"):break
	if not ck(current_scene.has_method("session_slot") and not current_scene.call("load_failed"),"normal colony session adopted"):return
	if not ck(Active.fauna.size()==1 and Types.is_valid(2) and Types.name_for(2)=="Field grazer","only JSON + actual world bind activates new species"):return
	var stream:=current_scene.get_node("ChunkStreamer")
	var view:Node=current_scene.get("_fauna_view")
	if not ck(is_instance_valid(view),"real fauna scene layer available"):return
	var fog:=current_scene.get("fog") as Object
	var natural:Dictionary={}
	var registered:Dictionary={}
	var tile:=Vector2i(-99999,-99999)
	var candidates := []
	var visible_native := []
	var routed := false
	for i in (240 if "--before" in OS.get_cmdline_user_args() else 720):
		await process_frame
		candidates.clear()
		visible_native.clear()
		for key in stream.call("active_chunk_keys"):
			var chunk: Object=stream.call("get_active_chunk",Memory.tile_from_key(key))
			for animal in chunk.fauna_animals:
				if animal.species==1:
					natural=animal
					var native_tile:=Vector2i(animal.pos[0],animal.pos[1])
					if fog.state.is_visible(native_tile):
						visible_native.append({"tile":native_tile,"atlas":view.call("rendered_fauna_atlas",native_tile),"id":animal.id})
				if animal.species != 2 or (reload and animal.id!=witness.id2): continue
				var at:=Vector2i(animal.pos[0],animal.pos[1])
				candidates.append({"tile":at,"visible":fog.state.is_visible(at),"atlas":view.call("rendered_fauna_atlas",at),"id":animal.id})
				if fog.state.is_visible(at) and int(view.call("rendered_fauna_atlas",at))>=8:
					registered=animal
					tile=at
		if not natural.is_empty() and not registered.is_empty():break
		if not routed and i>=150 and not candidates.is_empty():
			var start: Vector2i = current_scene.get_node("Colonists").get_child(0).call("world_tile")
			candidates.sort_custom(func(a,b):return a.tile.distance_squared_to(start)<b.tile.distance_squared_to(start))
			var nearest:Dictionary=candidates[0]
			print("[NEAREST] ",start," ",nearest," [NATIVE_VISIBLE] ",visible_native)
			if not nearest.visible:
				current_scene.call("select_colonist",0)
				routed=current_scene.call("command_selected_move",Memory.tile_center_world(nearest.tile))
			else:
				routed=true
	print("[NATIVE_VISIBLE] ", visible_native)
	print("[SPECIES2_CANDIDATES] ",candidates," [ATLAS_WIDTH] ",view.tile_set.get_source(0).texture.get_width())
	if not ck(not natural.is_empty() and not registered.is_empty()
			and Fauna.parse_id(registered.id).species==2 and Fauna.parse_id(natural.id).species==1,
			"naturally generated native and custom animals; species 2 visibly rendered by game layer"):return
	print("[VISIBLE] ",registered.id," at ",tile," atlas ",view.call("rendered_fauna_atlas",tile))
	await RenderingServer.frame_post_draw
	ck(root.get_texture().get_image().save_png("user://package-"+("reload" if reload else "create")+".png")==OK,"actual window capture")
	if reload:
		ck(FileAccess.get_sha256(slot.save_path())==witness.hash,"Continue did not rewrite original saved world")
		return
	if not ck(current_scene.call("player_save").get("ok",false),"formal save from real session"):return
	var disk:=slot.load_world()
	if not ck(disk.ok and disk.version==5 and disk.official_mod_rules.versions[MOD]==1
		and disk.official_mod_rules.digests[MOD]==JSON.stringify(JSON.parse_string(FileAccess.get_file_as_string(PACK)),"",true,true).sha256_text(),
		"real v5 file pins the exported pack version and exact content digest"):return
	ck(write(WITNESS,JSON.stringify({"id2":registered.id,"hash":FileAccess.get_sha256(slot.save_path()),"pid":OS.get_process_id()})),
		"save witness captures exact custom id")

func write(path:String,value:String)->bool:
	var f:=FileAccess.open(path,FileAccess.WRITE)
	if not f:return false
	f.store_string(value)
	f.close()
	return true

func reject_phase()->void:
	var slot:=Saves.new("colony_1")
	var witness:Dictionary=JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
	var original:=FileAccess.get_file_as_string(PACK)
	var full:=ProjectSettings.globalize_path(PACK)
	if not ck(DirAccess.rename_absolute(full,full+".disabled")==OK,"move isolated sample out of catalogue"):return
	var missing:=slot.load_world()
	ck(DirAccess.rename_absolute(full+".disabled",full)==OK,"restored original pack")
	ck(not missing.ok and MOD in missing.error and "v1" in missing.error and not Types.is_valid(2),"actual WorldSave refuses missing pinned sample without publishing fauna")
	var newer:Dictionary=JSON.parse_string(original)
	newer.version=2
	ck(write(PACK,JSON.stringify(newer)),"temporary v2 manifest installed")
	var wrong:=slot.load_world()
	ck(not wrong.ok and "Version mismatch" in wrong.error and not Types.is_valid(2),"actual WorldSave refuses wrong version")
	newer.version=1
	newer.animals[0].appearance="coat.ochre"
	ck(write(PACK,JSON.stringify(newer)),"temporary v1 content drift installed")
	var changed:=slot.load_world()
	ck(not changed.ok and "Content changed" in changed.error and not Types.is_valid(2),"actual WorldSave refuses same-version content drift")
	newer.animals[0]["script"]="res://untrusted.gd"
	ck(write(PACK,JSON.stringify(newer)),"temporary negative script request installed")
	var executable:=Mods.resolve({MOD:true})
	ck(not executable.ok and "field" in executable.error,"declaration cannot execute authored scripts")
	ck(write(PACK,original),"byte-identical original package restored")
	var saved:=slot.load_world()
	ck(saved.ok and not Types.is_valid(2) and FileAccess.get_sha256(slot.save_path())==witness.hash,"original package restores readability; probes changed neither active fauna nor save bytes")
