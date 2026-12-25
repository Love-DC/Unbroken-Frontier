extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const MARKER_META := "user://draft-qa-marker.json"
var game: Node
var hud: Node
var passed := 0
var total := 0

func _initialize() -> void:
	run.call_deferred()

func frames(n: int) -> void:
	for i in n:
		await process_frame

func check(ok: bool, label: String) -> bool:
	total += 1
	passed += int(ok)
	print("UF_DRAFT ", "PASS " if ok else "FAIL ", label)
	return ok

func finish(expected: int) -> void:
	print("UF_DRAFT ",passed,"/",total," viewport=",root.size)
	quit(0 if passed == total and total == expected else 1)

func tap(at: Vector2) -> void:
	for down in [true, false]:
		var event := InputEventScreenTouch.new()
		event.index = 0
		event.position = at
		event.pressed = down
		event.window_id = root.get_window_id()
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		await frames(2)
	await frames(5)

func button(parent: Node, id: String) -> Button:
	return parent.find_child(id,true,false) as Button if is_instance_valid(parent) else null

func press(parent: Node, id: String) -> bool:
	var b := button(parent,id)
	if not is_instance_valid(b) or not b.is_visible_in_tree() or b.disabled:
		print("UF_DRAFT no visible enabled ", id)
		return false
	var bounds := b.get_global_rect()
	if not root.get_visible_rect().encloses(bounds):
		print("UF_DRAFT offscreen ", id, " ", bounds)
		return false
	await tap(bounds.get_center())
	return true

func world_loaded() -> bool:
	for i in 360:
		if current_scene != null and current_scene.has_method("session_slot"):
			game = current_scene
			hud = game.get_node("HUD")
			await frames(20)
			return not game.call("load_failed")
		await process_frame
	return false


func right(at: Vector2) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_RIGHT
		e.pressed = down
		e.position = at
		e.global_position = at
		e.window_id = root.get_window_id()
		Input.parse_input_event(e)
		Input.flush_buffered_events()
		await frames(3)


func swipe(start: Vector2) -> void:
	var e := InputEventScreenTouch.new()
	e.index = 0
	e.position = start
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await frames(2)
	var drag := InputEventScreenDrag.new()
	drag.index = 0
	drag.position = start + Vector2(28, 10)
	drag.relative = drag.position - start
	drag.screen_relative = drag.relative
	Input.parse_input_event(drag)
	Input.flush_buffered_events()
	await frames(2)
	var up := InputEventScreenTouch.new()
	up.index = 0
	up.position = drag.position
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	await frames(4)


func path_state(person: Node) -> Array:
	return [person.get("has_move_target"), person.get("path_goal_tile"), person.get("work_source"), person.get("work_kind")]


func has_action(payload: Dictionary, id: String) -> bool:
	return (payload.get("actions", []) as Array).any(func(x): return x.id == id)


func probe(kind: String, person: Node) -> Dictionary:
	var seen: Dictionary = {}
	for height_fraction: float in [0.45, 0.53, 0.62, 0.70, 0.37]:
		var y := roundi(root.size.y * height_fraction)
		for x in range(roundi(root.size.x * 0.51), roundi(root.size.x * 0.92), 11):
			var at := Vector2(x, y)
			var hit: Dictionary = game.call("world_hit_at_screen", at)
			var tile: Vector2i = hit.get("tile", Vector2i.ZERO)
			if seen.has(tile) or tile == person.call("world_tile") or tile == person.get("path_goal_tile"):
				continue
			if kind == "fog":
				if not has_action(game.call("context_actions_for_target", hit), "explore_frontier"):
					continue
			elif not hit.get("visible", false) or hit.get("kind") != kind \
					or not game.call("is_tile_walkable", tile):
				continue
			else:
				var payload: Dictionary = game.call("context_actions_for_target", hit)
				if kind == "plant" and not has_action(payload, "move_to_tile"):
					continue
				if kind == "tile" and not (payload.actions as Array).is_empty():
					continue
			seen[tile] = true
			await tap(at)
			var inspected: Dictionary = game.call("inspect_target")
			if inspected.get("tile") == tile and inspected.get("kind") == hit.kind:
				return {"at":at, "tile":tile, "kind":hit.kind}
	return {}



