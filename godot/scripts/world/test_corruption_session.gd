extends SceneTree
## Run with a new, empty XDG_DATA_HOME with a directory basename starting uf-corruption-session-test.
const Launch = preload("res://scripts/rules/world_launch.gd")
const Scene = preload("res://scenes/game/colony_world.tscn")
const Rules = preload("res://scripts/world/frontier_threats.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Generator = preload("res://scripts/world/chunk_generator.gd")

var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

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

func run() -> void:
	if not OS.get_environment("XDG_DATA_HOME").get_file().begins_with("uf-corruption-session-test.") or DirAccess.dir_exists_absolute("user://saves"):
		push_error("Use new isolated test profile")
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
	var host := Node.new()
	root.add_child(host)
	current_scene = host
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
	for enabled in [false, true]:
		check(Launch.stage_new(root, {"uf.corruption": enabled}).get("ok", false), "staged production world launch")
		var world := Scene.instantiate()
		host.add_child(world)
		world.disable_camera_follow()
		world.get_node("Camera2D").position = Vector2(Coords.chunk_to_world_origin(coord) * Coords.TILE_SIZE)
		var chunk: Object = await wait_chunk(world, coord)
		if chunk == null:
			print(world.get_node("ChunkStreamer").call("get_debug_stats"))
			check(false, "normally streamed resident chunk")
			world.free()
			break
		check(chunk.corruption.has(1) == enabled, "natural corruption follows policy before first stream")
		var record := kill(world, chunk, source, enabled)
		if not enabled:
			off_record = record
		else:
			check(record == off_record, "identical real death record")
			var before := digest(chunk)
			check(not world.load_slot("missing_corruption_test").ok, "missing target refused")
			check(digest(chunk) == before and world.get_node("ChunkStreamer").get("_generate_corruption"), "refusal preserves current chunk and ON policy")
			check(world.load_slot("colony_1").ok, "production load slot reads previously saved OFF world")
			var rebound: Object = world.call("chunk_data", coord)
			check(rebound != null and not rebound.corruption.has(1) and not world.get_node("ChunkStreamer").get("_generate_corruption"), "correct policy before regen of resident chunk")
		if not enabled:
			check(world.save_slot("colony_1"), "write isolated OFF world")
		world.free()
		await process_frame
	print("Corruption Session: %d/%d" % [checks - failures, checks])
	quit(0 if failures == 0 else 1)
