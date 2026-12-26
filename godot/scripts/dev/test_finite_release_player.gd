extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const INPUT_MARKER := "user://.uf-finite-release-input"
const WRITE_MARKER := "user://.uf-finite-release-written"
const LEGACY_ROOT := "7dffcb04c9be29787667268cc25c1a2c648c0abc21149af82aca6409c7d629fd"
const LEGACY_MOD := "1236f790b3ce4e1d275176eb3e1bb3b1914f873d28fceaf9a0c2800f414e1933"
const Save := preload("res://scripts/world/world_save.gd")
const Mods := preload("res://scripts/rules/official_mods.gd")
const Menu := "res://scenes/menus/main_menu/main_menu.tscn"
const F := Mods.FINITE_WORLD
const Geo := preload("res://scripts/world/underground_geology.gd")
const Plants := preload("res://scripts/world/plant_ecology.gd")
const Ledger := preload("res://scripts/world/underground_ledger.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
const C := "garden.pace"
const Creator := '{"schema":1,"id":"garden.pace","version":1,"provider":"content","default_enabled":false,"work_time_factor":0.95}'
var checks := 0
var failures := 0
var finished := false

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)
	return ok

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func menu() -> void:
	change_scene_to_file(Menu)
	await frames(10)

func item(id: String) -> BaseButton:
	return current_scene.find_child(id, true, false) as BaseButton

func click(id: String) -> bool:
	var button := item(id)
	if not check(button != null and button.is_visible_in_tree() and not button.disabled, "visible control " + id):
		return false
	var parent := button.get_parent()
	while parent != null:
		if parent is ScrollContainer:
			parent.ensure_control_visible(button)
			await frames(2)
			break
		parent = parent.get_parent()
	var pos := button.get_global_rect().get_center()
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.position = pos
	ev.global_position = pos
	ev.pressed = true
	Input.parse_input_event(ev)
	await frames(2)
	ev = ev.duplicate() as InputEventMouseButton
	ev.pressed = false
	Input.parse_input_event(ev)
	await frames(8)
	return true

func loaded(slot: String) -> Node:
	for _i in 600:
		if current_scene != null and current_scene.has_method("session_slot"):
			if check(current_scene.session_slot() == slot and not current_scene.load_failed(), "entered expected world " + slot):
				return current_scene
			return null
		await process_frame
	check(false, "world never entered")
	return null

func raw(slot: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(Save.new(slot).save_path()))

func bytes(slot: String) -> String:
	return FileAccess.get_sha256(Save.new(slot).save_path())

func mode(world: Node, finite: bool) -> bool:
	var session: Object = world.get("_session")
	return (session.world_extent_policy() != null) == finite and session.get_bound_rules().enabled.get(F, false) == finite

func create_creator() -> void:
	DirAccess.make_dir_recursive_absolute("user://mods")
	var file := FileAccess.open("user://mods/" + C + ".json", FileAccess.WRITE)
	file.store_string(Creator)
	file.close()


func check_geology(bounds: Object) -> void:
	for n in range(1, 180):
		var id := "building:%d" % n
		var origin := Vector2i(-128, 3)
		var plain := Ledger.new().discover(Coords.SEED, id, origin)
		if plain.is_empty() or plain.cells.all(func(cell): return bounds.contains_tile(Vector2i(cell.x, cell.y))):
			continue
		var first := Ledger.new().discover(Coords.SEED, id, origin, bounds)
		if first.is_empty():
			continue
		var repeated := Ledger.new().discover(Coords.SEED, id, origin, bounds)
		check(first == repeated and first.id == plain.id and first.cells.size() == plain.cells.size()
			and first.cells.all(func(cell): return bounds.contains_tile(Vector2i(cell.x, cell.y))),
			"scanner retries whole deposits deterministically without modifying default generation")
		return
	check(false, "missing crossing geology comparison")


func deep_hashes(path: String) -> Dictionary:
	var result := {}
	for file in DirAccess.get_files_at(path):
		result[file] = FileAccess.get_sha256(path.path_join(file))
	for dir in DirAccess.get_directories_at(path):
		result[dir + "/"] = deep_hashes(path.path_join(dir))
	return result


