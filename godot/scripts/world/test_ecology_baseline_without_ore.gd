extends SceneTree

const Generator = preload("res://scripts/world/chunk_generator.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const Plants = preload("res://scripts/world/plant_types.gd")
const Stream = preload("res://scripts/world/chunk_streamer.gd")
const FIELDS := [
	"tiles", "plant_type", "plant_biomass", "plant_flags", "plant_updated",
	"corruption", "tree_id", "tree_growth", "tree_roots", "tree_updated",
]
var failures := 0
var checks := 0

func ck(ok: bool, detail: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", detail)

func _initialize() -> void:
	var seen_playable_ore := false
	var custom: Dictionary = Plants.table().duplicate(true)
	custom[Plants.WILD].max_biomass = float(custom[Plants.WILD].max_biomass) + 6.0
	for seed in [Coords.SEED, Coords.SEED + 117]:
		for corruption in [true, false]:
			for definitions in [{}, custom]:
				for coord in [Vector2i(0,0), Vector2i(-4,1), Vector2i(3,4), Vector2i(4,-2), Vector2i(4,-1), Vector2i(4,0)]:
					var complete := Generator.generate(coord, seed, definitions, corruption)
					var ecology := Generator.generate_ecology_baseline(coord, seed, definitions, corruption)
					var equal := true
					for field in FIELDS:
						equal = equal and complete.get(field) == ecology.get(field)
					ck(equal, "all historical channels match for %s %s %s" % [seed, corruption, coord])
					ck(ecology.surface_ore_ids.count(0) == 1024 and ecology.surface_ore_remaining.count(0) == 1024,
						"only real generation visits surface ore")
					seen_playable_ore = seen_playable_ore or complete.surface_ore_ids.count(0) < 1024
	ck(seen_playable_ore, "real generation still paints valid ore")
	var stream := Stream.new()
	var coord := Vector2i(3,4)
	var key := Coords.chunk_key(coord)
	var first := stream._get_ecology_baseline(key, coord)
	ck(is_same(first, stream._get_ecology_baseline(key, coord)), "existing cache still serves hits")
	stream.rebind_disk_provider(null, false)
	ck(stream._ecology_baseline_cache.is_empty(), "existing slot and corruption change still invalidates the cache")
	ck(stream._get_ecology_baseline(key, coord).corruption.count(0) == 1024, "new corruption policy is used on cache miss")
	stream.free()
	print("UF GRAPHICAL-FREE ECOLOGY BASELINE ", checks - failures, "/", checks)
	quit(int(failures > 0))
