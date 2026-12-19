extends SceneTree
## In an isolated XDG_DATA_HOME matching uf-corruption-menu-test.*, run once
## to create slots 1/2, then --reload in a new process. The reload also expects
## a real v5 snapshot-v2 playable save in slot 3 with fixture.workrate.
## --legacy-write generates that fixture using the pre-corruption registry and codec.
const Save = preload("res://scripts/world/world_save.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const Rules = preload("res://scripts/world/frontier_threats.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")

var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)
	return ok

func wait_chunk(world: Node, coord: Vector2i) -> Object:
	for i in range(600):
		var chunk: Object = world.call("chunk_data", coord)
		if chunk != null:
			return chunk
		await create_timer(0.015).timeout
	return null

func digest(chunk: Object) -> String:
	return JSON.stringify(chunk.serialize()).sha256_text()

func kill(world: Node, chunk: Object, source: Dictionary, enabled: bool) -> Dictionary:
	var ledger: Object = world.get("colony")
	var hash := digest(chunk)
	var n: int = chunk.plant_history_events.size()
	var corruption_before: int = chunk.corruption.count(1)
	check(ledger.introduce_monster(source.duplicate(true)), "real monster introduced")
	var result: Dictionary = ledger.damage_monster(source.id, Rules.MONSTER_HP, Callable(world, "_corrupt_monster_death"))
	var record: Dictionary = ledger.monster_record(source.id)
	check(result.get("dead", false) and record.get("hp", -1) == 0, "real monster died")
	check((digest(chunk) != hash) == enabled, "only ON edits real resident chunk")
	check((chunk.corruption.count(1) > corruption_before) == enabled, "only ON adds corruption cells")
	check((chunk.plant_history_events.size() > n) == enabled, "only ON appends real plant history")
	return record

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _menu() -> bool:
	if not check(change_scene_to_file(MENU) == OK, "real main menu scene loads"):
		return false
	await _frames(5)
	return check(is_instance_valid(current_scene) and current_scene.find_child("ModsButton", true, false) != null, "MOD manager gate enabled")

func _click(id: String) -> bool:
	var item := current_scene.find_child(id, true, false) as BaseButton
	if not check(is_instance_valid(item) and item.is_visible_in_tree(), "visible button: " + id):
		return false
	item.grab_focus()
	if not check(item.has_focus(), "focus: " + id):
		return false
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ENTER
		event.pressed = down
		root.push_input(event, true)
	await _frames(3)
	return true


