extends SceneTree

## Opt-in deterministic WorldSave v5 renewal regression. From repo root on Linux:
##   profile="$(mktemp -d /tmp/uf-lanternberry-XXXXXX)"
##   export XDG_DATA_HOME="$profile" UF_LANTERN_TEST_ROOT="$profile"
##   export LANTERN_MANIFESTS="$PWD/docs/creators/community"
##   godot --headless --path godot --script res://scripts/rules/test_creator_lanternberry_renewal.gd -- --write
##   godot --headless --path godot --script res://scripts/rules/test_creator_lanternberry_renewal.gd -- --read
## The first process must exit before the second. Uses controlled game timestamps,
## not a UI test or elapsed real-time benchmark. The read phase never rewrites the save.
const Content = preload("res://scripts/rules/active_content.gd")
const Types = preload("res://scripts/world/plant_types.gd")
const Ecology = preload("res://scripts/world/plant_ecology.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const SID := 11
const ITEM := "crop.lanternberry"
var n := 0
var f := 0

func _initialize() -> void:
	_run.call_deferred()


const World = preload("res://scripts/world/world_save.gd")
const Contract = preload("res://scripts/rules/official_mod_save.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const Colony = preload("res://scripts/world/colony_state.gd")
const TILE := Vector2i(0,7)
const MOD := "mistvale.lanternberry"
const WITNESS := "user://lantern-checkpoint.json"

func _run() -> void:
	var test_root := OS.get_environment("UF_LANTERN_TEST_ROOT").simplify_path()
	var actual := ProjectSettings.globalize_path("user://").simplify_path()
	if DisplayServer.get_name() != "headless" or not test_root.is_absolute_path() \
			or test_root.get_base_dir() != "/tmp" or not test_root.get_file().begins_with("uf-lanternberry-") \
			or not actual.begins_with(test_root + "/"):
		printerr("Refusing to run outside a disposable Linux headless test profile")
		quit(2)
		return
	var manifest := OS.get_environment("LANTERN_MANIFESTS")
	var session := World.new("lantern_renewal")
	var mode := OS.get_cmdline_user_args()
	if "--write" in mode:
		if not ck(not session.has_save_file(),"fresh disposable save slot"):
			finish()
			return
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://mods"))
		for file in DirAccess.get_files_at(manifest):
			if file != "profile.json":
				DirAccess.copy_absolute(manifest.path_join(file),ProjectSettings.globalize_path("user://mods/"+file))
		var profile: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(manifest.path_join("profile.json")))
		var rules: Dictionary = session.configure_new_world_mods(profile)
		if not ck(rules.ok and rules.versions.get(MOD) == 2,"public v2 pack bound by production resolver"):
			finish()
			return
		Content.swap(rules.content)
		var chunk: Object = Generator.generate(Vector2i.ZERO)
		Ecology.advance_spread(chunk,1.0,Coords.SEED)
		if not ck(chunk.get_plant_type(TILE) == SID and chunk.is_plant_mature(TILE) and chunk.get_ground_item_count(TILE,ITEM) == 0,"same naturally generated mature tile, no injected resources"):
			finish()
			return
		var out := harvest(chunk,TILE,1.0)
		var residue: float = chunk.get_plant_biomass(TILE)
		ck(out.ok and out.item_type_id == ITEM and out.item_count == 37 and chunk.get_plant_roots(TILE),"real production harvest yields 37 crop and leaves root")
		var memory := Memory.new()
		memory.mark_visible(TILE,chunk.get_tile(TILE),null,Memory.encode_plant(SID,false,false))
		memory.clear_visible()
		if not ck(session.save_world(Vector2i.ZERO,1.0,{},[chunk],memory.serialize(),Colony.new()),"production WorldSave v5 commit"):
			print("save failed: ",session.last_save_error())
			finish()
			return
		var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(session.save_path()))
		var pin: Dictionary = raw.get(Contract.FIELD,{})
		var digest: String = pin.get("digests",{}).get(MOD,"")
		ck(int(raw.version) == 5 and pin.enabled[MOD] and pin.versions[MOD] == 2 and digest.length() == 64,"on-disk manifest pins v2 and content digest")
		var w := FileAccess.open(WITNESS,FileAccess.WRITE)
		var save_hash := FileAccess.get_sha256(session.save_path())
		w.store_string(JSON.stringify({"sha":save_hash,"digest":digest,"remaining":residue,"output":out.item_count,"pid":OS.get_process_id()}))
		w.close()
		print("[WRITE] pid=",OS.get_process_id()," sha=",save_hash," digest=",digest," output=",out.item_count," rooted_remaining=",residue)
	elif "--read" in mode:
		var witness: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
		if not ck(int(witness.pid)!=OS.get_process_id() and session.has_save_file(),"independent process starts from genuine persisted slot"):
			finish()
			return
		var before_hash := FileAccess.get_sha256(session.save_path())
		ck(before_hash == witness.sha and Content.plants.is_empty(),"original save hash unchanged and no preselected runtime pack")
		var loaded: Dictionary = session.load_world()
		if not ck(loaded.ok and loaded.version == 5 and is_equal_approx(loaded.world_time,1.0),"production WorldSave v5 load in fresh process"):
			print("load failed: ", loaded)
			finish()
			return
		var rules: Dictionary = loaded.official_mod_rules
		ck(Content.plants.is_empty() and rules.enabled[MOD] and rules.versions[MOD] == 2 and rules.digests[MOD] == witness.digest,"load validates pinned content without leaking global definitions")
		Content.swap(rules.content)
		var memory := Memory.new()
		ck(memory.deserialize(loaded.exploration) and memory.get_remembered_plant(TILE).species == SID and not memory.get_remembered_plant(TILE).mature,"loaded memory records same harvested species and maturity")
		var chunk := session.load_modified_chunk("0,0")
		if not ck(chunk != null and chunk.get_plant_type(TILE) == SID and chunk.get_plant_roots(TILE) and is_equal_approx(chunk.get_plant_biomass(TILE),float(witness.remaining)) and chunk.get_plant_updated(TILE) == 1.0,"reload retains same ID, root, residual biomass and time"):
			finish()
			return
		ck(chunk.get_ground_item_count(TILE,ITEM) == int(witness.output),"first harvest retained exactly 37 crop items")
		var end := 1.0 + (Types.mature_biomass(SID) - float(witness.remaining))/Types.regrow_rate(SID) + 1.0
		while Ecology.advance_spread(chunk,end,Coords.SEED).backlog > 0:
			pass
		ck(chunk.is_plant_mature(TILE) and chunk.plant_next_slice == 120.0,"controlled catch-up uses exact due cursor and restores maturity")
		var result := harvest(chunk,TILE,end)
		ck(result.ok and result.item_count == 24 and result.item_type_id == ITEM and chunk.get_ground_item_count(TILE,ITEM) == 61,"second harvest adds 24 only, total 61 without duplication")
		var events: Array = []
		var archive: Object = chunk.get("_plant_history_archive_source")
		var archive_events: int = archive.call("event_count","0,0")
		for i in range(archive_events):
			var old: Dictionary = archive.call("event_at","0,0",i,-1.0)
			if old.get("cell",-1) == Ecology.cell_index(TILE):
				events.append([old.kind,old.amount])
		ck(archive_events == 1 and events == [[Ecology.HISTORY_HARVEST,37.0]],"archive stores exactly the first harvest separately from pending events")
		for v in chunk.plant_history_events_in_time_order():
			if v.get("cell",-1) == Ecology.cell_index(TILE):
				events.append([v.kind,v.amount])
		ck(events == [[Ecology.HISTORY_HARVEST,37.0],[Ecology.HISTORY_HARVEST,24.0]] and chunk.get_plant_type(TILE) == SID and chunk.get_plant_roots(TILE),"one chronological event per harvest, no resurrection or replacement root")
		ck(FileAccess.get_sha256(session.save_path()) == before_hash,"independent load and in-memory growth leave v5 file untouched")
		print("[READ] pid=",OS.get_process_id()," sha=",before_hash," digest=",rules.digests[MOD]," output=",result.item_count," total=",chunk.get_ground_item_count(TILE,ITEM)," t=",end," cursor=",chunk.plant_next_slice," events=",events)
	else:
		ck(false,"expected separate --write and --read")
	finish()

func harvest(chunk: Object, tile: Vector2i, now: float) -> Dictionary:
	var commit := func(at: Vector2i, number: int, item: String) -> Dictionary:
		return chunk.add_ground_items(at,item,number)
	return Ecology.harvest(chunk,tile,floorf(chunk.get_plant_biomass(tile)),now,commit)

func ck(ok:bool,label:String) -> bool:
	n+=1
	f+=0 if ok else 1
	print("[CHECK] ",ok," ",label)
	return ok

func finish() -> void:
	print("[RESULT] ",n-f,"/",n)
	Content.swap({})
	quit(0 if f==0 else 1)