func write_probe(slot: String, data: Dictionary) -> void:
	var session := Save.new(slot)
	DirAccess.make_dir_recursive_absolute(session.slot_dir())
	var file := FileAccess.open(session.save_path(), FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()


func copy_sidecars(origin: String, target: String) -> void:
	DirAccess.make_dir_recursive_absolute(target)
	for file in DirAccess.get_files_at(origin):
		if file != "world.json":
			DirAccess.copy_absolute(origin.path_join(file), target.path_join(file))
	for dir in DirAccess.get_directories_at(origin):
		copy_sidecars(origin.path_join(dir), target.path_join(dir))


func seed_real_archive(world: Node) -> bool:
	var streamer := world.get_node("ChunkStreamer")
	for _i in 600:
		if streamer.is_chunk_active(Vector2i.ZERO):
			var chunk: Object = streamer.get_active_chunk(Vector2i.ZERO)
			# Controlled mutation via the real plant event ledger; no fake sidecar.
			Plants.apply_corruption(chunk, Vector2i(5, 5), 0, float(world.simulation_clock.get("world_time")))
			return chunk.plant_history_next_sequence > 0
		await process_frame
	return false


func capture(name: String) -> void:
	var folder := OS.get_environment("XDG_DATA_HOME")
	if folder != OS.get_environment("UF_QA_CAPTURE"):
		return
	await RenderingServer.frame_post_draw
	var path := folder.path_join(name)
	if Guard.no_links(path) and not FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(path):
		get_root().get_texture().get_image().save_png(path)


func check_refusals(world: Node, finite: Dictionary) -> void:
	var source := Save.new("colony_2")
	var target := Save.new("colony_3")
	var copy := finite.duplicate(true)
	var actor: Node = world.get_node("Colonists").get_child(0)
	var id: String = actor.stable_id
	check(copy.work_settings.assignments.erase(id), "fixture removes actual work roster entry")
	copy_sidecars(Save.new("colony_1").slot_dir(), target.slot_dir())
	write_probe("colony_3", copy)
	var probe := target.load_world()
	if not check(probe.ok and not probe.work_settings.validate_against([id, "Colonist1"]),
			"malformed roster passes real WorldSave but fails scene-specific roster"):
		return
	world.call("_apply_saved_world_time", 123.5)
	var old_source := deep_hashes(source.slot_dir())
	var old_target := deep_hashes(target.slot_dir())
	check(old_source.size() > 1 and old_target.size() > 1, "source and target both have real persisted history sidecars")
	var generation: int = world.get_node("ChunkStreamer").get_debug_stats().generation_epoch
	var previous: Object = world.get("_session")
	check(not world.load_slot("colony_3").ok and not world.save_slot("colony_3")
		and "work settings" in world.last_switch_error(), "load and cross-save both reject late roster")
	check(old_source == deep_hashes(source.slot_dir()) and old_target == deep_hashes(target.slot_dir())
		and previous == world.get("_session") and mode(world, false)
		and generation == world.get_node("ChunkStreamer").get_debug_stats().generation_epoch,
		"late refusal cannot rewrite live slot (unsaved clock changed), target or stream")
	for variant in ["extent", "wrong_extent", "pin", "future"]:
		copy = finite.duplicate(true)
		match variant:
			"extent": copy.erase("world_bounds")
			"wrong_extent": copy.world_bounds.min_chunk[0] = -5
			"pin": copy.official_mods.versions.erase(F)
			"future": copy.version = 7
		write_probe("colony_3", copy)
		var old := deep_hashes(target.slot_dir())
		check(not Save.new("colony_3").load_world().ok and not world.save_slot("colony_3")
			and old == deep_hashes(target.slot_dir()) and old_source == deep_hashes(source.slot_dir()),
			"finite/incompatible target refused without writes: " + variant)


## A load may be waiting for resident chunks. Exercise the actual commit
## path only after that guard has lifted.
func placement_ready(world: Node) -> bool:
	for _i in 600:
		if not world.actor_location_restore_pending():
			return check(not world.save_blocked(), "slot is ready to save")
		await process_frame
	return check(false, "resident placement did not finish")


func check_io_failure(world: Node, finite: Dictionary) -> void:
	var source := Save.new("colony_5")
	var target := Save.new("colony_2")
	copy_sidecars(Save.new("colony_1").slot_dir(), source.slot_dir())
	write_probe("colony_5", finite)
	if not check(source.load_world().ok and world.save_slot("colony_5") and mode(world, true),
			"detached finite target commits and binds"):
		return
	if not await placement_ready(world):
		return

	# Temporary files have unique names. Block the actual final path on
	# the return trip and keep the disposable target's original bytes.
	var before_target := deep_hashes(target.slot_dir())
	var held := target.save_path() + ".held"
	if not check(DirAccess.rename_absolute(target.save_path(), held) == OK,
			"hold the original unbounded save"):
		return
	if not check(DirAccess.make_dir_absolute(target.save_path()) == OK,
			"force a real rename failure"):
		DirAccess.rename_absolute(held, target.save_path())
		return
	var before_source := deep_hashes(source.slot_dir())
	var stream := world.get_node("ChunkStreamer")
	var pin := Vector2i(3, 0)
	stream.set_simulation_chunks([pin])
	var epoch: int = stream.get_debug_stats().generation_epoch
	var session: Object = world.get("_session")
	world.call("_apply_saved_world_time", 258.0)
	check(not world.save_slot("colony_2") and "target slot" in world.last_switch_error()
		and "cannot replace" in world.last_switch_error(), "detached commit cannot replace a directory")
	if not check(DirAccess.remove_absolute(target.save_path()) == OK
			and DirAccess.rename_absolute(held, target.save_path()) == OK, "restore the held target"):
		return
	check(deep_hashes(target.slot_dir()) == before_target and deep_hashes(source.slot_dir()) != before_source,
		"only the source committed and target files are intact")
	check(world.get("_session") == session and mode(world, true) and stream.is_pinned_chunk(pin)
		and stream.get_debug_stats().generation_epoch == epoch,
		"failed target write preserves live finite provider, pin and epoch")
	check(world.save_slot("colony_2") and mode(world, false), "successful detached retry into infinite")


func write_case() -> void:
	create_creator()
	TranslationServer.set_locale("zh_CN")
	await menu()
	if not await click("ModsButton"):
		return
	var row := item("Mod_uf--finite_world")
	if not check(row != null and not row.button_pressed and "有限世界" in row.text and "288" in row.text, "Chinese menu finite checkbox defaults OFF"):
		return
	if not await click("Mod_uf--finite_world") or not await click("Mod_uf_fog_of_war") or not await click("Mod_garden--pace"):
		return
	var scroll := row.get_parent().get_parent() as ScrollContainer
	if scroll != null:
		scroll.ensure_control_visible(row)
		await frames(3)
	await capture("finite-zh-menu.png")
	if not await click("Apply"):
		return
	if not await click("ColoniesButton") or not await click("CreateColony"):
		return
	var world := await loaded("colony_1")
	if world == null:
		return
	check(mode(world, true), "new rules resolve finite before generation")
	var streamer := world.get_node("ChunkStreamer")
	for _i in 600:
		if not streamer.active_chunk_keys().is_empty():
			break
		await process_frame
	check(not streamer.active_chunk_keys().is_empty(), "actual chunks arrive")
	check(await seed_real_archive(world), "finite source generates real persisted ecology event")
	world.pan_camera(Vector2(-99999.0, -99999.0))
	var bounds: Object = world.get("_session").world_extent_policy()
	check(bounds.contains_chunk(world.call("_camera_chunk")), "pan cannot place save anchor outside map")
	check_geology(bounds)
	check(world.save_slot("colony_1"), "real world saves after panning to finite corner")
	if not Save.new("colony_1").has_save_file():
		return
	var finite := raw("colony_1")
	check(finite.version == 6 and finite.official_mods.enabled[F] and finite.official_mods.versions[F] == 1
		and not finite.official_mods.enabled["uf.fog_of_war"] and finite.official_mods.get("digests", {}).has(C),
		"v6 stores finite pin, fog OFF and actual creator digest")
	var before := bytes("colony_1")
	await menu()
	if not await click("ColoniesButton") or not await click("CreateColony"):
		return
	world = await loaded("colony_2")
	if world == null:
		return
	check(mode(world, false), "standard new colony remains infinite")
	check(await seed_real_archive(world), "infinite source generates real persisted ecology event")
	check(world.save_slot("colony_2"), "save default endless colony")
	if not Save.new("colony_2").has_save_file():
		return
	var endless := raw("colony_2")
	check(endless.version == 5 and not endless.has("world_bounds") and not endless.official_mods.enabled.has(F),
		"default v5 stays byte-compatible in choice shape")
	check(world.load_slot("colony_1").ok and mode(world, true), "same process adopts finite target")
	check(world.load_slot("colony_2").ok and mode(world, false), "same process restores unbounded target")
	check(bytes("colony_1") == before, "switching does not write finite source")
	if not await placement_ready(world):
		return
	check_refusals(world, finite)
	await check_io_failure(world, finite)
	finished = true

func cold_case() -> void:
	TranslationServer.set_locale("en")
	await menu()
	if not await click("ModsButton"):
		return
	var row := item("Mod_uf--finite_world")
	check(row != null and not row.button_pressed and "Finite world" in row.text, "cold English draft is not controlled by saved finite choice")
	if not await click("Back") or not await click("ColoniesButton") or not await click("Load_colony_1"):
		return
	var world := await loaded("colony_1")
	if world == null:
		return
	await capture("finite-en-cold.png")
	var rules: Dictionary = world.get("_session").get_bound_rules()
	check(mode(world, true) and not rules.enabled["uf.fog_of_war"] and rules.digests.has(C),
		"cold Continue preserves finite, fog OFF and creator digest")
	var file := Save.new("colony_1")
	check(not file.configure_new_world_mods({F: false}).ok, "existing finite file cannot be reconfigured")
	finished = true

func legacy_case() -> void:
	TranslationServer.set_locale("en")
	var initial := bytes("colony_4")
	check(not initial.is_empty(), "authentic earlier v5 available")
	await menu()
	if not await click("ColoniesButton") or not await click("Load_colony_4"):
		return
	var world := await loaded("colony_4")
	if world == null:
		return
	var rules: Dictionary = world.get("_session").get_bound_rules()
	var baseline := raw("colony_4")
	check(baseline.version == 5 and not mode(world, true) and mode(world, false)
		and not rules.enabled["uf.fog_of_war"] and rules.digests == baseline.official_mods.digests,
		"legacy v5 Continue preserves unbounded rules, fog OFF and original package digest")
	check(bytes("colony_4") == initial, "opening legacy file does not migrate or overwrite")
	finished = true

func seed_matches() -> bool:
	return FileAccess.get_sha256(Save.new("colony_4").save_path()) == LEGACY_ROOT \
		and FileAccess.get_sha256("user://mods/fixture.workrate.json") == LEGACY_MOD


func signature() -> String:
	return JSON.stringify({
		"saves": deep_hashes("user://saves"),
		"mods": deep_hashes("user://mods"),
	}, "", true).sha256_text()


func authorized_phase() -> String:
	# This is the first action in run(). No file creation, scene transition
	# or fixture mutation is allowed until all checks pass.
	var home := Guard.exact_home("uf-finite-release-player.")
	var app := ProjectSettings.globalize_path("user://").trim_suffix("/")
	var args := OS.get_cmdline_user_args()
	if home.is_empty() or DisplayServer.get_name() not in ["X11", "Wayland"] \
			or args.size() != 1 or args[0] not in ["--write", "--cold", "--legacy"] \
			or OS.get_environment("UF_FINITE_QA_USER_DIR") != app \
			or not Guard.no_links(ProjectSettings.globalize_path(INPUT_MARKER)) \
			or not Guard.no_links(ProjectSettings.globalize_path(WRITE_MARKER)) \
			or not Guard.safe_tree(ProjectSettings.globalize_path("user://saves")) \
			or not Guard.safe_tree(ProjectSettings.globalize_path("user://mods")) \
			or FileAccess.get_file_as_string(INPUT_MARKER) != "UF finite player QA v1\n" + app + "\n" \
			or not seed_matches():
		return ""
	if args[0] == "--write":
		var saves := DirAccess.open("user://saves")
		var mods := DirAccess.open("user://mods")
		saves.include_hidden = true
		mods.include_hidden = true
		if not saves.get_files().is_empty() or saves.get_directories() != PackedStringArray(["colony_4"]) \
				or mods.get_files() != PackedStringArray(["fixture.workrate.json"]) \
				or not mods.get_directories().is_empty() \
				or FileAccess.file_exists(WRITE_MARKER) or DirAccess.dir_exists_absolute(WRITE_MARKER):
			return ""
		return args[0]
	if FileAccess.get_file_as_string(WRITE_MARKER) != "UF finite player QA output v1\n" + app + "\n" + signature() + "\n":
		return ""
	return args[0]


func run() -> void:
	var phase := authorized_phase()
	if phase.is_empty():
		printerr("FINITE-RELEASE refused: use the disposable rendered QA wrapper and exact phase")
		quit(2)
		return
	var before := signature()
	if phase == "--legacy":
		await legacy_case()
	elif phase == "--cold":
		await cold_case()
	else:
		await write_case()
	check(finished, "scenario reached final assertion")
	if phase == "--write" and failures == 0:
		var file := FileAccess.open(WRITE_MARKER, FileAccess.WRITE)
		if check(file != null, "write disposable completion witness"):
			file.store_string("UF finite player QA output v1\n" + OS.get_environment("UF_FINITE_QA_USER_DIR") + "\n" + signature() + "\n")
			file.close()
	elif phase != "--write":
		check(signature() == before, "Continue is read-only across every slot and module")
	print("FINITE-RELEASE %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)
