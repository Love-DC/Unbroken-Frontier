extends SceneTree

## Linux X11 acceptance for actual ground-menu priority wood hauling.
## Default mode: normal new colony, natural resources and a player-built warehouse.
## Optional integration witness: default jobs remain untouched, and player clicks the haul command once.
const UI = preload("res://scripts/dev/architect_input.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const BAD := Vector2i(32767,32767)
var world: Node
var hud: Node
var checks := 0
var enabled := false
var cold := false
var edge := ""

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var profile := Guard.exact_home("uf-priority-wood.")
	for scenario in ["--cancel", "--compete", "--full"]:
		if scenario in OS.get_cmdline_user_args():
			edge = scenario
	enabled = "--on" in OS.get_cmdline_user_args() or edge != ""
	cold = "--cold" in OS.get_cmdline_user_args()
	if profile.is_empty() or DisplayServer.get_name() != "X11" or root.size != Vector2i(900, 600) \
			or DirAccess.dir_exists_absolute("user://saves") != cold:
		quit(2)
		return
	TranslationServer.set_locale("en")
	var ok: bool = await play()
	print("UF_PRIORITY_WOOD_PLAYER_SLICE ok=%s checks=%d" % [ok, checks])
	quit(0 if ok else 1)

func menu_button(id: String) -> bool:
	var button := current_scene.find_child(id, true, false) as Button
	if button == null or not button.is_visible_in_tree():
		return false
	await click(button.get_global_rect().get_center())
	return true

func play() -> bool:
	if change_scene_to_file("res://scenes/menus/main_menu/main_menu.tscn") != OK:
		return false
	await frames(24)
	if cold:
		if not await menu_button("NewGameButton"):
			return false
		await frames(8)
		if not await menu_button("Load_colony_1"):
			return false
		if not await wait_for(func(): return current_scene != null and current_scene.has_method("session_slot"), 20):
			return false
		world = current_scene
		var reader := FileAccess.open("user://batch-wood-witness.json", FileAccess.READ)
		if reader == null:
			return false
		var saved: Dictionary = JSON.parse_string(reader.get_as_text())
		var state: Object = world.call("colony_object")
		return check(world.get("_wood_batch_enabled") == enabled, "cold Continue restored the effective module choice") \
			and check(int(state.call("storage_total", saved.crate, "wood.log")) == int(saved.stock),
				"cold Continue kept exactly the verified warehouse quantity")
	if enabled:
		if not await menu_button("ModsButton"):
			return false
		await frames(4)
		var toggle := current_scene.find_child("Mod_uf--batch_wood_haul", true, false) as BaseButton
		if not check(toggle != null and not toggle.button_pressed, "official MOD is off by default"):
			return false
		var parent := toggle.get_parent()
		while parent != null and not parent is ScrollContainer:
			parent = parent.get_parent()
		if parent is ScrollContainer:
			parent.ensure_control_visible(toggle)
		await frames(5)
		await click(toggle.get_global_rect().get_center())
		if not check(toggle.button_pressed and await menu_button("Apply"), "real MOD screen click selects and applies the switch"):
			return false
		await frames(5)
	if not await menu_button("ColoniesButton"):
		return false
	await frames(8)
	if not check(await menu_button("CreateColony"), "official normal colony clicked"):
		return false
	if not check(await wait_for(func(): return current_scene != null and current_scene.has_method("session_slot"), 20),
			"new world loaded"):
		return false
	world = current_scene
	if not check(world.get("_wood_batch_enabled") == enabled, "actual adopted world has the chosen module state"):
		return false
	hud = world.get_node("HUD")
	await frames(28)
	var guide := hud.find_child("GuideStartButton", true, false) as Button
	if not check(hud.call("guide_visible") and guide != null and guide.is_visible_in_tree()
			and guide.text == "Start playing", "new colony exposes the real Start playing button"):
		return false
	var early_ids: Array = world.call("selected_colonist_ids")
	var early_claims: Dictionary = world.call("work_claims")
	await click(guide.get_global_rect().get_center())
	await frames(5)
	if not check(not hud.call("guide_visible") and world.call("selected_colonist_ids") == early_ids
			and world.call("work_claims") == early_claims, "real guide mouse click closes without changing selection or issuing a world command"):
		return false
	if not check(world.call("building_ids").is_empty(), "no prefabricated storage"):
		return false
	var speed: Rect2 = hud.call("time_control_button_rect", "3x")
	await click(speed.get_center())
	var actor: Node = world.get_node("Colonists").get_child(0)
	var actor_id := str(actor.get("stable_id"))
	await click((hud.call("colonist_strip_button_rect", actor_id) as Rect2).get_center())
	for cell: Vector2i in [Vector2i(-3, 3), Vector2i(-6, 7), Vector2i(-7, 10)]:
		var scout: bool = world.call("command_selected_move", Memory.tile_center_world(cell))
		if not check(scout and await wait_for(func(): return actor.call("world_tile") == cell, 32), "scout-position setup via ordinary move"):
			return false
	var origin := Vector2i(-8, 9)
	var crate := await place("wood_storage", origin)
	if crate.is_empty() or not check(await wait_for(func(): return world.is_building_complete(crate), 90),
			"real automatic haul and construction completed the ordered small warehouse"):
		return false
	var colony: Object = world.call("colony_object")
	var interact: Vector2i = colony.call("building_interact_tile", crate)
	var item := "wood.log"

	world.call("set_simulation_paused", true)
	for who in world.call("colonist_ids"):
		for job in preload("res://scripts/world/work_settings.gd").KNOWN_JOBS:
			world.call("set_work_priority", str(who), str(job), 0)
		var person: Node = world.call("_colonist_by_id", str(who))
		person.call("stop")
		world.call("_release_auto", person)
		if not (colony.call("cargo_of", str(who)) as Dictionary).is_empty():
			world.call("drop_cargo_for", str(who))
	# The warehouse was built normally. The hauling A/B segment deliberately
	# starts with only its two controlled piles, not leftover natural stacks.
	var streamer: Object = world.get("_streamer")
	for row: Dictionary in streamer.call("active_ground_stacks"):
		if row.get("item_type_id") == item:
			var removed: Dictionary = world.call("debug_remove_ground_items", row.tile, item, int(row.count))
			if not removed.get("ok", false):
				return false
	var from: Vector2i = actor.call("world_tile")
	var candidates: Array[Vector2i] = []
	for dx in range(-3, 4):
		for dy in range(-3, 4):
			if maxi(absi(dx), absi(dy)) != 3:
				continue
			var p := interact + Vector2i(dx, dy)
			if from == p or world.call("tile_state", p) != Memory.VISIBLE \
					or world.call("ground_item_count", p, item) != 0 or not world.call("is_tile_walkable", p):
				continue
			if (world.call("_plan_direct", from, p, 2000) as Dictionary).get("ok", false) \
					and (world.call("_plan_direct", p, interact, 2000) as Dictionary).get("ok", false):
				candidates.append(p)
	candidates.sort()
	var first := BAD
	var second := BAD
	for a in candidates.size():
		for b in range(a+1, candidates.size()):
			var pair_dist := candidates[a].distance_squared_to(candidates[b])
			if pair_dist >= 1 and pair_dist <= 4:
				first = candidates[a]
				second = candidates[b]
				break
		if first != BAD:
			break
	if not check(first != BAD and colony.call("storage_remaining", crate) >= 3,
			"real warehouse has room and two distinct short routes"):
		return false
	var baseline := int(colony.call("storage_total", crate, item))
	var one: Dictionary = world.call("debug_add_ground_items", first, item, 1)
	var two: Dictionary = world.call("debug_add_ground_items", second, item, 2)
	if not check(one.get("ok", false) and two.get("ok", false), "independent controlled piles contain 1 and 2 logs"):
		return false
	world.call("set_work_priority", actor_id, "hauling", 1)
	world.call("set_simulation_paused", false)
	var changes: Array[int] = []
	var picked: Array[int] = []
	var stock := baseline
	var previous := 0
	var ids: Dictionary = {}
	for i in 920:
		await process_frame
		var cargo: Dictionary = colony.call("cargo_of", actor_id)
		if edge != "":
			var current: Dictionary = (world.get("_auto_assignments") as Dictionary).get(actor_id, {})
			if current.has("wood_batch_source"):
				return await check_batch_interrupt(actor, actor_id, crate, interact, current.wood_batch_source, cargo, colony)
		var qty := int(cargo.get("count", 0))
		if qty > previous:
			picked.append(qty-previous)
			ids[cargo.get("cargo_id", "")] = true
		var next := int(colony.call("storage_total", crate, item))
		if next > stock:
			changes.append(next - stock)
			stock = next
		previous = qty
		if next >= baseline + 3:
			break
	print("UF_BATCH_WOOD observed=", picked, " unloads=", changes, " cargo_ids=", ids.size())
	world.call("set_simulation_paused", true)
	if not check(picked == [1,2] and changes == ([3] if enabled else [1,2]) and ids.size() == (1 if enabled else 2),
			"same actor picks twice; the option combines the load into one unload only when on"):
		return false
	if not check(stock - baseline == 3 and world.call("ground_item_count", first, item) == 0
			and world.call("ground_item_count", second, item) == 0 and previous == 0, "all three logs reached the original warehouse once"):
		return false
	await key(KEY_F5)
	await frames(20)
	var f := FileAccess.open("user://batch-wood-witness.json", FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify({"crate": crate, "stock": stock}))
	f.close()
	return check(DirAccess.dir_exists_absolute("user://saves"), "F5 wrote an isolated real save")
 
func check_batch_interrupt(actor: Node, id: String, crate: String, goal: Vector2i, source: Vector2i,
		cargo: Dictionary, colony: Object) -> bool:
	world.call("set_simulation_paused", true)
	var key_name := "pickup:%d,%d" % [source.x, source.y]
	var count := int(world.call("ground_item_count", source, "wood.log"))
	if not check(count == 2 and cargo.get("count") == 1
			and (world.call("work_claims") as Dictionary).get(key_name) == id,
			"second physical pile is reserved but still ground goods; first is in the actor's cargo"):
		return false
	var other_id := ""
	if edge == "--cancel":
		if not check(bool(world.call("command_selected_move", Memory.tile_center_world(goal))),
				"another ordinary player move cancels this active automatic trip"):
			return false
	elif edge == "--compete":
		other_id = str(world.call("colonist_ids").filter(func(x): return str(x) != id)[0])
		await click((hud.call("colonist_strip_button_rect", other_id) as Rect2).get_center())
		var result: Dictionary = world.call("command_selected_pickup", source)
		if not check(result.get("ok", false), "another selected resident can manually preempt the automatic source"):
			return false
	elif edge == "--full":
		var fill: Dictionary = colony.call("add_storage", crate, "wood.log", colony.call("storage_remaining", crate))
		if not check(fill.get("ok", false) and colony.call("storage_remaining", crate) == 0,
				"target warehouse became full while the real second leg was in flight"):
			return false
		world.call("set_simulation_paused", false)
		for i in 360:
			if not (world.call("work_claims") as Dictionary).has(key_name):
				break
			await process_frame
		world.call("set_simulation_paused", true)
	var retained: Dictionary = colony.call("cargo_of", id)
	return check(world.call("ground_item_count", source, "wood.log") == count
		and retained.get("cargo_id") == cargo.get("cargo_id") and retained.get("count") == cargo.get("count")
		and (world.call("work_claims") as Dictionary).get(key_name, "") == other_id
		and not (world.get("_auto_assignments") as Dictionary).get(id, {}).has("wood_batch_source"),
		"first cargo and second pile are conserved; only the former batch ownership is released")


func other_wood_cargo(colony: Object, id: String) -> Dictionary:
	var totals := {}
	for value in world.call("colonist_ids"):
		var other_id := str(value)
		if other_id != id:
			var cargo: Dictionary = colony.call("cargo_of", other_id)
			totals[other_id] = int(cargo.get("count", 0)) if cargo.get("item_type_id") == "wood.log" else 0
	return totals

func action_row(id: String) -> int:
	var rows: Array = hud.call("context_menu_actions")
	for i in rows.size():
		if rows[i].get("id") == id:
			return i
	return -1


func place(type_id: String, tile: Vector2i) -> String:
	await key(KEY_B)
	var idx := await UI.find_row(world, type_id, key)
	if not check(idx >= 0, "architect row " + type_id):
		return ""
	await UI.choose(world, idx, key)
	await center(tile)
	var previous := str(world.call("architect_status").get("last_placed_id", ""))
	var preview: Dictionary = world.call("blueprint_preview_at", tile)
	if not check(bool(preview.get("valid", false)), "actual preview " + str(preview)):
		return ""
	var from := point(tile)
	var desired := Vector2(650,280)
	world.debug_move_camera(Memory.tile_center_world(tile) + root.get_canvas_transform().affine_inverse().basis_xform(from - desired))
	await frames(5)
	await click(point(tile))
	var id := str(world.call("architect_status").get("last_placed_id", ""))
	var record: Dictionary = world.call("building_record", id)
	await key(KEY_B)
	if not check(not id.is_empty() and id != previous and record.get("type") == type_id and record.get("x") == tile.x and record.get("y") == tile.y, "placed " + type_id + " " + str(record)):
		return ""
	return id

func point(t: Vector2i) -> Vector2:
	return root.get_canvas_transform()*Memory.tile_center_world(t)

func center(t: Vector2i) -> void:
	world.call("debug_move_camera", Memory.tile_center_world(t))
	await frames(4)

func click(p: Vector2, b: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var m := InputEventMouseMotion.new()
	m.position = p
	m.global_position = p
	root.push_input(m, true)
	await process_frame
	for pressed in [true,false]:
		var e := InputEventMouseButton.new()
		e.position = p
		e.global_position = p
		e.button_index = b
		e.pressed = pressed
		if pressed:
			e.button_mask = MOUSE_BUTTON_MASK_LEFT if b == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		root.push_input(e,true)
		await process_frame

func key(code: int) -> void:
	for pressed in [true,false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = pressed
		Input.parse_input_event(e)
		await process_frame

func frames(n: int) -> void:
	for i in n:
		await process_frame

func wait_for(f: Callable, secs: int) -> bool:
	var deadline := Time.get_ticks_msec()+secs*1000
	while Time.get_ticks_msec() < deadline:
		if f.call():
			return true
		await process_frame
	return false

func check(ok: bool, s: String) -> bool:
	checks += 1
	print("[WOOD_DEFAULT_PASS] " if ok else "[WOOD_DEFAULT_FAIL] ", s)
	return ok