func action_button_visible() -> bool:
	var found := button(hud, "InspectActions")
	return is_instance_valid(found) and found.is_visible_in_tree()


func choose_first() -> bool:
	var portraits := hud.get_node("ColonistStripPanel").find_children("ColonistButton*", "Button", true, false)
	return not portraits.is_empty() and await press(hud, str(portraits[0].name))



func selected_person() -> Node:
	var ids: Array = game.call("selected_colonist_ids")
	for actor in game.get_node("Colonists").get_children():
		if ids == [actor.get("stable_id")]:
			return actor
	return null


func mode(actor: Node) -> String:
	return str(game.call("combat_mode", actor.get("stable_id")))


func authority() -> Object:
	return game.call("colony_object")


func fitted_draft_button() -> bool:
	var b := button(hud, "DraftButton")
	return is_instance_valid(b) and b.is_visible_in_tree() and b.size.y >= 44.0 \
		and root.get_visible_rect().encloses(b.get_global_rect())


func stop_or_start_time(paused_now: bool) -> bool:
	if game.call("is_simulation_paused") != paused_now:
		if not await press(hud, "PauseButton"):
			return false
	return game.call("is_simulation_paused") == paused_now


func chosen_move(position: Vector2, desktop: bool) -> bool:
	if desktop:
		await right(position)
		return true
	await tap(position)
	return await press(hud, "InspectActions") and hud.call("context_menu_open") \
		and await press(hud, "Action_move_to_tile")


func place_fixture(kind: String, person: Node) -> Dictionary:
	var at: Vector2i = person.call("world_tile")
	var col := authority()
	for y in range(-6, 7):
		for x in range(-6, 7):
			var tile := at + Vector2i(x, y)
			var visible := true
			for cell in Buildings.footprint_cells(kind, tile):
				visible = visible and game.call("tile_state",cell) == World.VISIBLE
			if visible and col.call("can_place", kind, tile).get("ok", false):
				var placed: Dictionary = col.call("place_building", kind, tile)
				if placed.get("ok", false):
					placed["tile"] = tile
					return placed
	return {}


func game_menu() -> Control:
	return game.get_node("PauseMenuController").get("pause_menu") as Control


func cold_write(person: Node, cargo: Dictionary) -> void:
	var tile: Vector2i = person.call("world_tile")
	var out := FileAccess.open(MARKER_META, FileAccess.WRITE)
	out.store_string(JSON.stringify({"id":person.get("stable_id"), "slot":game.call("session_slot"),
		"x":tile.x,"y":tile.y,"cargo":cargo}))
	out.close()
	if not check(await press(hud, "GameMenuButton") and await press(game_menu(), "SaveReturnButton"),
			"touch saves and exits the fresh colony while still drafted"):
		finish(total)
		return
	for i in 360:
		if is_instance_valid(button(current_scene, "NewGameButton")):
			break
		await process_frame
	var menu_button := button(current_scene, "NewGameButton")
	check(is_instance_valid(menu_button) and "继续殖民地" in menu_button.text, "saved back to an actual Continue menu")
	finish(total)


func cold_read() -> void:
	var record := JSON.parse_string(FileAccess.get_file_as_string(MARKER_META)) as Dictionary
	if not check(not record.is_empty() and await press(current_scene, "NewGameButton"), "separate process taps Continue"):
		finish(total)
		return
	if is_instance_valid(button(current_scene, "Load_" + str(record.slot))):
		if not await press(current_scene, "Load_" + str(record.slot)):
			check(false, "select original save slot")
			finish(total)
			return
	# Inspect the first stable adoption frame. Waiting another 20 live
	# frames can let ordinary work move an undrafted resident off that tile.
	for i in 420:
		if is_instance_valid(current_scene) and current_scene.has_method("session_slot") \
				and not current_scene.call("load_failed") and not current_scene.call("actor_location_restore_pending"):
			game = current_scene
			break
		await process_frame
	if not check(is_instance_valid(game) and game.call("session_slot") == record.slot, "reopened same slot and actor locations"):
		finish(total)
		return
	var actor: Node
	for node in game.get_node("Colonists").get_children():
		if node.get("stable_id") == record.id:
			actor = node
	if not check(is_instance_valid(actor) and mode(actor).is_empty(), "draft is transient in a genuinely new process"):
		finish(total)
		return
	var tile := Vector2i(int(record.x), int(record.y))
	var actual: Dictionary = authority().call("cargo_of", record.id)
	print("UF_DRAFT cold witnesses saved_tile=", tile, " actual_tile=", actor.call("world_tile"),
		" saved_cargo=", record.cargo, " actual_cargo=", actual)
	check(actor.call("world_tile") == tile, "original resident's location is restored")
	check(actual.get("cargo_id") == record.cargo.cargo_id and actual.get("item_type_id") == record.cargo.item_type_id
		and int(actual.get("count", 0)) == int(record.cargo.count), "the exact carried stack survives cold reload")
	finish(total)


