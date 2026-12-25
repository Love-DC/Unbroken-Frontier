extends SceneTree

## Explicit two-process test. Set XDG_DATA_HOME using mktemp -d /tmp/uf-plant16-XXXXXX.
## Run --headless --path godot --script res://scripts/rules/test_creator_plant16.gd
## with -- --write, then repeat with -- --read. Never uses an existing slot.
const Content = preload("res://scripts/rules/active_content.gd")
const World = preload("res://scripts/world/world_save.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")
const Streamer = preload("res://scripts/world/chunk_streamer.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const Fog = preload("res://scripts/world/fog_controller.gd")
const View = preload("res://scripts/world/plant_view.gd")
const Colony = preload("res://scripts/world/colony_state.gd")
const MOD := "test.plant16"
const ID := 16
var total := 0
var failed := 0

func _initialize() -> void:
	run.call_deferred()

func check(value: bool, label: String) -> bool:
	total += 1
	failed += 0 if value else 1
	print("[CHECK] ", value, " ", label)
	return value

func run() -> void:
	var profile := OS.get_environment("XDG_DATA_HOME").simplify_path()
	var actual := ProjectSettings.globalize_path("user://").simplify_path()
	if DisplayServer.get_name() != "headless" or profile.get_base_dir() != "/tmp" \
			or not profile.get_file().begins_with("uf-plant16-") or not actual.begins_with(profile + "/"):
		quit(2)
		return
	var world := World.new("plant16")
	var args := OS.get_cmdline_user_args()
	if args == PackedStringArray(["--write"]):
		write_phase(world)
	elif args == PackedStringArray(["--read"]):
		read_phase(world)
	else:
		check(false, "expected write or read")
	print("[RESULT] ", total-failed, "/", total)
	Content.swap({})
	quit(0 if failed == 0 else 1)

func write_phase(world: WorldSave) -> void:
	if not check(not world.has_save_file(), "isolated empty slot"):
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://mods"))
	var file := FileAccess.open("user://mods/test.plant16.json", FileAccess.WRITE)
	file.store_string(JSON.stringify({"schema":1,"id":MOD,"version":1,"default_enabled":false,
		"provider":"content","plants":[{"id":ID,"name":"Glass clover","color":"#779A79",
			"weight":1,"harvest":"crop.glass_clover"}]}))
	file.close()
	var rules := world.configure_new_world_mods({"uf.fog_of_war":true,MOD:true})
	if not check(rules.ok, "installed public manifest resolves plant 16"):
		print(rules)
		return
	Content.swap(rules.content)
	var chunk: Object = Generator.generate(Vector2i.ZERO)
	var local := Vector2i(-1,-1)
	for i in chunk.plant_type.size():
		var tile := Vector2i(i % 32, i / 32)
		if chunk.plant_type[i] == ID and chunk.is_plant_mature(tile):
			local = tile
			break
	if not check(local.x >= 0, "plant 16 is naturally generated and mature"):
		return
	var streamer := Streamer.new()
	streamer.set("_active", {"0,0":chunk})
	var observer := Node2D.new()
	root.add_child(observer)
	observer.position = Vector2(local * 16) + Vector2(8,8)
	var fog := Fog.new()
	fog.configure(null,streamer)
	fog.set_colonists([observer])
	fog.set_circle_radius(1)
	fog.refresh_visible()
	var entry := fog.state.get_remembered_plant(local)
	check(entry.species == ID and entry.mature, "real FogController captures ID 16 from active streamer")
	print("[OBSERVATION] ", local, " ", streamer.plant_memory_code(local), " ", entry)
	fog.state.clear_visible()
	var view := View.new()
	root.add_child(view)
	view.set_fog_state(fog.state)
	view.apply_chunk(chunk)
	check(view.plant_kind(view.rendered_plant_atlas(local)) == "dim_plant_16_mature", "remembered plant uses 16 atlas, not legacy slot")
	check(view.plant_kind(view._atlas_for(1,true,false,true)) == "dim_vegetation_mature"
		and view.plant_kind(view._atlas_for(2,true,false,true)) == "dim_berry_mature"
		and view.plant_kind(view._atlas_for(15,true,false,true)) == "dim_plant_15_mature"
		and view.plant_kind(view._atlas_for(0,false,true,true)) == "dim_corrupted", "legacy wild, berry, creator and corruption atlas slots unchanged")
	view.free()
	observer.free()
	streamer.free()
	check(Memory.encode_plant(2,true,false) == 18 and Memory.encode_plant(15,true,false) == 31
		and Memory.encode_plant(16,true,true) == 32, "legacy mature and corruption codes unchanged")
	if failed != 0:
		return
	if not check(world.save_world(Vector2i.ZERO,0.0,{},[chunk],fog.state.serialize(),Colony.new()), "formal WorldSave persists chunk and plant memory"):
		return
	var witness := FileAccess.open("user://plant16-witness.json",FileAccess.WRITE)
	witness.store_string(JSON.stringify({"x":local.x,"y":local.y,"pid":OS.get_process_id(),
		"hash":FileAccess.get_sha256(world.save_path())}))

func read_phase(world: WorldSave) -> void:
	var witness: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://plant16-witness.json"))
	if not check(witness is Dictionary and int(witness.pid) != OS.get_process_id(), "independent read process"):
		return
	var loaded := world.load_world()
	if not check(loaded.ok and loaded.version == 5 and loaded.official_mod_rules.enabled[MOD], "real v5 reload resolves pinned manifest"):
		print(loaded)
		return
	Content.swap(loaded.official_mod_rules.content)
	var local := Vector2i(int(witness.x),int(witness.y))
	var remembered := Memory.new()
	check(remembered.deserialize(loaded.exploration) and remembered.get_remembered_plant(local).species == ID
		and remembered.get_remembered_plant(local).mature, "restarted exploration preserves mature 16")
	var chunk := world.load_modified_chunk("0,0")
	check(chunk != null and chunk.get_plant_type(local) == ID, "restarted live chunk preserves 16")
	var wrong := Memory.new()
	wrong.mark_visible(local,1,null,Memory.encode_plant(17,true,false))
	check(not Memory.new().deserialize(wrong.serialize()), "unregistered wide 17 remains invalid")
	check(FileAccess.get_sha256(world.save_path()) == witness.hash, "read did not overwrite save")
