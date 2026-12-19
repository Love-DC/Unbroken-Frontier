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
			or not FileAccess.file_exists(PACK) \
			or DirAccess.dir_exists_absolute(actual.path_join("saves")):
		quit(2)
		return
	await native_phase()
	print("[RESULT] ",n-f,"/",n)
	quit(0 if f==0 else 1)

func native_phase() -> void:
	ck(change_scene_to_file(MENU)==OK,"main menu opens")
	await frames(12)
	await click(find_control("ModsButton"))
	var row := find_control("Mod_garden--field_grazer") as CheckBox
	if not ck(row!=null and not row.button_pressed,"installed new sample is off by default"):return
	await click(find_control("Apply"))
	await click(find_control("ColoniesButton"))
	await click(find_control("CreateColony"))
	for i in 480:
		await process_frame
		if is_instance_valid(current_scene) and current_scene.has_method("session_slot"):break
	if not ck(current_scene.has_method("session_slot") and not current_scene.call("load_failed"),"actual new built-in colony"):return
	ck(not Types.is_valid(2) and Active.fauna.is_empty(),"sample is not bound without consent")
	var stream:=current_scene.get_node("ChunkStreamer")
	var view:Node=current_scene.get("_fauna_view")
	var actual := {}
	for i in 720:
		await process_frame
		for key in stream.call("active_chunk_keys"):
			var chunk: Object=stream.call("get_active_chunk",Memory.tile_from_key(key))
			for animal in chunk.fauna_animals: actual[str(animal.id)]=int(animal.species)
		if not actual.is_empty(): break
	ck(not actual.is_empty() and actual.values().all(func(x):return x==1) and view.tile_set.get_source(0).texture.get_width()==128,"only native wildlife and stock atlas are active")
	if not ck(current_scene.call("player_save").get("ok",false),"normal save"):return
	var saved:=Saves.new("colony_1").load_world()
	ck(saved.ok and not saved.official_mod_rules.enabled.has(MOD) and not saved.official_mod_rules.digests.has(MOD),"native world pins no community sample")
