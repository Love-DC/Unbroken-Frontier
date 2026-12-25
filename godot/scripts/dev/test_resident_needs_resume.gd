extends SceneTree
## Official-menu resident acceptance at actual player 3x. Reach the grove by
## ordinary orders; the two facilities and pantry stock are controlled fixture
## setup. No health, need, resident position or task is injected after setup.
## Godot 4.7.2 Linux command from the repo root:
## XDG_DATA_HOME=$(mktemp -d /tmp/uf-rest-forage.XXXXXXXX) godot --headless \
##  --path godot --script res://scripts/dev/test_resident_needs_resume.gd
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, detail: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", detail)
	return ok

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func click(point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion, true)
	await frames(3)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.position = point
		e.global_position = point
		e.pressed = down
		root.push_input(e, true)
		await frames(3)

func click_button(name: String) -> bool:
	var button := current_scene.find_child(name, true, false) as BaseButton
	if not ck(button != null and button.is_visible_in_tree(), "formal menu button " + name):
		return false
	await click(button.get_global_rect().get_center())
	return true

func isolated_rendered_profile() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() in ["X11", "headless"] and Guard.exact_home("uf-rest-forage.") != ""
	if DisplayServer.get_name() != "Windows":
		return false
	# The Windows CI runner creates and supplies a fresh directory explicitly.
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_REST_FORAGE_PROFILE").replace("\\", "/").trim_suffix("/")
	var name := home.get_file()
	var suffix := name.trim_prefix("uf-ci-rest-forage-")
	if home.is_empty() or home != requested or not home.is_absolute_path() \
			or home != home.simplify_path() or not name.begins_with("uf-ci-rest-forage-") \
			or suffix.length() != 32 or not suffix.is_valid_hex_number(false):
		return false
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func toggle_forage(hud: Node, enabled: bool) -> bool:
	var policy: Object = current_scene.get("work_settings")
	if bool(policy.get("emergency_foraging")) == enabled:
		return true
	hud.call("toggle_roster")
	hud.call("press_roster_key", KEY_Y, false)
	hud.call("toggle_roster")
	return bool(policy.get("emergency_foraging")) == enabled

