extends SceneTree

## Opt-in Linux Godot 4.7.2 regression. Use a new isolated engine profile:
##   export XDG_DATA_HOME="$(mktemp -d /tmp/uf-fauna-identity.XXXXXX)"
##   godot --headless --path godot --script res://scripts/world/test_fauna_observation_persistence.gd -- --write
##   godot --headless --path godot --script res://scripts/world/test_fauna_observation_persistence.gd -- --read
## The first process must exit before the second. Uses production ecology and
## saving, with controlled ecology time and a test-resident chunk/observer.
## Built-in wildlife only: the synthetic unknown ID in read tests rejection.
const World = preload("res://scripts/world/world_save.gd")
const Colony = preload("res://scripts/world/colony_state.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Fauna = preload("res://scripts/world/fauna_ecology.gd")
const Streamer = preload("res://scripts/world/chunk_streamer.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const Fog = preload("res://scripts/world/fog_controller.gd")
var failures := 0
var checks := 0

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, why: String) -> bool:
	checks += 1
	failures += 0 if ok else 1
	print("[CHECK] ", ok, " ", why)
	return ok

func run() -> void:
	var profile := OS.get_environment("XDG_DATA_HOME").simplify_path()
	var actual := ProjectSettings.globalize_path("user://").simplify_path()
	if DisplayServer.get_name() != "headless" or profile.get_base_dir() != "/tmp" \
			or not profile.get_file().begins_with("uf-fauna-identity.") \
			or not actual.begins_with(profile + "/"):
		printerr("Requires a disposable /tmp/uf-fauna-identity.* XDG_DATA_HOME and headless mode.")
		quit(2)
		return
	var session := World.new("fauna_identity")
	if "--write" in OS.get_cmdline_user_args():
		write_phase(session)
	elif "--read" in OS.get_cmdline_user_args():
		read_phase(session)
	else:
		ck(false,"phase required")
	print("[RESULT] ",checks-failures,"/",checks)
	quit(1 if failures else 0)

func write_phase(session: WorldSave) -> void:
	if not ck(not session.has_save_file(), "fresh slot"):
		return
	var chunk: Object = Generator.generate(Vector2i.ZERO)
	Fauna.advance(chunk,0.0,Coords.SEED,{})
	if not ck(chunk.fauna_count()>0,"actual production baseline spawns wild cohort"):
		return
	var last_seen := Vector2i(26, 17)
	var animal: Dictionary = Fauna.animal_at(chunk,last_seen)
	if not ck(not animal.is_empty(), "deterministic observation tile has wild animal"):
		return
	var a := Vector2i(int(animal.pos[0]),int(animal.pos[1]))
	var id: String = animal.id
	var streamer := Streamer.new()
	streamer.set("_active",{"0,0":chunk})
	var actor := Node2D.new()
	root.add_child(actor)
	actor.position = Vector2(a*16)+Vector2(8,8)
	var fog := Fog.new()
	fog.configure(null,streamer)
	fog.set_circle_radius(2)
	fog.set_colonists([actor])
	fog.refresh_visible()
	var observation := fog.state.get_remembered_fauna(a)
	ck(observation.species==1 and Fauna.parse_id(id).ok,"real fog observes production animal with stable ID")
	fog.set_colonists([])
	fog.refresh_visible()
	var now := 0.0
	var b := a
	for i in range(1,13):
		now = i*Fauna.SLICE_SECONDS
		Fauna.advance(chunk,now,Coords.SEED,{"terrain_at":streamer.get_terrain_at})
		for live in chunk.fauna_animals:
			if live.id != id:
				continue
			var destination := Vector2i(int(live.pos[0]), int(live.pos[1]))
			if a != destination and Fauna.animal_at(chunk,a).is_empty():
				b = destination
				break
		if a != b:
			break
	ck(a != b and Fauna.animal_at(chunk,a).is_empty() and Fauna.animal_at(chunk,b).get("id","")==id,
		"production movement separates stable live animal from last observed tile")
	ck(observation.species==1 and fog.state.get_remembered_fauna(a)==observation,"out-of-sight history does not move with animal")
	actor.free()
	streamer.free()
	if failures>0:
		return
	if ck(session.save_world(Vector2i.ZERO,now,{},[chunk],fog.state.serialize(),Colony.new()),"formal WorldSave write"):
		var file := FileAccess.open("user://fauna_identity_witness.json",FileAccess.WRITE)
		if not ck(file != null, "witness is writable"):
			return
		print("[OBSERVED] ", id, " last seen ", a, " current ", b, " code ", observation.code)
		file.store_string(JSON.stringify({"a":[a.x,a.y],"b":[b.x,b.y],"id":id,"code":observation.code,
			"pid":OS.get_process_id(),"sha":FileAccess.get_sha256(session.save_path())}))

func read_phase(session: WorldSave) -> void:
	var path := "user://fauna_identity_witness.json"
	if not ck(FileAccess.file_exists(path), "fixture witness exists"):
		return
	var w: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not ck(w is Dictionary and int(w.pid)!=OS.get_process_id(),"independent reader"):
		return
	var loaded: Dictionary = session.load_world()
	if not ck(loaded.ok and loaded.version==4,"load formal save"):
		print(loaded.get("error",""), " version=", loaded.get("version",-1))
		return
	var a := Vector2i(int(w.a[0]),int(w.a[1]))
	var b := Vector2i(int(w.b[0]),int(w.b[1]))
	var m := Memory.new()
	var chunk: Object = session.load_modified_chunk("0,0")
	ck(m.deserialize(loaded.exploration) and m.get_remembered_fauna(a).code==int(w.code),"last observation survives at old tile")
	ck(chunk!=null and Fauna.animal_at(chunk,a).is_empty() and Fauna.animal_at(chunk,b).get("id","")==w.id,
		"stable live individual remains at different tile on restart")
	var old := Memory.new()
	old.mark_visible(a,2,null,0,Memory.encode_fauna(2,true,true))
	ck(not old.serialize().is_empty() and not Memory.new().deserialize(old.serialize()),"old production reader rejects controlled unknown species 2")
	ck(FileAccess.get_sha256(session.save_path())==w.sha,"original file unchanged")
