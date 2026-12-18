extends SceneTree

const Fog := preload("res://scripts/world/fog_controller.gd")
const Exploration := preload("res://scripts/world/exploration_state.gd")

class StableTerrain:
	extends RefCounted
	var count := 0

	func read_visible_fog_cell(_tile: Vector2i) -> Array:
		count += 1
		return [0, null, -1, -1]

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if OS.get_name() != "Windows":
		quit(2)
		return
	var a := Node2D.new()
	var b := Node2D.new()
	root.add_child(a)
	root.add_child(b)
	a.position = Exploration.tile_center_world(Vector2i(-1, 0))
	b.position = Exploration.tile_center_world(Vector2i(0, 0))
	var fog := Fog.new()
	var terrain := StableTerrain.new()
	fog.configure(null, terrain)
	fog.set_circle_radius(1)
	fog.set_colonists([a, b])
	var first := fog.refresh_visible()
	var initial := first == [Vector2i(-2, 0), Vector2i(-1, -1), Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(0, 0), Vector2i(0, -1), Vector2i(0, 1), Vector2i(1, 0)]
	var reads := terrain.count
	var unchanged := fog.refresh_visible().is_empty() and terrain.count == reads * 2
	b.position = Exploration.tile_center_world(Vector2i(1, 0))
	var moved := fog.refresh_visible() == [Vector2i(1, -1), Vector2i(1, 1), Vector2i(2, 0), Vector2i(0, -1), Vector2i(0, 1)]
	fog.state.clear_visible()
	fog.set_colonists([a])
	var restored := fog.refresh_after_exploration_restore() == [Vector2i(-2, 0), Vector2i(-1, -1), Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(0, 0), Vector2i(1, -1), Vector2i(1, 0), Vector2i(1, 1), Vector2i(2, 0)]
	var observed := fog.state.get_state(Vector2i(1, 0)) == 1 and fog.state.get_state(Vector2i(-1, 0)) == 2
	print("UF_FOG_VECTOR_UNION initial=%d reads=%d unchanged=%d moved=%d restored=%d memory=%d" % [int(initial), reads, int(unchanged), int(moved), int(restored), int(observed)])
	quit(0 if initial and reads == 8 and unchanged and moved and restored and observed else 1)
