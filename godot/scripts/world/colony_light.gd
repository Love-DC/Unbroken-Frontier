extends Node

## Visual preview only. This is not the calendar or a new simulation clock.
## Phase 0 is late morning. Re-evaluate from the save on every time change.
@export_range(1., 86400., 1.) var cycle_seconds := 600.0
const WorkerLight = preload("res://assets/art/colonists/worker_light.gdshader")

var _workers := ShaderMaterial.new()
var _ground: CanvasItem
var _land: Array[CanvasItem] = []
var _objects: Array[CanvasItem] = []
var _last_time := -1.0


func _ready() -> void:
	var world := get_parent()
	_ground = world.get_node("TileMapLayer")
	for layer in ["PlantLayer", "TreeLayer"]:
		_land.append(world.get_node(layer))
	for layer in ["OreLayer", "FaunaLayer", "ItemLayer", "BuildingLayer"]:
		_objects.append(world.get_node(layer))
	_workers.shader = WorkerLight
	var people := world.get_node("Colonists")
	for worker in people.get_children():
		_attach(worker)
	people.child_entered_tree.connect(_attach)


func _attach(worker: Node) -> void:
	if worker.has_method("set_worker_light"):
		worker.set_worker_light(_workers)


func _process(_delta: float) -> void:
	var seconds: float = get_parent().simulation_time()
	if seconds == _last_time:
		return
	_last_time = seconds
	var phase := fposmod(seconds, cycle_seconds) / cycle_seconds
	var angle := (phase - .12) * TAU
	var elevation := cos(angle)
	var daylight := smoothstep(-.43, .48, elevation)
	var horizon := 1.0 - smoothstep(.0, .52, absf(elevation))
	var warm := Color(1.06, .72, .50) if sin(angle) > 0. else Color(1.0, .80, .72)
	var light := Color(.41, .54, .79).lerp(Color.WHITE, daylight).lerp(warm, horizon * .88)
	_ground.modulate = light
	for layer in _land:
		layer.modulate = light.lerp(Color.WHITE, .13)
	for layer in _objects:
		layer.modulate = light.lerp(Color.WHITE, .42)
	# A single local material per colony. No per-colonist light nodes or
	# shadow sprites. Selection rings, cargo badges and the HUD stay neutral.
	_workers.set_shader_parameter("sun", Vector2(-sin(angle) * .30, daylight))
	_workers.set_shader_parameter("ambient", Vector3(light.r, light.g, light.b))
