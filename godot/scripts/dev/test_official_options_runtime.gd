extends SceneTree
## Isolated QA. Set XDG_DATA_HOME (Linux) or APPDATA (Windows) to a new
## uf-options-runtime.* directory and UF_OPTION_QA_USER_DIR to this project's
## absolute user:// directory. Repeat with -- --cold on the same profile.
const Launch := preload("res://scripts/rules/world_launch.gd")
const World := preload("res://scenes/game/colony_world.tscn")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")
const State := preload("res://scripts/world/exploration_state.gd")
const OPTIONS := {"uf.fog_of_war": false, "uf.corruption": false, "uf.finite_world": true}
const MARKER := "user://.uf-options-runtime"
var total := 0
var failed := 0
var corrupt_probe := Vector2i.ZERO

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> bool:
	total += 1
	if not ok:
		failed += 1
		push_error(label)
	return ok

func report() -> void:
	print("Official options runtime: %d/%d passed" % [total - failed, total])
	quit(1 if failed else 0)

func exercise(world: Node, finite: bool, phase: String) -> void:
	var stream := world.get_node("ChunkStreamer")
	var probe := Vector2i(3, 3) if finite else corrupt_probe
	world.disable_camera_follow()
	world.get_node("Camera2D").position = Vector2(Coords.chunk_to_world_origin(probe) * Coords.TILE_SIZE)
	var chunk: Object = null
	for i in range(250):
		chunk = world.chunk_data(probe)
		if chunk != null:
			break
		await create_timer(0.025).timeout
	if not check(chunk != null, phase + ": real streamed chunk"):
		return
	var tile := Coords.chunk_to_world_origin(probe) + Vector2i(15, 15)
	check((world.tile_state(tile) == State.VISIBLE) == finite, phase + ": resident tile sees matching fog projection")
	check(stream.get("_generate_corruption") == not finite and chunk.corruption.has(1) == not finite,
		phase + ": natural corruption matches actively bound policy")
	var bounds: Object = stream.get("_world_bounds")
	check((bounds != null) == finite and (bounds == null or not bounds.contains_chunk(Vector2i(5, 0))),
		phase + ": real streamer uses matching finite boundary")

func open_world() -> Node:
	change_scene_to_packed(World)
	for i in 10:
		await process_frame
	return current_scene

func run() -> void:
	var home := OS.get_environment("APPDATA" if OS.get_name() == "Windows" else "XDG_DATA_HOME").replace("\\", "/").simplify_path().trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var args := OS.get_cmdline_user_args()
	var cold := args == PackedStringArray(["--cold"])
	if not cold and not args.is_empty():
		quit(2)
		return
	if not home.get_file().begins_with("uf-options-runtime.") or not app.begins_with(home + "/") \
			or OS.get_environment("UF_OPTION_QA_USER_DIR").replace("\\", "/").trim_suffix("/") != app:
		quit(2)
		return
	if cold:
		if FileAccess.get_file_as_string(MARKER) != app + "\n":
			quit(2)
			return
	elif DirAccess.dir_exists_absolute("user://saves") or FileAccess.file_exists(MARKER):
		quit(2)
		return
	for y in range(10, 30):
		for x in range(10, 30):
			var coord := Vector2i(x, y)
			var generated: Object = Generator.generate(coord, Coords.SEED)
			if generated.corruption.has(1):
				corrupt_probe = coord
				break
		if corrupt_probe != Vector2i.ZERO:
			break
	if not check(corrupt_probe != Vector2i.ZERO, "default generator has deterministic corruption probe"):
		report()
		return
	var slot := "colony_1"
	var staged: Dictionary = Launch.stage_continue(root, slot) if cold else Launch.stage_new(root, OPTIONS)
	if not check(staged.ok, "production launch stages selected world"):
		report()
		return
	var world := await open_world()
	if not check(not world.load_failed() and world.session_slot() == slot, "opened selected slot"):
		report()
		return
	await exercise(world, true, "finite options")
	if not cold:
		check(world.save_slot(slot), "save finite options")
		if not check(Launch.stage_new(root, {}).ok, "stage default world"):
			report()
			return
		world = await open_world()
		check(world.session_slot() == "colony_2", "opened separate default slot")
		await exercise(world, false, "default options")
		check(world.save_slot("colony_2"), "save default options")
	if not cold:
		var source_path := preload("res://scripts/world/world_save.gd").new("colony_2").save_path()
		var target_path := preload("res://scripts/world/world_save.gd").new(slot).save_path()
		var before_source := FileAccess.get_sha256(source_path)
		var before_target := FileAccess.get_sha256(target_path)
		var before_camera: Vector2 = world.camera_position()
		var refused: Dictionary = world.load_slot(slot)
		check(not refused.ok and refused.get("error") == "current camera is outside finite world bounds",
			"out-of-bounds finite target refused before adoption")
		check(world.session_slot() == "colony_2" and world.camera_position() == before_camera,
			"refusal preserves live world and camera")
		check(FileAccess.get_sha256(source_path) == before_source and FileAccess.get_sha256(target_path) == before_target,
			"refusal cannot rewrite either save")
	# Live switching deliberately refuses an out-of-bounds camera on a finite target.
	world.get_node("Camera2D").position = Vector2.ZERO
	await process_frame
	var switched: Dictionary = world.load_slot("colony_2" if cold else slot)
	if check(switched.ok, "production live slot switch: " + str(switched.get("error", ""))):
		await exercise(world, not cold, "rebound options")
	if not cold and failed == 0:
		var marker := FileAccess.open(MARKER, FileAccess.WRITE)
		if check(marker != null, "write cold-run profile marker"):
			marker.store_string(app + "\n")
	report()