func run() -> void:
	var home := OS.get_environment("XDG_DATA_HOME").simplify_path()
	if not home.get_file().begins_with("uf-corruption-menu-test.") 			or not ProjectSettings.globalize_path("user://").begins_with(home + "/"):
		push_error("Use isolated XDG_DATA_HOME basename uf-corruption-menu-test.*")
		quit(2)
		return
	TranslationServer.set_locale("zh_CN")
	root.size = Vector2i(1280, 720)
	var reload := "--reload" in OS.get_cmdline_user_args()
	var legacy_write := "--legacy-write" in OS.get_cmdline_user_args()
	if not reload and (Save.new("colony_1").has_save_file() or Save.new("colony_2").has_save_file()):
		quit(2)
		return
	var source: Dictionary = {}
	for x in range(10, 30):
		for y in range(10, 30):
			source = Rules.candidate(Vector2i(x, y))
			if not source.is_empty():
				break
		if not source.is_empty():
			break
	var coord := Coords.world_to_chunk(Vector2i(source.get("x", 0), source.get("y", 0)))

	var baseline := Generator.generate(coord, Coords.SEED)
	var death_tile := Vector2i(-1, -1)
	for y in range(3, 29):
		for x in range(3, 29):
			if baseline.corruption[y * Coords.CHUNK_SIZE + x] == 0:
				death_tile = Vector2i(x, y)
				break
		if death_tile.x >= 0:
			break
	if death_tile.x < 0:
		check(false, "fixture needs a naturally clean cell in a corrupt chunk")
		quit(1)
		return
	death_tile += Coords.chunk_to_world_origin(coord)
	source["x"] = death_tile.x
	source["y"] = death_tile.y
	var off_record: Dictionary = {}
	for index in (range(1, 2) if legacy_write else (range(1, 4) if reload else range(1, 3))):
		var enabled: bool = index != 1
		var slot := "colony_%d" % index
		var old: bool = index == 3
		if not await _menu():
			break
		if legacy_write:
			if not await _click("ModsButton") or not await _click("Mod_uf_fog_of_war") 					or not await _click("Mod_fixture--workrate") or not await _click("Apply"):
				break
		elif not reload:
			if not await _click("ModsButton"):
				break
			var button := current_scene.find_child("Mod_uf--corruption", true, false) as CheckBox
			if not check(button != null and button.button_pressed and button.text == "腐化", "official localized corruption row defaults ON"):
				break
			var detail := current_scene.find_child("Mod_uf--corruption_Detail", true, false) as Label
			check(detail != null and detail.text.contains("官方 MOD"), "registered option is not mislabeled community")
			# Exercise the real checkbox in BOTH modes: select OFF, then restore ON only in the ON run.
			if not await _click("Mod_uf--corruption"):
				break
			if enabled and not await _click("Mod_uf--corruption"):
				break
			if not await _click("Apply"):
				break
		var file := Save.new(slot)
		var previous_hash := FileAccess.get_sha256(file.save_path()) if reload else ""
		if not await _click("ColoniesButton") or not await _click("Load_" + slot if reload else "CreateColony"):
			break
		for i in range(480):
			await process_frame
			if is_instance_valid(current_scene) and current_scene.has_method("session_slot"):
				break
		var world := current_scene
		if not check(is_instance_valid(world) and world.has_method("session_slot"), "real ColonyWorld entry " + slot):
			break
		if not check(not world.load_failed() and world.session_slot() == slot, "active target " + slot):
			break
		if legacy_write:
			check(world.player_save().ok, "old codec saves playable colony")
			var original: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file.save_path()))
			check(original.version == 5 and original.official_mods.version == 2
				and not original.official_mods.enabled["uf.fog_of_war"]
				and original.official_mods.digests.has("fixture.workrate"), "old codec produces exact legacy envelope")
			break
		world.disable_camera_follow()
		world.get_node("Camera2D").position = Vector2(Coords.chunk_to_world_origin(coord) * Coords.TILE_SIZE)
		var loaded := file.load_world() if reload else {}
		if old:
			var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file.save_path()))
			var runtime: Dictionary = world.get("_session").get_bound_rules()
			check(raw.version == 5 and raw.official_mods.version == 2 and not raw.official_mods.enabled.has("uf.corruption"),
				"actual old v5 envelope has no corruption field")
			check(runtime.enabled["uf.corruption"] and not runtime.enabled["uf.fog_of_war"] and runtime.visibility.is_empty(),
				"legacy starts historical corruption ON and fog stays OFF")
			check(runtime.digests == raw.official_mods.digests and runtime.payload.versions["fixture.workrate"] == raw.official_mods.versions["fixture.workrate"],
				"legacy loaded package fingerprint and pin unchanged")
		var chunk: Object = await wait_chunk(world, coord)
		if chunk == null:
			check(false, "naturally streamed resident chunk")
			break
		var count: int = chunk.corruption.count(1)
		print("CORRUPTION slot=", slot, " reload=", reload, " resident_cells=", count)
		check((count > 0) == enabled, "natural corruption follows menu selection")
		var before: int = chunk.plant_history_events.size()
		if not reload:
			var record := kill(world, chunk, source, enabled)
			print("DEATH slot=", slot, " corrupt_cells_delta=", int(chunk.corruption.count(1)) - count,
				" history_delta=", int(chunk.plant_history_events.size()) - before, " hp=", record.get("hp"))
			if not enabled:
				off_record = record
			else:
				check(record == off_record, "identical death ledger")
			check(world.player_save().ok, "actual player save " + slot)
			loaded = file.load_world()
		elif not old:
			var record: Dictionary = world.get("colony").monster_record(source.id)
			check(record.get("hp", -1) == 0, "real death ledger persists " + slot)
			var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file.save_path()))
			var page: Dictionary = raw.plant_history_archive_manifest.chunks.get(Coords.chunk_key(coord), {})
			check(int(page.get("count", 0)) == (17 if enabled else 0), "archived death history persists only when enabled")
			print("ARCHIVE slot=", slot, " count=", int(page.get("count", 0)))
			check(count == (109 if enabled else 0), "reloaded corruption exactly includes all 17 death cells only when enabled")
		var rules: Dictionary = loaded.get("official_mod_rules", {})
		check(loaded.get("ok", false) and rules.get("enabled", {}).get("uf.corruption") == enabled,
			"disk snapshot honors menu selection")
		if reload:
			check(previous_hash != "" and previous_hash == FileAccess.get_sha256(file.save_path()), "reopen does not rewrite " + slot)
	print("Corruption Menu: %d/%d" % [checks - failures, checks])
	quit(0 if failures == 0 else 1)
