extends SceneTree

const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Generator := preload("res://scripts/world/chunk_generator.gd")
const World := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const MARKER_TYPE := "basic_generator"
const MARKER_META := "user://touch-return-qa-witness.json"
var game: Node
var hud: Node
var passed := 0
var total := 0

class TemporarilyMissingEdge extends RefCounted:
	var unavailable: Vector2i

	func terrain_id_at(tile: Vector2i) -> int:
		return -1 if tile == unavailable else Generator.TERRAIN_GRASS


func _initialize() -> void:
	run.call_deferred()

func frames(n: int) -> void:
	for i in n:
		await process_frame

func check(ok: bool, label: String) -> bool:
	total += 1
	passed += int(ok)
	print("UF_GROUND_ACCEPT ", "PASS " if ok else "FAIL ", label)
	return ok

func finish(expected: int) -> void:
	print("UF_GROUND_ACCEPT ",passed,"/",total," viewport=",root.size)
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
		print("UF_GROUND_ACCEPT no visible enabled ", id)
		return false
	var bounds := b.get_global_rect()
	if not root.get_visible_rect().encloses(bounds):
		print("UF_GROUND_ACCEPT offscreen ", id, " ", bounds)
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


func run() -> void:
	var args := OS.get_cmdline_user_args()
	var baseline := "--baseline" in args
	# Reject another project root or accidentally running the older malformed
	# playtest tree before opening any user-data profile.
	var project_matches := FileAccess.get_sha256("res://project.godot") == \
		"932167c374e67786f8f428e8d51916b1f859a58d2a57696084ba9ac1a24af20e"
	var pinned_baseline_matches := not baseline or (FileAccess.get_sha256("res://scripts/dev/colony_exploration.gd") == \
		"69127c519298a2e2712845b2c026d400951a4b1a5d69447b7e02633c6ffad781" \
		and FileAccess.get_sha256("res://scripts/ui/player_hud.gd") == \
		"d0a0a88ab0a7824fbc4e54b3fc02cdb6ce499896d277b0f8c78d9e2af60a4f2f")
	if not project_matches or not pinned_baseline_matches:
		print("UF_GROUND_ACCEPT refused noncanonical project root / baseline")
		quit(2)
		return
	if Guard.exact_home("uf-ground-touch.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	root.size = Vector2i(900, 600) if "--desktop" in args else Vector2i(844, 390)
	TranslationServer.set_locale("zh_CN")
	change_scene_to_file(MENU)
	await frames(32)
	if not check(await press(current_scene, "ColoniesButton") and await press(current_scene, "CreateColony")
			and await world_loaded(), "official new colony via touch"):
		finish(total)
		return
	if not check(not hud.call("guide_visible") or await press(hud, "GuideStartButton"), "onboarding real touch"):
		finish(total)
		return
	if not check(await press(hud, "PauseButton") and game.call("is_simulation_paused"), "pause simulation via touch"):
		finish(total)
		return
	if not check(await choose_first(), "select original resident via touch"):
		finish(total)
		return
	var ids: Array = game.call("selected_colonist_ids")
	var person: Node
	var other: Node
	var first_index := -1
	var second_index := -1
	var colonists := game.get_node("Colonists")
	for child in colonists.get_children():
		if ids == [child.get("stable_id")]:
			person = child
			first_index = child.get_index()
		else:
			other = child
			second_index = child.get_index()
	if not check(is_instance_valid(person) and is_instance_valid(other), "one original resident and second resident available"):
		finish(total)
		return
	print("UF_GROUND_ACCEPT seed=", game.call("get_streamer_stats").get("seed"), " original=", ids)
	var prior := path_state(person)
	var open := await probe("tile", person)
	if not check(not open.is_empty() and path_state(person) == prior, "ordinary targeting does not detach the original job or move"):
		finish(total)
		return
	var start_camera: Vector2 = game.call("camera_position")
	await swipe(open.at)
	check(game.call("camera_position") != start_camera and path_state(person) == prior,
		"dragging still only pans and does not write a resident order")
	open = await probe("tile", person)
	if not check(not open.is_empty(), "visible ground identified after pan"):
		finish(total)
		return
	if baseline:
		check(not action_button_visible(), "baseline confirms missing touch Move command")
		var fog := await probe("fog", person)
		check(not fog.is_empty() and not action_button_visible() and path_state(person) == prior,
			"baseline confirms missing touch Explore command")
		finish(total)
		return
	if not check(action_button_visible() and await press(hud, "InspectActions")
			and hud.call("context_menu_open") and game.call("context_target").get("tile") == open.tile,
			"visible ground exposes one explicit action for the inspected coordinate"):
		finish(total)
		return
	check(path_state(person) == prior, "opening Actions does not itself submit or detach a job")
	var prior_other := path_state(other)
	# Controlled presentation-only change while a menu is open. This is not a
	# debug order or world write: users cannot change selection through the modal.
	game.call("select_colonist", second_index)
	check((not hud.call("context_menu_open") or await press(hud, "Action_move_to_tile"))
		and path_state(person) == prior and path_state(other) == prior_other,
		"old ground menu after selection change never orders either resident")
	game.call("select_colonist", first_index)
	await frames(18)
	await tap(open.at)
	if not check(await press(hud, "InspectActions") and hud.call("context_menu_open"), "open again for stale inspected tile"):
		finish(total)
		return
	# Controlled presentation-only retargeting; the modal normally consumes
	# outside clicks. Does not reveal fog, alter terrain or make an order.
	var inspected_other: Dictionary = game.call("inspect_at_screen", Vector2(root.size) * Vector2(0.92, 0.71))
	check(inspected_other.get("tile") != open.tile
		and (not hud.call("context_menu_open") or await press(hud, "Action_move_to_tile"))
		and path_state(person) == prior and path_state(other) == prior_other,
		"old ground menu after inspection changes never touches either resident")
	if not check(await tap_and_submit(open.at, "move_to_tile") and bool(person.get("has_move_target"))
			and person.get("path_goal_tile") == open.tile,
			"explicit touch Move commits the exact visible destination"):
		finish(total)
		return
	var next := await probe("tile", person)
	if not check(not next.is_empty(), "find another legal visible target"):
		finish(total)
		return
	await right(next.at)
	check(bool(person.get("has_move_target")) and person.get("path_goal_tile") == next.tile,
		"desktop ground right click still commands exact destination")
	var fog := await probe("fog", person)
	if not check(not fog.is_empty() and await tap_and_submit(fog.at, "explore_frontier"),
			"explicit touch Explore uses the established scout command"):
		finish(total)
		return
	var scout_goal: Vector2i = person.get("path_goal_tile")
	check(person.get("has_move_target") and scout_goal != next.tile and scout_goal != fog.tile
		and game.call("tile_state", scout_goal) == World.VISIBLE, "scout advances to a visible edge, not into hidden terrain")
	await right(fog.at)
	var before_hidden_change: Array = person.get("path_tiles").duplicate()
	check(person.get("has_move_target") and person.get("path_goal_tile") == fog.tile
		and scout_goal != fog.tile and not before_hidden_change.is_empty(),
		"desktop black ground directly replaces scout with exact destination")
	var service: Object = game.call("walkability_service")
	service.call("set_dynamic_blocked", fog.tile, true)
	await right(fog.at)
	check(game.call("tile_state", fog.tile) == World.UNEXPLORED
		and person.get("path_goal_tile") == fog.tile and person.get("path_tiles") == before_hidden_change,
		"hidden blocked destination cannot change route or command acceptance before observation")
	service.call("set_dynamic_blocked", fog.tile, false)
	if not check(before_hidden_change.size() > 2, "probe has a real next edge to obstruct"):
		finish(total)
		return
	var occupied: Vector2i = before_hidden_change[1]
	var started_at: Vector2i = person.call("world_tile")
	var pending := TemporarilyMissingEdge.new()
	pending.unavailable = occupied
	service.call("set_terrain_provider", pending)
	var before_pending_toast: String = game.call("toast_text")
	game.call("debug_step_colonists", 0.001)
	check(person.call("world_tile") == started_at and person.get("has_move_target")
		and person.get("path_goal_tile") == fog.tile and person.get("path_tiles") == before_hidden_change
		and game.call("toast_text") == before_pending_toast,
		"unavailable next edge waits at the same tile without clearing order or claiming no route")
	service.call("set_terrain_provider", null)
	service.call("set_dynamic_blocked", occupied, true)
	game.call("debug_step_colonists", 0.001)
	check(person.call("world_tile") == started_at and int(person.get("path_replans")) == 1
		and person.get("path_goal_tile") == fog.tile and not person.get("path_tiles").has(occupied),
		"blocked next edge replans toward the same black goal without crossing the obstacle")
	service.call("set_dynamic_blocked", occupied, false)
	var neighbours: Array[Vector2i] = []
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if dx != 0 or dy != 0:
				neighbours.append(started_at + Vector2i(dx, dy))
	for cell in neighbours:
		service.call("set_dynamic_blocked", cell, true)
	game.call("debug_step_colonists", 0.001)
	check(not person.get("has_move_target") and person.call("world_tile") == started_at
		and game.call("toast_text") == tr("Movement blocked. Issue a new move order."),
		"completely blocked routes stop safely with location-free feedback")
	for cell in neighbours:
		service.call("set_dynamic_blocked", cell, false)
	var plant := await probe("plant", person)
	if not check(not plant.is_empty() and await tap_and_submit(plant.at, "move_to_tile")
			and person.get("has_move_target") and person.get("path_goal_tile") == plant.tile,
			"a walkable plant is still only an explicit movement target here"):
		finish(total)
		return
	var last := path_state(person)
	prior_other = path_state(other)
	# Touch on the existing roster controls is not part of this movement
	# slice; use the public presentation-only selection call for this case.
	game.call("toggle_selected_colonist", str(other.get("stable_id")))
	await frames(18)
	check((game.call("selected_colonist_ids") as Array).size() == 2 and not (await probe("tile", person)).is_empty()
		and not action_button_visible() and path_state(person) == last and path_state(other) == prior_other,
		"a group sees no new single-resident ground command and neither order changes")
	if not check(await press(hud, "DeselectResidentsButton") and game.call("selected_colonist_ids").is_empty(),
			"deselect through the real UI"):
		finish(total)
		return
	check(not (await probe("tile", person)).is_empty() and not action_button_visible() and path_state(person) == last,
		"ground remains inspection-only with no selected resident")
	finish(total)


func tap_and_submit(at: Vector2, id: String) -> bool:
	await tap(at)
	return action_button_visible() and await press(hud, "InspectActions") and hud.call("context_menu_open") \
		and await press(hud, "Action_" + id)
