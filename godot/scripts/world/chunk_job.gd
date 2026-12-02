extends RefCounted

## Background-only job. Must never touch Node, TileMapLayer, or VECSWorld.

const GeneratorScript = preload("res://scripts/world/chunk_generator.gd")

var mutex: Mutex = null
var results: Dictionary = {}

func run(coord: Vector2i, seed: int, job_id: int) -> void:
	var data: Object = GeneratorScript.generate(coord, seed)
	if mutex != null:
		mutex.lock()
	results[job_id] = data
	if mutex != null:
		mutex.unlock()
