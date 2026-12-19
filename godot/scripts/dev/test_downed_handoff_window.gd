extends SceneTree

## One real shared bill, two actors, and one controlled non-lethal hit.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Settings := preload("res://scripts/world/work_settings.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var game: Node
var hud: Node
var total := 0
var passed := 0


func _initialize() -> void:
	run.call_deferred()


func frames(n: int) -> void:
	for _i in n:
		await process_frame


func ck(value: bool, label: String) -> bool:
	total += 1
	if value:
		passed += 1
	print("DOWNED_HANDOFF %s %s" % ["PASS" if value else "FAIL", label])
	return value


func finish() -> void:
	print("UF_DOWNED_HANDOFF passed=%d total=%d" % [passed, total])
	quit(0 if total == 6 and passed == total else 1)


func click_node(name: String, tree: Node) -> bool:
	var target := tree.find_child(name, true, false) as Button
	if target == null or not target.is_visible_in_tree() or target.disabled:
		return false
	var pos := target.get_global_rect().get_center()
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event, true)
		await process_frame
	return true


func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func point(tile: Vector2i) -> Vector2:
	return root.get_canvas_transform() * World.tile_center_world(tile)


func mouse(pos: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, additive: bool = false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	root.push_input(motion, true)
	await process_frame
	for held in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = which
		event.shift_pressed = additive
		event.button_mask = (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if held else 0
		event.pressed = held
		root.push_input(event, true)
		await process_frame


func choose_actor(actor: Node2D, id: String) -> bool:
	game.call("debug_move_camera", actor.global_position)
	await frames(8)
	await mouse(root.get_canvas_transform() * actor.global_position)
	return str(game.call("selected_colonist_id")) == id


func open_site(tile: Vector2i) -> Array:
	game.call("debug_move_camera", World.tile_center_world(tile))
	await frames(8)
	await mouse(point(tile), MOUSE_BUTTON_RIGHT)
	return hud.call("context_menu_actions")


func row_index(rows: Array, action: String) -> int:
	for i in rows.size():
		if str(rows[i].get("id", "")) == action:
			return i
	return -1


func click_row(i: int) -> void:
	await mouse((hud.call("context_menu_row_rect", i) as Rect2).get_center())


func exact_window() -> bool:
	if OS.get_name() != "Windows":
		return DisplayServer.get_name() == "X11" and Guard.exact_home("uf-downed-handoff.") != ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	return DisplayServer.get_name() == "Windows" and DisplayServer.window_get_size() == Vector2i(900, 600) \
		and home.is_absolute_path() and home == home.simplify_path() \
		and home.to_lower() == requested.to_lower() and home.get_file().begins_with("uf-downed-handoff-") \
		and app.to_lower() == home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower()


func build_fixture(origin: Vector2i, colony: Object, offsets: Array, type_id: String) -> Dictionary:
	if not bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	var chosen: Dictionary = game.call("choose_building", type_id)
	if not bool(chosen.get("ok", false)):
		return {}
	for offset in offsets:
		var tile := origin + Vector2i(offset)
		if not bool((game.call("blueprint_preview_at", tile) as Dictionary).get("valid", false)):
			continue
		var placed: Dictionary = game.call("place_blueprint_at", tile)
		if not bool(placed.get("ok", false)):
			continue
		var site := str(placed.get("id", ""))
		var ledger: Dictionary = game.call("building_bill", site)
		for item in ledger:
			colony.call("deliver_material", site, item, int(ledger[item]))
		colony.call("advance_construction", site, 1000.0)
		if not bool(game.call("is_building_complete", site)):
			return {}
		return {"site": site, "tile": tile}
	return {}

const Save := preload("res://scripts/world/world_save.gd")
const BERRY := "food.berry"
const MEAL := "food.meal"


func run() -> void:
	if not exact_window() or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file(MENU) != OK:
		finish()
		return
	await frames(30)
	if not await click_node("ColoniesButton", current_scene):
		finish()
		return
	await frames(8)
	if not await click_node("CreateColony", current_scene):
		finish()
		return
	for frame in 250:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot"):
		finish()
		return
	hud = game.get_node("HUD")
	await frames(120)
	game.call("set_simulation_paused", true)
	hud.call("dismiss_guide")
	TranslationServer.set_locale("en")
	var ids: Array = game.call("_living_ids")
	if ids.size() != 2:
		finish()
		return
	var id := str(ids[0])
	var other_id := str(ids[1])
	var worker: Node2D = game.call("_colonist_by_id", id)
	var other: Node2D = game.call("_colonist_by_id", other_id)
	var here: Vector2i = worker.call("world_tile")
	var colony: Object = game.call("colony_object")
	var stove := build_fixture(here, colony, [Vector2i(2,-1), Vector2i(-3,0), Vector2i(1,2), Vector2i(-2,-2)], Buildings.TYPE_WOOD_COOKSTOVE)
	if bool((game.call("architect_status") as Dictionary).get("active", false)):
		game.call("toggle_architect")
	if stove.is_empty():
		finish()
		return
	var stove_id := str(stove.site)
	var profile: Dictionary = game.call("duplicate_work_profile", game.call("work_profile_of", other_id))
	if not profile.get("ok", false) or not bool(game.call("assign_work_profile", [other_id], profile.id).get("ok", false)):
		finish()
		return
	for worker_id: String in ids:
		for job: String in Settings.KNOWN_JOBS:
			game.call("set_work_priority", worker_id, job, 1 if worker_id == id and job == Settings.JOB_PRODUCTION else 0)
		var node: Node2D = game.call("_colonist_by_id", worker_id)
		game.call("_release_auto", node)
		node.call("stop")
		if not bool(colony.call("add_cargo", worker_id, BERRY, 1).get("ok", false)):
			finish()
			return
	var original_cargo: Dictionary = (colony.call("cargo_of", id) as Dictionary).duplicate(true)
	var rows := await open_site(stove.tile)
	var row := row_index(rows, "production_1")
	if row < 0:
		finish()
		return
	await click_row(row)
	var claim := "produce:" + stove_id
	game.call("set_simulation_paused", false)
	for frame in 700:
		if str((game.call("work_claims") as Dictionary).get(claim, "")) == id \
				and str(worker.get("work_kind")) == "produce":
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not ck(str((game.call("work_claims") as Dictionary).get(claim, "")) == id \
			and bool(colony.call("production_enabled", stove_id)) and int(colony.call("production_remaining", stove_id)) == 1,
			"real right-click starts a shared bill and ordinary dispatch gives it to the original cook"):
		finish()
		return
	var damage := float(game.call("apply_colonist_damage", id, 80.045))
	var health: Dictionary = game.call("health_state", id)
	if not ck(damage > 0.0 and health.alive and health.downed and float(health.health) > 0.0 \
			and not bool(worker.get("has_work_target")) and not bool(worker.get("has_move_target"))
			and not (game.call("work_claims") as Dictionary).has(claim)
			and int(colony.call("production_remaining", stove_id)) == 1 and colony.call("cargo_of", id) == original_cargo,
			"only the hit living cook collapses and immediately releases the bill without losing either the order or cargo"):
		finish()
		return
	if not await choose_actor(worker, id):
		finish()
		return
	var card := hud.find_child("ColonistCard", true, false) as Label
	for frame in 35:
		if card != null and card.is_visible_in_tree() and card.text.contains("Downed: cannot work"):
			break
		await process_frame
	if not ck(card != null and card.is_visible_in_tree() and card.text.contains("Downed: cannot work") \
			and bool(worker.call("visual_state").get("downed_pose", false))
			and not bool(game.call("command_selected_move", World.tile_center_world(here + Vector2i.RIGHT))),
			"the real selected card and sprite expose incapacitation and a walk command cannot be assigned"):
		finish()
		return
	await key(KEY_F5)
	for frame in 80:
		if bool(game.call("last_save_ok")):
			break
		await process_frame
	var file := Save.new(str(game.call("session_slot")))
	var loaded: Dictionary = file.load_world()
	var decoded: Object = loaded.get("colony_state")
	if not ck(bool(game.call("last_save_ok")) and bool(loaded.get("ok", false)) and is_instance_valid(decoded)
			and bool(decoded.call("is_alive", id)) and bool(decoded.call("is_downed", id))
			and decoded.call("cargo_of", id) == original_cargo and int(decoded.call("production_remaining", stove_id)) == 1,
			"ordinary F5 and the real save decoder reconstruct downed status, shared order and carried stock"):
		finish()
		return
	game.call("set_work_priority", other_id, Settings.JOB_PRODUCTION, 1)
	game.call("set_simulation_paused", false)
	var changed_owner := false
	for frame in 1900:
		var claims: Dictionary = game.call("work_claims")
		changed_owner = changed_owner or (str(claims.get(claim, "")) == other_id and str(other.get("work_kind")) == "produce")
		if int(colony.call("production_remaining", stove_id)) == 0:
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var output := 0
	var stove_tile: Vector2i = stove.tile
	for y in range(-2, 4):
		for x in range(-2, 4):
			output += int(game.call("ground_item_count", stove_tile + Vector2i(x,y), MEAL))
	if not ck(changed_owner and int(colony.call("production_remaining", stove_id)) == 0 and output == 1 \
			and (colony.call("cargo_of", other_id) as Dictionary).is_empty() and colony.call("cargo_of", id) == original_cargo,
			"a different eligible worker actually makes the single shared meal with their own berry"):
		finish()
		return
	game.call("set_simulation_paused", false)
	for frame in 4200:
		if not bool(worker.get("downed")) and not bool(worker.get("incapacitated")):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var later: Dictionary = game.call("health_state", id)
	ck(later.alive and not later.downed and not later.incapacitated and float(later.health) > float(health.health) \
		and not bool(worker.get("has_work_target")) and not (game.call("work_claims") as Dictionary).has(claim)
		and colony.call("cargo_of", id) == original_cargo,
		"real fed in-place recovery stands the resident up without restarting the already cancelled task")
	finish()
