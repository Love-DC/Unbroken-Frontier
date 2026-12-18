extends SceneTree

const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
const CLI := "--uf-unknown-terrain-batch"
const Tiles := preload("res://scripts/world/exploration_state.gd")
const Grid := preload("res://scripts/world/chunk_coords.gd")
const View := preload("res://scripts/world/chunk_view.gd")

class OldGate extends RefCounted:
	var fog: ExplorationState
	var calls := 0

	func get_state(tile: Vector2i) -> int:
		calls += 1
		return fog.get_state(tile)

	func get_remembered_terrain(tile: Vector2i) -> int:
		return fog.get_remembered_terrain(tile)

class CountedGate extends OldGate:
	var skipped_chunks := 0

	func can_skip_unobserved_chunk(coord: Vector2i) -> bool:
		var skip := fog.can_skip_unobserved_chunk(coord)
		skipped_chunks += int(skip)
		return skip

class AlternateVisible extends RefCounted:
	var tile: Vector2i

	func includes(at: Vector2i) -> bool:
		return at == tile

class TerrainFixture extends RefCounted:
	var coord := Vector2i(-3, 2)
	var key := "-3,2"

	func get_tile(local: Vector2i) -> int:
		return -1 if local == Vector2i(1, 0) else 2
var game: Node
var total := 0
var passed := 0

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		await process_frame

