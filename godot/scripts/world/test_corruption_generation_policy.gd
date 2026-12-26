extends SceneTree

const Generator = preload("res://scripts/world/chunk_generator.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Ecology = preload("res://scripts/world/plant_ecology.gd")
const Rules = preload("res://scripts/world/frontier_threats.gd")
const CTest = "CORRUPTION_GENERATION"

var _checks: int = 0
var _failures: int = 0
var _effect_calls: int = 0

func _initialize() -> void:
	var generate := Callable(Generator, "generate")
	var supports_policy := generate.get_argument_count() == 4
	_check(supports_policy, "new chunk generator has an explicit policy")
	var row: Dictionary = {}
	var default_chunk: Object = null
	var plant_index: int = -1
	for y: int in range(10, 16):
		for x: int in range(10, 16):
			row = Rules.candidate(Vector2i(x, y))
			if row.is_empty():
				continue
			var candidate_tile := Vector2i(int(row["x"]), int(row["y"]))
			var coords := Coords.world_to_chunk(candidate_tile)
			default_chunk = Generator.generate(coords)
			plant_index = _masked_plant_index(default_chunk)
			if plant_index >= 0:
				break
		if plant_index >= 0:
			break
	_check(plant_index >= 0, "deterministic region has a monster and a corruption-masked plant")
	if plant_index < 0:
		_finish()
		return
	var coord: Vector2i = default_chunk.coord
	var enabled: Object = generate.call(coord, Coords.SEED, {}, true) if supports_policy else Generator.generate(coord)
	var disabled: Object = generate.call(coord, Coords.SEED, {}, false) if supports_policy else Generator.generate(coord)
	var other_disabled: Object = generate.call(coord, Coords.SEED, {}, false) if supports_policy else Generator.generate(coord)
	print("[CORRUPTION_GENERATION_DEFAULT] ", coord, " ", Ecology.signature(default_chunk))
	_check(Ecology.signature(default_chunk) == Ecology.signature(enabled)
			and default_chunk.tree_id == enabled.tree_id, "default retains enabled ecology")
	_check(Ecology.signature(disabled) == Ecology.signature(other_disabled)
			and other_disabled.tree_id == disabled.tree_id, "disabled generation is deterministic")
	_check(default_chunk.corruption[plant_index] == 1 and default_chunk.plant_type[plant_index] == 0,
			"enabled corruption excludes vegetation")
	_check(Ecology.count_corrupted(disabled) == 0 and disabled.plant_type[plant_index] > 0
			and disabled.plant_history_events.is_empty(), "disabled skips natural corruption instead of clearing it later")
	_check(default_chunk.tiles == disabled.tiles and default_chunk.surface_ore_ids == disabled.surface_ore_ids
			and default_chunk.surface_ore_remaining == disabled.surface_ore_remaining, "terrain and ore unaffected")
	var region := Vector2i(int(row["rx"]), int(row["ry"]))
	_check(Rules.candidate(region) == row, "spawn candidate unaffected by generation setting")
	var threats := Rules.new()
	var id: String = row["id"]
	_check(threats.introduce(row), "monster can be introduced normally")
	var before := Ecology.signature(disabled)
	_check(threats.hit(id, Rules.MONSTER_HP, _policy_noop).get("dead", false)
			and _effect_calls == 1 and Ecology.signature(disabled) == before,
			"existing no-op death effect commits the kill without mutating ecology")
	var restored := Rules.new()
	var payload: Variant = JSON.parse_string(JSON.stringify(threats.serialize()))
	_check(restored.deserialize(payload, {}) and restored.has_region(region)
			and restored.living().is_empty() and not restored.introduce(row), "death remains recorded across a round trip")
	_finish()

func _masked_plant_index(data: Object) -> int:
	var origin: Vector2i = Coords.chunk_to_world_origin(data.coord)
	for i: int in data.corruption.size():
		if data.corruption[i] == 0:
			continue
		var wx: int = origin.x + (i % Coords.CHUNK_SIZE)
		var wy: int = origin.y + floori(float(i) / Coords.CHUNK_SIZE)
		if Ecology.baseline_species_at(wx, wy, int(data.tiles[i]), Coords.SEED) != 0:
			return i
	return -1

func _policy_noop(_tile: Vector2i, _radius: int) -> bool:
	_effect_calls += 1
	return true

func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
	print("[", CTest, "_CHECK] ", str(ok), " ", label)

func _finish() -> void:
	print("[", CTest, "_RESULT] checks=", _checks, " failures=", _failures)
	quit(0 if _failures == 0 else 1)