func run() -> void:
	var args := OS.get_cmdline_user_args()
	var reopen := "--cold-read" in args
	if FileAccess.get_sha256("res://project.godot") != "932167c374e67786f8f428e8d51916b1f859a58d2a57696084ba9ac1a24af20e" \
			or Guard.exact_home("uf-single-draft.") == "" \
			or (not reopen and (FileAccess.file_exists(MARKER_META) or DirAccess.dir_exists_absolute("user://saves"))):
		quit(2)
		return
	var desktop := "--desktop" in args
	root.size = Vector2i(900, 600) if desktop else Vector2i(844, 390)
	TranslationServer.set_locale("zh_CN")
	change_scene_to_file(MENU)
	await frames(32)
	if reopen:
		await cold_read()
		return
	if not check(await press(current_scene, "ColoniesButton") and await press(current_scene, "CreateColony")
			and await world_loaded(), "new colony from official menu"):
		finish(total)
		return
	if not check(not hud.call("guide_visible") or await press(hud, "GuideStartButton"), "dismiss actual guide"):
		finish(total)
		return
	if not check(await stop_or_start_time(true), "pause simulation through existing visible button"):
		finish(total)
		return
	var portraits := hud.get_node("ColonistStripPanel").find_children("ColonistButton*", "Button", true, false)
	if not check(not portraits.is_empty() and await press(hud, str(portraits[0].name)), "touch a single original resident"):
		finish(total)
		return
	var person := selected_person()
	var other: Node
	for actor in game.get_node("Colonists").get_children():
		if actor != person:
			other = actor
	if not check(is_instance_valid(person) and is_instance_valid(other) and mode(person) != "draft",
			"selecting a resident does not draft either one"):
		finish(total)
		return
	var original_key: Array = InputMap.action_get_events("start_research")
	check(original_key.any(func(e): return e is InputEventKey and (e.physical_keycode == KEY_R or e.keycode == KEY_R)),
		"R stays bound to existing Research")
	if "--baseline" in args:
		check(button(hud, "DraftButton") == null, "old preview genuinely lacks explicit single-resident draft")
		finish(total)
		return
	if not check(fitted_draft_button() and button(hud, "DraftButton").text == "征召", "localized 44px draft button on normal HUD"):
		finish(total)
		return
	var id: String = person.get("stable_id")
	var other_id: String = other.get("stable_id")
	if not check(await press(hud, "DeselectResidentsButton") and button(hud, "DraftButton").disabled
			and mode(person) != "draft", "no resident selected cannot draft"):
		finish(total)
		return
	if not check(await press(hud, str(portraits[0].name)) and selected_person() == person, "reselect same actor"):
		finish(total)
		return
	# Controlled presentation-only selection/recovery eligibility fixtures.
	game.call("toggle_selected_colonist", other_id)
	await frames(20)
	check((game.call("selected_colonist_ids") as Array).size() == 2 and button(hud, "DraftButton").disabled,
		"multiple selected residents never become a draft scope")
	game.call("select_colonist", person.get_index())
	var old_source: String = person.get("work_source")
	person.set("work_source", "chosen_recovery_bed_travel")
	await frames(20)
	check(button(hud, "DraftButton").disabled and mode(person) != "draft", "active recovery is not eligible")
	person.set("work_source", old_source)
	await frames(20)
	# Opening can pause before the first automatic dispatch. Let the real
	# scheduler supply an order, rather than seeding one through test state.
	if not person.get("has_work_target"):
		await stop_or_start_time(false)
		for i in 300:
			if person.get("has_work_target") and person.get("work_source") == "auto":
				break
			await process_frame
		await stop_or_start_time(true)
	var other_before := path_state(other)
	var old_path := path_state(person)
	var added: Dictionary = authority().call("add_cargo", id, Items.ID_WOOD_LOG, 2)
	var cargo: Dictionary = authority().call("cargo_of", id)
	print("UF_DRAFT cargo fixture order=", old_path, " added=", added, " cargo=", cargo)
	if not check(added.get("ok", false) and cargo.get("count") == 2 and (old_path[0] or not old_path[3].is_empty()),
			"controlled cargo fixture while the founder already has a real order"):
		finish(total)
		return
	if not check(await press(hud, "DraftButton") and mode(person) == "draft" and mode(other) != "draft"
			and path_state(other) == other_before and not person.get("has_work_target") and not person.get("has_move_target")
			and authority().call("cargo_of", id) == cargo and button(hud, "DraftButton").text == "解除征召",
			"draft interrupts just the chosen resident, holds in place and keeps the exact carried stack"):
		finish(total)
		return
	if "--urgent" in args:
		authority().call("set_food_value", id, 0.0)
		await stop_or_start_time(false)
		for i in 230:
			if mode(person) != "draft":
				break
			await process_frame
		await stop_or_start_time(true)
		check(mode(person) != "draft" and authority().call("cargo_of", id) == cargo and mode(other) != "draft",
			"existing empty-food emergency leaves draft without dropping cargo or changing the other resident")
		finish(total)
		return
	var blocked := await probe("tile", person)
	if not check(not blocked.is_empty() and await press(hud, "InspectActions") and hud.call("context_menu_open"),
			"open an actual draft movement offer before a controlled obstruction"):
		finish(total)
		return
	var wall: Dictionary = authority().call("place_building", "wood_wall", blocked.tile)
	var hold_before := path_state(person)
	if not check(wall.get("ok", false) and not game.call("is_tile_walkable", blocked.tile)
			and await press(hud, "Action_move_to_tile") and mode(person) == "draft"
			and path_state(person) == hold_before and authority().call("cargo_of", id) == cargo,
			"blocked stale destination does not start a path or drop draft"):
		finish(total)
		return
	var open := await probe("tile", person)
	if not check(not open.is_empty() and await chosen_move(open.at, desktop) and person.get("has_move_target")
			and person.get("path_goal_tile") == open.tile and mode(person) == "draft",
			"explicit reposition commands exact tile and keeps draft in transit"):
		finish(total)
		return
	if not check(await stop_or_start_time(false), "resume actual simulation"):
		finish(total)
		return
	for i in 400:
		if not person.get("has_move_target"):
			break
		await process_frame
	await frames(78)
	if not check(await stop_or_start_time(true) and not person.get("has_move_target") and person.call("world_tile") == open.tile
			and mode(person) == "draft" and not person.get("has_work_target") and authority().call("cargo_of", id) == cargo
			and button(hud, "DraftButton").text == "解除征召",
			"actually arrives and remains drafted through automatic dispatch, with cargo"):
		finish(total)
		return
	if "--cold-save" in args:
		await cold_write(person, cargo)
		return
	var store := place_fixture("wood_storehouse", person)
	if not check(store.get("ok", false) and await press(hud, "DraftButton") and mode(person).is_empty()
			and authority().call("cargo_of", id) == cargo and button(hud, "DraftButton").text == "征召",
			"explicit release keeps the carried stack and clears just the draft stance"):
		finish(total)
		return
	if not check(await stop_or_start_time(false), "return to ordinary simulation"):
		finish(total)
		return
	var resumed := false
	for i in 240:
		if person.get("work_source") == "auto" and person.get("has_work_target"):
			resumed = true
			break
		await process_frame
	check(resumed, "original authority actually assigns new automatic work after undraft")
	finish(total)