func run() -> void:
	if not isolated_rendered_profile() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	root.size = Vector2i(1280, 720)
	change_scene_to_file(MENU)
	await frames(18)
	if not await click_button("ColoniesButton") or not await click_button("CreateColony"):
		finish()
		return
	for _i in 200:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var world := current_scene
	if not ck(world != null and world.has_method("session_slot") and not world.load_failed(), "official menu loads an isolated colony"):
		finish()
		return
	var actors: Array = world.colonist_ids()
	ck(actors.size() == 2 and world.building_ids().is_empty() and world.simulation_time() < 60.0,
		"fresh colony with two founders and no injected buildings")
	var colony: Object = world.colony_object()
	var hud := world.get_node("HUD")
	if hud.guide_visible():
		hud.dismiss_guide()
	ck(world.set_player_simulation_speed(3.0), "uses player 3x setting")
	ck(is_equal_approx(world.player_simulation_speed(), 3.0), "uses normal player 3x confirmed")
	ck(toggle_forage(hud, true), "ordinary starter emergency gathering remains enabled")
	var actor := str(actors[0])
	var worker: Node = world.get_node("Colonists").get_child(0)
	world.select_colonist(0)
	var loc = preload("res://scripts/world/exploration_state.gd")
	for point in [Vector2i(-3, 3), Vector2i(-6, 7), Vector2i(-7, 10)]:
		if not ck(world.command_selected_move(loc.tile_center_world(point)), "natural approach toward mature timber"):
			finish()
			return
		var until := Time.get_ticks_msec() + 35000
		while worker.call("world_tile") != point and Time.get_ticks_msec() < until:
			await process_frame
		if not ck(worker.call("world_tile") == point, "scout actually reaches grove"):
			finish()
			return
	var start: Vector2i = worker.call("world_tile")
	var mem = preload("res://scripts/world/exploration_state.gd")
	var bed := ""
	var pantry := ""
	world.set_simulation_paused(true)
	for r in range(1, 6):
		for x in range(-r, r + 1):
			for y in range(-r, r + 1):
				var here := start + Vector2i(x, y)
				if bed.is_empty():
					bed = str(world.place_building("wood_bed", here).get("id", ""))
				if not bed.is_empty() and pantry.is_empty():
					pantry = str(world.place_building("wood_food_bin", here).get("id", ""))
				if not bed.is_empty() and not pantry.is_empty():
					break
			if not bed.is_empty() and not pantry.is_empty():
				break
		if not bed.is_empty() and not pantry.is_empty():
			break
	if not ck(not bed.is_empty() and not pantry.is_empty(), "controlled reachable bed and pantry"):
		finish()
		return
	colony.call("add_storage", pantry, "food.meal", 12)
	if not ck(int(colony.call("storage_total", pantry, "food.meal")) == 12, "controlled stocked meals; no need values changed"):
		finish()
		return
	world.debug_split_profiles()
	for id: String in actors:
		for job in ["construction", "hauling", "production", "foraging", "chopping", "mining"]:
			world.set_work_priority(id, job, 1 if id == actor and job == "chopping" else 0)
	world.get("fog").call("refresh_visible")
	var eligible := 0
	for key in world.get("fog").state.visible_keys():
		var tile: Vector2i = mem.tile_from_key(key)
		var info: Dictionary = world.tree_info(tile)
		if info.get("mature", false) and not info.get("corrupted", true):
			eligible += world.mark_timber_rect(tile, tile, false)
	if not ck(eligible > 0, "natural trees designated"):
		finish()
		return
	world.set_simulation_paused(false)
	var ate := false
	var rested := false
	var finished_rest := false
	var chopping_before := false
	var resumed := false
	var begin_rest := 0.0
	var previous_food := float(colony.call("food_value", actor))
	var previous_stock := 12
	var deadline := Time.get_ticks_msec() + 600000
	var next_report := Time.get_ticks_msec() + 12000
	var no_stale_chop_claim := true
	while Time.get_ticks_msec() < deadline:
		var energy: Dictionary = world.energy_state(actor)
		var food := float(colony.call("food_value", actor))
		var stock := int(colony.call("storage_total", pantry, "food.meal"))
		var chopping := str(worker.get("work_kind")) == "chop"
		if Time.get_ticks_msec() >= next_report:
			print("RESIDENT_NEEDS_TRACE sim=", world.simulation_time(), " food=", food, " energy=", energy, " meals=", stock)
			next_report += 12000
		if bool(energy.resting) or str(worker.get("work_kind")) == "eat":
			var claims: Dictionary = world.work_claims()
			for key in claims:
				if str(key).begins_with("chop:") and str(claims.get(key)) == actor:
					no_stale_chop_claim = false
		if not ate and food > previous_food + 0.5 and stock < 12:
			ate = true
			print("RESIDENT_RECOVERY food ", previous_food, " -> ", food, ", pantry stock ", previous_stock, " -> ", stock)
		if not ate and chopping:
			chopping_before = true
		if ate and not rested and bool(energy.resting):
			rested = true
			begin_rest = float(energy.energy)
			print("RESIDENT_RECOVERY sleep, in_bed=", energy.in_bed, ", energy ", begin_rest)
		if rested and not bool(energy.resting) and float(energy.energy) >= begin_rest + 20.0:
			finished_rest = true
		if finished_rest and chopping:
			resumed = true
			break
		previous_food = food
		previous_stock = stock
		await process_frame
	world.set_simulation_paused(true)
	ck(chopping_before, "real work before hunger and rest")
	ck(ate, "resident independently fetches and consumes real food")
	ck(rested, "resident automatically sleeps after food (bed or ground per existing rules)")
	ck(finished_rest, "automatic sleep restores energy and ends")
	ck(resumed, "resident autonomously resumes eligible chopping")
	ck(no_stale_chop_claim, "resident does not retain concurrent timber ownership while eating/resting")
	print("RESIDENT_RECOVERY ending state ", world.energy_state(actor), " food=", colony.call("food_value", actor), " stock=", previous_stock)
	finish()

func finish() -> void:
	Engine.time_scale = 1.0
	RenderingServer.set_render_loop_enabled(true)
	await frames(60)
	print("UF_RESIDENT_NEEDS_RESUME %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)
