extends SceneTree
const Active := preload("res://scripts/rules/active_content.gd")
const Mods := preload("res://scripts/rules/official_mods.gd")
const Builds := preload("res://scripts/world/building_types.gd")
const Menu := preload("res://scripts/world/architect_menu.gd")
const Save := preload("res://scripts/world/world_save.gd")
const PACK := "garden.log_crate"
const MANIFEST := "user://mods/garden.log_crate.json"
var failures:=0
var checks:=0

func ck(ok:bool,label:String)->void:
	checks+=1
	failures+=0 if ok else 1
	print("[CHECK] ",ok," ",label)

func put(path:String,a:Variant)->void:
	var file:=FileAccess.open(path,FileAccess.WRITE)
	file.store_string(JSON.stringify(a))
	file.close()

func row_found()->bool:
	return Menu.entries("function").any(func(row):return row.type_id==PACK)

func _initialize()->void:
	var isolate := OS.get_environment("XDG_DATA_HOME").simplify_path()
	var actual := ProjectSettings.globalize_path("user://").simplify_path()
	if OS.get_name() != "Linux" or not isolate.is_absolute_path() \
			or not isolate.get_file().begins_with("uf-creator-storage-") \
			or not actual.begins_with(isolate + "/") \
			or OS.get_environment("UF_STORAGE_REGRESSION").simplify_path() != isolate or not FileAccess.file_exists(MANIFEST):
		quit(2)
		return
	var args:=OS.get_cmdline_user_args()
	if "--missing" in args:
		missing_pack()
	else:
		schema_and_old_world()
	print("[RESULT] ",checks-failures,"/",checks)
	quit(0 if failures==0 else 1)

func schema_and_old_world()->void:
	var test:=Mods.resolve({PACK:true})
	ck(test.ok and not row_found(),"valid real disk manifest remains absent before adoption")
	var prior:=Active.swap(test.content)
	ck(row_found() and Builds.storage_accepted_items(PACK)==["wood.log"]
		and Builds.visual_template(PACK)=="wood_storage","Architect reindexes the bound storage template and view key")
	Active.swap(prior)
	ck(not row_found() and not Builds.is_placeable(PACK)
		and Builds.storage_accepted_items("wood_storage")==["wood.log","wood.plank"],
		"rollback invalidates menu cache and default wood storage stays unchanged")

	var original_text := FileAccess.get_file_as_string(MANIFEST)
	var original:Dictionary=JSON.parse_string(original_text)
	for patch in [{"template":"wood_storehouse"},{"footprint":[2,1]},{"storage_capacity":120},
		{"accepts":["ore.copper"]},{"accepts":["wood.log","wood.log"]},{"script":"res://forbidden.gd"}]:
		var altered:=original.duplicate(true)
		altered.buildings[0].merge(patch,true)
		put(MANIFEST,altered)
		var result:=Mods.resolve({PACK:true})
		ck(not result.ok,"invalid template/filter/override rejected "+str(patch.keys()))
	var dup:=original.duplicate(true)
	dup.recipes=[{"id":PACK,"name":"Duplicate","input":{"wood.log":1},"output":{"wood.plank":1},"seconds":4}]
	put(MANIFEST,dup)
	var collision:=Mods.resolve({PACK:true})
	ck(not collision.ok and "duplicates building" in collision.error and "recipes[0]" in collision.error,
		"dynamic workshop and storage IDs share collision guard")
	var keep := FileAccess.open(MANIFEST, FileAccess.WRITE)
	if keep == null:
		ck(false, "restore original fixture manifest")
		return
	keep.store_string(original_text)
	keep.close()
	var previous:=Save.new("colony_1")
	var initial_hash:=FileAccess.get_sha256(previous.save_path())
	var old:=previous.load_world()
	if not old.ok:
		print("[OLD_ERROR] ",old.get("error",""))
	ck(old.ok and not old.official_mod_rules.enabled.has(PACK),"real pre-candidate delta save stays readable without selecting new sample")
	if old.ok:
		var state: Object=old.colony_state
		var id: String=state.building_ids().filter(func(id):return state.get_building(id).type=="wood_storage")[0]
		ck(state.storage_accepted_items(id).has("wood.log") and state.storage_accepted_items(id).has("wood.plank")
			and state.storage_total(id,"wood.plank")==2,"existing native warehouse keeps item policy and actual legacy 2 planks")
		ck(FileAccess.get_sha256(previous.save_path())==initial_hash,"old save remains byte-identical")

func missing_pack()->void:
	var slot:=Save.new("colony_1")
	var file:=ProjectSettings.globalize_path(MANIFEST)
	var h:=FileAccess.get_sha256(slot.save_path())
	var witness: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://creator-window-evidence.json"))
	var checked := slot.load_world()
	if h.is_empty() or not witness is Dictionary or not checked.ok or not checked.official_mod_rules.enabled.has(PACK) \
			or not checked.colony_state.get_building(str(witness.get("crate", ""))).get("type", "") == PACK:
		ck(false, "requires a matching disposable created crate fixture")
		return
	if DirAccess.rename_absolute(file,file+".removed")!=OK:
		ck(false,"remove test-only pack failed")
		return
	var denied:=slot.load_world()
	DirAccess.rename_absolute(file+".removed",file)
	ck(not denied.ok and PACK in denied.error and "v1" in denied.error and FileAccess.get_sha256(slot.save_path())==h,
		"real WorldSave refuses absent pinned module and original bytes stay intact")
	var restored:=slot.load_world()
	ck(restored.ok and FileAccess.get_sha256(slot.save_path())==h and not Builds.is_placeable(PACK),
		"byte-exact pack restored, save readable and probe registry released")