func button(at: Vector2, which: MouseButton, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = which
	event.pressed = pressed
	event.shift_pressed = shift
	if pressed:
		event.button_mask = MOUSE_BUTTON_MASK_MIDDLE if which == MOUSE_BUTTON_MIDDLE else (MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT)
	root.push_input(event, true)
	await process_frame

func motion(at: Vector2, previous: Vector2, dragging := false, middle := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - previous
	event.button_mask = MOUSE_BUTTON_MASK_MIDDLE if middle else (MOUSE_BUTTON_MASK_LEFT if dragging else 0)
	root.push_input(event, true)
	await process_frame

func click(at: Vector2, which: MouseButton = MOUSE_BUTTON_LEFT, shift := false) -> void:
	await motion(at, at)
	await button(at, which, true, shift)
	await button(at, which, false, shift)

func key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)
		await process_frame

func menu_button(name: String) -> bool:
	var item := current_scene.find_child(name, true, false) as BaseButton
	if item == null or not item.is_visible_in_tree() or item.disabled:
		return false
	await click(item.get_global_rect().get_center())
	return true



func _refuse(code: String) -> void:
	print("UF_UNKNOWN_TERRAIN_BATCH denied=", code)
	finish()

func finish() -> void:
	print("UF_UNKNOWN_TERRAIN_BATCH passed=%d total=%d" % [passed, total])
	quit(0 if passed == 5 and total == 5 else 1)

func check(ok: bool) -> void:
	total += 1
	passed += int(ok)
	print("UF_UNKNOWN_TERRAIN_BATCH_GATE gate=%d passed=%d" % [total, int(ok)])

func run() -> void:
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var expected := OS.get_environment("UF_CI_ISOLATED_PROFILE").replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	if OS.get_cmdline_user_args() != PackedStringArray([CLI]) or DirAccess.dir_exists_absolute("user://saves") \
			or DisplayServer.get_name() != "Windows" or DisplayServer.window_get_size() != Vector2i(900, 600) \
			or not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != expected.to_lower() or not home.get_file().begins_with("uf-unknown-terrain-batch-") \
			or app.to_lower() != home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower():
		_refuse("profile")
		return
	if change_scene_to_file(MENU) != OK:
		_refuse("menu")
		return
	await frames(25)
	if not await menu_button("ColoniesButton"):
		_refuse("menu")
		return
	await frames(8)
	if not await menu_button("CreateColony"):
		_refuse("new_colony")
		return
	for _i in 300:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	game = current_scene
	if game == null or not game.has_method("session_slot") or bool(game.call("load_failed")):
		_refuse("world")
		return



	var hud := game.get_node("HUD")
	TranslationServer.set_locale("zh_CN")
	hud.call("dismiss_guide")
	game.call("set_simulation_paused", true)
	await frames(90)
	var streamer: Node = game.get("_streamer")
	var live := game.get("_view") as ChunkView
	var fog := game.call("map_memory") as ExplorationState
	if streamer == null or live == null or fog == null:
		_refuse("actors")
		return
	var actors: Array = game.get("_colonists")
	var actor_position: Vector2 = actors[0].global_position
	var zoom_point := Vector2(450, 300)
	for i in 16:
		if float(game.call("camera_zoom")) <= 0.501:
			break
		await click(zoom_point, MOUSE_BUTTON_WHEEL_DOWN)
	var quiet := await _settled(streamer)
	var prior_pos: Vector2 = game.call("camera_position")
	var start_chunk := Grid.world_to_chunk(Tiles.world_pos_to_tile(prior_pos))
	var active_before: Dictionary = (streamer.get("_active") as Dictionary).duplicate()
	var zoom: float = game.call("camera_zoom")
	check(quiet and is_equal_approx(zoom, 0.5) and active_before.size() >= 49)
	var current := CountedGate.new()
	current.fog = fog
	live.set_fog_state(current)
	var cursor := Vector2(738, 300)
	await motion(cursor, cursor)
	await button(cursor, MOUSE_BUTTON_MIDDLE, true)
	var edge := (start_chunk.x + 1) * Grid.CHUNK_SIZE * Grid.TILE_SIZE
	var dx: float = (float(edge) + 24.0 - prior_pos.x) * zoom / 10.0
	for i in 10:
		var next := cursor - Vector2(dx, 0)
		await motion(next, cursor, false, true)
		cursor = next
	await button(cursor, MOUSE_BUTTON_MIDDLE, false)
	var target_pos: Vector2 = game.call("camera_position")
	check(Grid.world_to_chunk(Tiles.world_pos_to_tile(target_pos)) == start_chunk + Vector2i.RIGHT \
		and actors[0].global_position == actor_position)
	var drained := await _settled(streamer)
	var active: Dictionary = streamer.get("_active")
	var expected: Dictionary = {}
	for y in range(-3, 4):
		var coord := start_chunk + Vector2i(4, y)
		var chunk_key := Grid.chunk_key(coord)
		if active.has(chunk_key) and not active_before.has(chunk_key):
			expected[chunk_key] = active[chunk_key]
	var additions := 0
	for k in active:
		if not active_before.has(k):
			additions += 1
	var reference := View.new()
	reference.painted_ground = live.painted_ground
	reference.hide()
	root.add_child(reference)
	var old := OldGate.new()
	old.fog = fog
	reference.set_fog_state(old)
	var output_identical := true
	for data in expected.values():
		reference.apply_chunk(data)
		output_identical = output_identical and _matches_tiles(live, reference, data.coord) \
			and fog.can_skip_unobserved_chunk(data.coord)
	check(drained and expected.size() == 7 and additions == 7 and output_identical)
	check(current.calls == 0 and current.skipped_chunks == 7 and old.calls == 7 * Grid.CHUNK_SIZE * Grid.CHUNK_SIZE)
	check(_edge_witness())
	print("UF_UNKNOWN_TERRAIN_BATCH_WORK chunks=%d old=%d new=%d" % [expected.size(), old.calls, current.calls])
	finish()

func _settled(streamer: Node) -> bool:
	var stable := 0
	for i in 500:
		await process_frame
		if (streamer.get("_pending") as Dictionary).is_empty() and (streamer.get("_ops") as Array).is_empty():
			stable += 1
			if stable >= 4:
				return true
		else:
			stable = 0
	return false

func _matches_tiles(a: ChunkView, b: ChunkView, coord: Vector2i) -> bool:
	var origin := Grid.chunk_to_world_origin(coord)
	for y in Grid.CHUNK_SIZE:
		for x in Grid.CHUNK_SIZE:
			var world := origin + Vector2i(x, y)
			if a.get_cell_source_id(world) != b.get_cell_source_id(world) \
					or a.get_cell_atlas_coords(world) != b.get_cell_atlas_coords(world):
				return false
	var paint_a := a.get("_paint") as Node
	var paint_b := b.get("_paint") as Node
	if paint_a == null or paint_b == null:
		return paint_a == paint_b
	var ap: Dictionary = paint_a.get("_pages")
	var bp: Dictionary = paint_b.get("_pages")
	if not ap.has(coord) or not bp.has(coord):
		return ap.has(coord) == bp.has(coord)
	var ai: Image = ap[coord].image
	var bi: Image = bp[coord].image
	return ai.get_data() == bi.get_data()

func _edge_witness() -> bool:
	var a := View.new()
	var b := View.new()
	for v in [a, b]:
		v.painted_ground = true
		v.hide()
		root.add_child(v)
	var f := Tiles.new()
	var ref := OldGate.new()
	ref.fog = f
	b.set_fog_state(ref)
	a.set_fog_state(f)
	var data := TerrainFixture.new()
	var coord := data.coord
	var start := Grid.chunk_to_world_origin(coord)
	var bad := start + Vector2i(1, 0)
	var actual := start + Vector2i(5, 1)
	a.apply_chunk(data)
	b.apply_chunk(data)
	var out := _matches_tiles(a, b, coord) and a.get_cell_source_id(bad) < 0
	f.mark_visible(actual, 4)
	a.apply_chunk(data)
	b.apply_chunk(data)
	out = out and _matches_tiles(a, b, coord) \
		and a.get_cell_atlas_coords(actual) == Vector2i(View.variant_for(actual), 2)
	f.clear_visible()
	a.apply_chunk(data)
	b.apply_chunk(data)
	out = out and _matches_tiles(a, b, coord) \
		and a.get_cell_atlas_coords(actual) == Vector2i(View.variant_for(actual), 11)
	# A fresh alternate provider can reveal a cell even with no recorded observations.
	var alternate := AlternateVisible.new()
	alternate.tile = actual
	var fresh := Tiles.new()
	fresh.bind_visibility_provider(alternate)
	ref.fog = fresh
	a.set_fog_state(fresh)
	a.apply_chunk(data)
	b.apply_chunk(data)
	out = out and _matches_tiles(a, b, coord) \
		and a.get_cell_atlas_coords(actual) == Vector2i(View.variant_for(actual), 2)
	a.set_fog_state(null)
	b.set_fog_state(null)
	a.apply_chunk(data)
	b.apply_chunk(data)
	return out and _matches_tiles(a, b, coord) and a.get_cell_atlas_coords(start).y == 2
