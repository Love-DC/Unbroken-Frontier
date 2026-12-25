extends SceneTree

## Optional rendered Linux regression. Run with the supported Godot version:
##   export XDG_DATA_HOME="$(mktemp -d /tmp/uf-housing-XXXXXX)"
##   godot --path godot --resolution 1280x720 \
##     --script res://scripts/dev/test_housing_player_entry.gd -- --uf-housing-create
## Starts through the official menu, with no materials or structures injected.
## Camera and work-priority control make the scripted route repeatable; the
## blueprints, inspection and demolition go through the actual game input.
## This test can take several minutes at ordinary 3× game speed.
const UI = preload("res://scripts/dev/architect_input.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
const BAD := Vector2i(32767,32767)
var world: Node
var hud: Node
var checks := 0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var dir := OS.get_environment("XDG_DATA_HOME").simplify_path()
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-housing-create"]) or DisplayServer.get_name() == "headless" or not dir.begins_with("/tmp/uf-housing-") or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("user://saves")):
		quit(2)
		return
	TranslationServer.set_locale("en")
	var ok := await play()
	print("[HOUSING_RESULT] ", ok, " checks=", checks)
	quit(0 if ok else 1)

func play() -> bool:
	if change_scene_to_file("res://scenes/menus/main_menu/main_menu.tscn") != OK:
		return false
	await frames(10)
	var start := current_scene.get_node_or_null("%NewGameButton") as Button
	if not check(start != null, "real Start button"):
		return false
	await click(start.get_global_rect().get_center())
	if not check(await wait_for(func(): return current_scene != null and current_scene.name == "ColonyWorld", 50), "entered actual colony"):
		return false
	world = current_scene
	await frames(16)
	if not check(world.call("building_ids").is_empty(), "new colony with no prefab buildings"):
		return false
	hud = world.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	await frames(4)
	var speed: Rect2 = hud.call("time_control_button_rect", "3x")
	await click(speed.get_center())
	if not check(is_equal_approx(float(world.call("player_simulation_speed")), 3.0), "ordinary player 3x"):
		return false
	for id in world.call("colonist_ids"):
		for job in ["construction", "hauling", "foraging", "chopping", "mining"]:
			world.call("set_work_priority", id, job, 3 if job == "chopping" else (0 if job == "mining" else 1))
	var actor: Node = world.get_node("Colonists").get_child(0)
	world.call("select_colonist", 0)
	for p: Vector2i in [Vector2i(-3,3), Vector2i(-6,7), Vector2i(-7,10)]:
		if not check(bool(world.call("command_selected_move", Memory.tile_center_world(p))) and await wait_for(func(): return actor.call("world_tile") == p, 35), "scout found " + str(p)):
			return false
	var origin := site(world.call("colony_object"), actor.call("world_tile"))
	if not check(origin != BAD, "legal visible housing site " + str(origin)):
		return false
	var bed := await place("wood_bed", origin)
	if bed.is_empty() or not check(await wait_for(func(): return world.call("is_building_complete", bed), 130), "bed built with no injected stock"):
		return false
	if not await label(bed, origin, "Open space or room too large", "Sheltered room"):
		return false
	await capture("open-bed")
	var ring := edges(origin)
	var door := await place("wood_door", ring[0])
	if door.is_empty() or not check(await wait_for(func(): return world.call("is_building_complete", door), 120), "passable door completed"):
		return false
	var walls: Array[String] = []
	for i in range(1, ring.size()):
		var wall := await place("wood_wall", ring[i])
		if wall.is_empty():
			return false
		walls.append(wall)
	if not check(await wait_for(func(): return complete(walls), 240), "five walls naturally completed"):
		return false
	if not await label(bed, origin, "Enclosed: Bedroom (2 tiles)", "Sheltered room") or not check(str(hud.call("inspect_text")).contains("Roofed: 0/2"), "unroofed 0/2"):
		return false
	await capture("enclosed-unroofed")
	var roofs: Array[String] = []
	for p: Vector2i in [origin, origin + Vector2i.DOWN]:
		var roof := await place("wood_roof", p)
		if roof.is_empty():
			return false
		roofs.append(roof)
	if not check(await wait_for(func(): return complete(roofs), 150), "both legal roofs completed"):
		return false
	if not await label(bed, origin, "Roofed: 2/2", "") or not check(str(hud.call("inspect_text")).contains("Sheltered room"), "sheltered"):
		return false
	await capture("roofed")
	await center(ring[1])
	var p := hit_point(walls[0], ring[1], false)
	if not check(p != Vector2.INF, "visible wall hit"):
		return false
	await click(p, MOUSE_BUTTON_RIGHT)
	var rows: Array = hud.call("context_menu_actions")
	var row := -1
	for i in rows.size():
		if str(rows[i].get("id", "")) == "demolish":
			row = i
	if not check(row >= 0, "real context offers demolition"):
		return false
	await click((hud.call("context_menu_row_rect", row) as Rect2).get_center())
	if not check((world.call("building_record", walls[0]) as Dictionary).is_empty() and bool(world.call("is_building_complete", bed)), "only clicked wall removed"):
		return false
	if not await label(bed, origin, "Open space or room too large", "Sheltered room"):
		return false
	await capture("reopened")
	return true

func edges(p: Vector2i) -> Array[Vector2i]:
	return [p + Vector2i.LEFT, p + Vector2i.UP, p + Vector2i.RIGHT, p + Vector2i(-1,1), p + Vector2i(1,1), p + Vector2i(0,2)]

func site(colony: Object, c: Vector2i) -> Vector2i:
	for r in range(1, 10):
		for y in range(-r, r+1):
			for x in range(-r,r+1):
				if maxi(absi(x),absi(y)) != r:
					continue
				var p := c+Vector2i(x,y)
				var cells := edges(p)
				var ok := bool(colony.call("can_place", "wood_bed", p).get("ok", false))
				for i in cells.size():
					ok = ok and bool(colony.call("can_place", "wood_door" if i == 0 else "wood_wall", cells[i]).get("ok", false))
				cells.append(p)
				cells.append(p+Vector2i.DOWN)
				for t in cells:
					ok = ok and world.call("tile_state", t) == Memory.VISIBLE and bool(world.call("is_tile_walkable", t))
				if ok:
					return p
	return BAD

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
	await click(point(tile))
	var id := str(world.call("architect_status").get("last_placed_id", ""))
	var record: Dictionary = world.call("building_record", id)
	await key(KEY_B)
	if not check(not id.is_empty() and id != previous and record.get("type") == type_id and record.get("x") == tile.x and record.get("y") == tile.y, "placed " + type_id + " " + str(record)):
		return ""
	return id

func hit_point(id: String, origin: Vector2i, bed: bool) -> Vector2:
	var cells: Array[Vector2i] = [origin]
	if bed:
		cells.append(origin+Vector2i.DOWN)
	for t in cells:
		var p := point(t)
		var hit: Dictionary = world.call("world_hit_at_screen", p)
		if hit.get("kind") == "building" and str(hit.get("id", "")) == id and bool(hit.get("visible", false)):
			return p
	return Vector2.INF

func label(id: String, origin: Vector2i, want: String, avoid: String) -> bool:
	await center(origin)
	var p := hit_point(id, origin, true)
	for i in range(90):
		if p != Vector2.INF:
			break
		await process_frame
		p = hit_point(id, origin, true)
	if not check(p != Vector2.INF, "visible bed screen hit"):
		return false
	await click(p)
	await frames(3)
	var target: Dictionary = world.call("inspect_target")
	var actual: String = hud.call("inspect_text")
	return check(str(target.get("id", "")) == id and actual.contains(want) and (avoid.is_empty() or not actual.contains(avoid)), "inspection " + want + ": " + actual)

func complete(ids: Array[String]) -> bool:
	for id in ids:
		if not world.call("is_building_complete", id):
			return false
	return true

func capture(tag: String) -> void:
	await RenderingServer.frame_post_draw
	print("[HOUSING_STAGE] ", tag, " capture=", root.get_texture().get_image().save_png("user://housing-" + tag + ".png"))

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
	print("[HOUSING_PASS] " if ok else "[HOUSING_FAIL] ", s)
	return ok
