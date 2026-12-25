extends RefCounted

## Background-only job. Must never touch Node, TileMapLayer, or VECSWorld.

const GeneratorScript = preload("res://scripts/world/chunk_generator.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")

var mutex: Mutex = null
var results: Dictionary = {}
## Captured when the streamer creates this job on the main thread.
var _plant_definitions: Dictionary = PlantTypesScript.table()
var _generate_corruption: bool = true

# Capture policy before enqueue. A job from a previous world must never read
# mutable current-world rules while it is still executing on a worker.
func _init(generate_corruption: bool = true) -> void:
	_generate_corruption = generate_corruption

func run(coord: Vector2i, seed: int, job_id: int) -> void:
	var data: Object = GeneratorScript.generate(coord, seed, _plant_definitions, _generate_corruption)
	if mutex != null:
		mutex.lock()
	results[job_id] = data
	if mutex != null:
		mutex.unlock()
