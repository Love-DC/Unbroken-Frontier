extends SceneTree

## Headless, no profile data. One index per observed chunk and refresh.
const Fog := preload("res://scripts/world/fog_controller.gd")
const Streamer := preload("res://scripts/world/chunk_streamer.gd")
const Data := preload("res://scripts/world/chunk_data.gd")
const Fauna := preload("res://scripts/world/fauna_ecology.gd")
const Types := preload("res://scripts/world/fauna_types.gd")

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var stream := Streamer.new()
	var west := Data.new(Vector2i(-1, 0))
	var east := Data.new(Vector2i.ZERO)
	var tile := Vector2i(-1, 0)
	var first := {"id": "a", "pos": [-1, 0], "species": Types.HERBIVORE, "age": 100.0, "sex": Types.SEX_MALE}
	var other := {"id": "b", "pos": [-1, 0], "species": Types.HERBIVORE, "age": 0.0, "sex": Types.SEX_FEMALE}
	west.fauna_animals.assign([other, first, other.merged({"id": "a"}, true)])
	stream.set("_active", {"-1,0": west, "0,0": east})
	var actor := Node2D.new()
	root.add_child(actor)
	actor.position = Vector2(-8, 8)
	var fog := Fog.new()
	fog.configure(null, stream)
	fog.set_circle_radius(2)
	fog.set_colonists([actor])
	fog.refresh_visible()
	var seen := fog.state.get_remembered_fauna(tile)
	var ok: bool = seen.male and seen.mature and seen.code == stream.fauna_memory_code(tile)
	ok = ok and is_same(Fauna.index_herd(west)[tile], Fauna.animal_at(west, tile))
	first.pos = [0, 0]
	west.fauna_animals.clear()
	east.fauna_animals.append(first)
	fog.refresh_visible()
	ok = ok and fog.state.get_remembered_fauna(tile).code == 0 and fog.state.get_remembered_fauna(Vector2i.ZERO) == seen
	fog.set_colonists([])
	east.fauna_animals.clear()
	fog.refresh_visible()
	ok = ok and fog.state.get_remembered_fauna(Vector2i.ZERO) == seen
	fog.set_colonists([actor])
	fog.refresh_visible()
	ok = ok and fog.state.get_remembered_fauna(Vector2i.ZERO).code == 0
	actor.free()
	stream.free()
	print("Fog herd tie, movement, memory and removal: ", ok)
	quit(0 if ok else 1)
