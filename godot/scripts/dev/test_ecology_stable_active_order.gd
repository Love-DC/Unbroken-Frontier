extends SceneTree

const Streamer := preload("res://scripts/world/chunk_streamer.gd")
const Chunk := preload("res://scripts/world/chunk_data.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if OS.get_name() != "Windows":
		quit(2)
		return
	var stream := Streamer.new()
	var active: Dictionary = stream.get("_active")
	for x: int in [1, -1, 0]:
		var chunk := Chunk.new(Vector2i(x, 0))
		active[chunk.key] = chunk
	stream.update_ecology(0.0)
	var first: Array = stream.get("_simulation_key_order")
	var ordered: bool = first == ["-1,0", "0,0", "1,0"]
	stream.update_fauna(0.0)
	var second: Array = stream.get("_simulation_key_order")
	var same: bool = is_same(first, second)
	stream.update_ecology(0.0)
	var independent: bool = int(stream.get("_ecology_cursor")) == 1 and int(stream.get("_fauna_cursor")) == 2
	active.erase("0,0")
	var swap := Chunk.new(Vector2i(2, 0))
	active[swap.key] = swap
	stream.update_fauna(0.0)
	var third: Array = stream.get("_simulation_key_order")
	var replaced: bool = third == ["-1,0", "1,0", "2,0"] and not is_same(second, third) and second == ["-1,0", "0,0", "1,0"]
	active.clear()
	var cold := Chunk.new(Vector2i(4, -1))
	active[cold.key] = cold
	stream.update_ecology(0.0)
	var after_cold: Array = stream.get("_simulation_key_order")
	var rebound: bool = after_cold == ["4,-1"] and not is_same(third, after_cold)
	print("UF_ECOLOGY_ACTIVE_ORDER ordered=%d stable=%d independent=%d replaced=%d rebound=%d" % [int(ordered), int(same), int(independent), int(replaced), int(rebound)])
	stream.free()
	quit(0 if ordered and same and independent and replaced and rebound else 1)
