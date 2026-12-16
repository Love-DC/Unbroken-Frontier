extends SceneTree

## Controlled dining fixture with real F5 and a fresh process for Continue.
## Run rendered Linux or Windows with the project's Godot version.
## On Windows, set process APPDATA to a new temporary directory named
## uf-dining-restart-<unique>; use that same directory for both invocations.
## On Linux use one fresh profile:
##   export XDG_DATA_HOME="$(mktemp -d /tmp/uf-dining-restart-XXXXXX)"
##   godot --path godot --script res://scripts/dev/test_dining_save_restart.gd -- --uf-dining-create
##   godot --path godot --script res://scripts/dev/test_dining_save_restart.gd -- --uf-dining-reload
## Furniture, source berry and needs are set up deliberately to reach the moment
## between pickup and eating; after Continue, production systems consume it.
const Memory = preload("res://scripts/world/exploration_state.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const SAVE := "user://saves/default/world.json"
const WITNESS := "user://dining-save-restart-witness.json"
const BERRY := "food.berry"
const PILE := Vector2i(4,3)
var checks := 0
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var reload := args == PackedStringArray(["--uf-dining-reload"])
	var create := args == PackedStringArray(["--uf-dining-create"])
	var host := OS.get_name()
	var profile_var := "APPDATA" if host == "Windows" else "XDG_DATA_HOME"
	var profile := OS.get_environment(profile_var).replace("\\", "/").simplify_path()
	var actual := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path()
	if host == "Windows":
		profile = profile.to_lower()
		actual = actual.to_lower()
	if host not in ["Linux", "Windows"] or DisplayServer.get_name() == "headless" or not (reload or create) \
			or not profile.is_absolute_path() or not profile.get_file().begins_with("uf-dining-restart-") \
			or not actual.begins_with(profile + "/") or FileAccess.file_exists(SAVE) != reload \
			or FileAccess.file_exists(WITNESS) != reload \
			or (create and DirAccess.dir_exists_absolute(actual.path_join("saves"))):
		printerr("[DINING_RESTART_FAILED] requires correct isolated rendered create/reload profile")
		quit(2)
		return
	if not _check(change_scene_to_file(MENU) == OK, "official menu entry"):
		_finish(reload)
		return
	for frame in 6:
		await process_frame
	var start := current_scene.get_node_or_null("%NewGameButton") as Button
	if not _check(start != null and start.is_visible_in_tree(), "real start/continue button"):
		_finish(reload)
		return
	await _click(start.get_global_rect().get_center())
	if not _check(await _wait(func(): return current_scene != null and current_scene.name == "ColonyWorld", 45), "actual colony enters"):
		_finish(reload)
		return
	var world := current_scene
	if not _check(await _wait(func(): return world.call("colony_object") != null, 30)
			and str(world.call("session_slot")) == "default", "live default colony"):
		_finish(reload)
		return
	world.set_process(false)
	if reload:
		await _dining_read(world)
	else:
		await _dining_write(world)
	_finish(reload)

func _click(point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion, true)
	await process_frame
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = button
		event.pressed = pressed
		if pressed:
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		root.push_input(event, true)
		await process_frame

func _key(code: int) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		Input.parse_input_event(event)
		await process_frame

func _wait(predicate: Callable, seconds: int) -> bool:
	var deadline := Time.get_ticks_msec() + seconds * 1000
	var report := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		if predicate.call():
			return true
		var now := Time.get_ticks_msec()
		if now >= report and current_scene != null and current_scene.has_method("work_report"):
			print("[DINING_RESTART_PROGRESS] sim=", current_scene.call("simulation_time"),
				" speed=", current_scene.call("player_simulation_speed"), " frame=", Engine.get_process_frames(),
				" work=", current_scene.call("work_report"))
			report = now + 15000
		await process_frame
	return false

func _check(ok: bool, label: String, detail: String = "") -> bool:
	checks += 1
	if ok:
		print("[DINING_RESTART_PASS] ", label, " ", detail)
	else:
		failures += 1
		printerr("[DINING_RESTART_FAILED] ", label, " ", detail)
	return ok

func _finish(reload: bool) -> void:
	print("[DINING_RESTART_RESULT] phase=", "reload" if reload else "create",
		" passed=", checks - failures, " total=", checks, " failed=", failures)
	quit(0 if checks == 11 and failures == 0 else 1)



func _dining_write(world: Node) -> void:
	if not _check(await _wait(func(): return world.call("chunk_data", Vector2i.ZERO) != null, 30), "fixture chunk active"):
		return
	world.call("debug_reset_work_state")
	world.call("set_simulation_paused", false)
	world.call("set_emergency_foraging", false)
	var data: Object = world.call("chunk_data", Vector2i.ZERO)
	var generator := preload("res://scripts/world/chunk_generator.gd")
	for x in range(2,8):
		for y in range(2,6):
			var p := Vector2i(x,y)
			data.call("set_tile", p, generator.TERRAIN_GRASS)
			world.call("debug_set_tree", p, 0, 0)
			world.call("debug_set_plant", p, 0, 0.0, false)
			world.call("debug_set_surface_ore", p, 0, 0)
	world.call("teleport_colonist", 0, Memory.tile_center_world(Vector2i(3,3)))
	world.call("teleport_colonist", 1, Memory.tile_center_world(Vector2i(3,5)))
	var chair: Dictionary = world.call("place_building", "wood_chair", Vector2i(6,3))
	var table: Dictionary = world.call("place_building", "wood_table", Vector2i(6,4))
	if not _check(bool(chair.get("ok", false)) and bool(table.get("ok", false)), "controlled chair and table", str([chair,table])):
		return
	var fog: Object = world.get("fog")
	fog.call("refresh_visible")
	if not _check(int(world.call("ground_item_count", PILE, BERRY)) == 0, "isolated pile initially empty"):
		return
	world.call("debug_add_ground_items", PILE, BERRY, 1)
	var id: String = str(world.call("colonist_ids")[0])
	var actor: Node = world.get_node("Colonists").get_child(0)
	var ledger: Object = world.call("colony_object")
	world.call("set_colonist_work_period", 0, 0.5)
	world.call("debug_set_energy", id, 40.0)
	world.call("debug_set_food", id, 20.0)
	actor.call("start_rest")
	var target: Dictionary = {}
	var cargo: Dictionary = {}
	for step in 400:
		world.call("_advance_simulation", 0.10)
		target = (world.call("food_state", id) as Dictionary).get("target", {})
		cargo = ledger.call("cargo_of", id)
		if bool(target.get("dining", false)) and bool(target.get("resume_rest", false)) and bool(actor.get("has_move_target")) and int(cargo.get("count", 0)) == 1:
			break
	var food := float(ledger.call("food_value", id))
	var old_key := str(target.get("key", ""))
	if not _check(old_key.begins_with("eat:chair:") and bool(target.get("resume_rest", false)) and bool(actor.get("has_move_target")), "actual claimed dining trip in progress", str(target)):
		return
	if not _check(int(cargo.get("count", 0)) == 1 and str(cargo.get("item_type_id", "")) == BERRY and food < 25.0 and int(world.call("ground_item_count", PILE, BERRY)) == 0 and world.call("debug_claim_owner", old_key) == id, "exactly one uneaten carried berry, ground empty, chair claimed", str(cargo)):
		return
	await _key(KEY_F5)
	if not _check(await _wait(func(): return FileAccess.file_exists(SAVE), 20), "real F5 wrote default save"):
		return
	var w := FileAccess.open(WITNESS, FileAccess.WRITE)
	if not _check(w != null, "private witness"):
		return
	w.store_string(JSON.stringify({"id":id,"key":old_key,"food":food,"pid":OS.get_process_id(),"sha":FileAccess.get_sha256(SAVE),"cargo_id":cargo.get("cargo_id", "")}))
	w.close()

func _dining_read(world: Node) -> void:
	var w: Variant = JSON.parse_string(FileAccess.get_file_as_string(WITNESS))
	var loaded: Variant = world.get("session_autoload_result")
	if not _check(w is Dictionary and int(w.pid) != OS.get_process_id() and loaded is Dictionary and bool(loaded.get("ok", false)), "independent process loaded via the actual Continue"):
		return
	var id := str(w.id)
	var old_key := str(w.key)
	var ledger: Object = world.call("colony_object")
	var actor: Node = world.get_node("Colonists").get_child(0)
	var cargo: Dictionary = ledger.call("cargo_of", id)
	var target: Dictionary = (world.call("food_state", id) as Dictionary).get("target", {})
	if not _check(int(cargo.get("count", 0)) == 1 and str(cargo.get("item_type_id", "")) == BERRY and str(cargo.get("cargo_id", "")) == str(w.cargo_id), "same single uneaten carried berry after Continue", str(cargo)):
		return
	if not _check(world.call("debug_claim_owner", old_key) == "" and str(target.get("key", "")) != old_key and not bool(target.get("resume_rest", false)), "no stale chair claim or transient resume marker", str(target)):
		return
	if not _check(await _wait(func(): return int(world.call("ground_item_count", PILE, BERRY)) >= 0, 30), "source chunk fully resident before asserting conservation"):
		return
	var saw_carried := str(target.get("key", "")) == "eat:carried:" + id
	var ate := false
	for step in 600:
		world.call("_advance_simulation", 0.05)
		target = (world.call("food_state", id) as Dictionary).get("target", {})
		if str(target.get("key", "")) == "eat:carried:" + id and not bool(target.get("resume_rest", false)):
			saw_carried = true
		if (ledger.call("cargo_of", id) as Dictionary).is_empty() and float(ledger.call("food_value", id)) > float(w.food) + 24.0:
			ate = true
			break
	_check(saw_carried and ate and float(ledger.call("food_value", id)) <= float(w.food) + 25.0, "ate the carried berry exactly once", str([w.food, ledger.call("food_value", id), target]))
	_check(not bool(actor.get("is_resting")) and world.call("debug_claim_owner", old_key) == "", "no phantom rest or original chair reservation")
	var at_source := int(world.call("ground_item_count", PILE, BERRY))
	var sha := FileAccess.get_sha256(SAVE)
	_check(at_source == 0 and sha == str(w.sha), "no duplicate source berry; save not rewritten", str([at_source, sha, w.sha]))
