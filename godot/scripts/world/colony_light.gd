extends Node

## Visual projection of the colony day, not a second simulation clock.
## Phase 0 is late morning. Re-evaluate from the save on every time change.
const Clock = preload("res://scripts/world/simulation_clock.gd")
const WorkerLight = preload("res://assets/art/colonists/worker_light.gdshader")
const Types = preload("res://scripts/world/building_types.gd")
const Grid = preload("res://scripts/world/power_grid.gd")
const World = preload("res://scripts/world/exploration_state.gd")
const TileSize := 16
const GlowSize := TileSize * 3

var _workers := ShaderMaterial.new()
var _ground: CanvasItem
var _land: Array[CanvasItem] = []
var _objects: Array[CanvasItem] = []
var _last_time := -1.0
var _colony: Object
var _fog: Object
var _lamps: Dictionary[String, Vector2i] = {}
var _powered_lamps: Array[Vector2i] = []
var _grid_dirty := false
var _night := 0.0
var _glow := GradientTexture2D.new()
var _lamp_layer: Node2D


func _ready() -> void:
	_lamp_layer = Node2D.new()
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
	var shades := Gradient.new()
	shades.set_color(0, Color(1.0, 0.79, 0.36, 1.0))
	shades.set_color(1, Color(1.0, 0.79, 0.36, 0.0))
	_glow.gradient = shades
	_glow.width = GlowSize
	_glow.height = GlowSize
	_glow.fill = GradientTexture2D.FILL_RADIAL
	_glow.fill_from = Vector2(0.5, 0.5)
	_glow.fill_to = Vector2(1.0, 0.5)
	var additive := CanvasItemMaterial.new()
	additive.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_lamp_layer.material = additive
	_lamp_layer.self_modulate = Color(1, 1, 1, 0)
	# Local world overlay only. Never tint the HUD or consume unobserved cells.
	add_child(_lamp_layer)
	_lamp_layer.draw.connect(_paint_lamps)


func _attach(worker: Node) -> void:
	if worker.has_method("set_worker_light"):
		worker.set_worker_light(_workers)


func _process(_delta: float) -> void:
	_bind_lamp_sources()
	if _grid_dirty:
		_refresh_lamp_grid()
	var seconds: float = get_parent().simulation_time()
	if seconds == _last_time:
		return
	_last_time = seconds
	var phase := fposmod(seconds, Clock.SECONDS_PER_COLONY_DAY) / Clock.SECONDS_PER_COLONY_DAY
	var angle := (phase - .12) * TAU
	var elevation := cos(angle)
	var daylight := smoothstep(-.43, .48, elevation)
	var next_night := 1.0 - daylight
	if next_night != _night:
		_night = next_night
		# Update only layer alpha; fog and power events own redraws.
		_lamp_layer.self_modulate = Color(1, 1, 1, _night * 0.38)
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


## Seed the lamp registry only at a scene/slot change. Subsequent updates
## inspect only the changed building, and invalidate grid power on topology.
func _bind_lamp_sources() -> void:
	var next_colony: Object = get_parent().get("colony")
	var next_fog: Object = get_parent().get("fog")
	if next_colony != _colony:
		if is_instance_valid(_colony):
			_colony.disconnect("building_changed", _lamp_building_changed)
			_colony.disconnect("power_setting_changed", _invalidate_lamp_grid)
		_colony = next_colony
		_lamps.clear()
		if is_instance_valid(_colony):
			_colony.connect("building_changed", _lamp_building_changed)
			_colony.connect("power_setting_changed", _invalidate_lamp_grid)
			for id: String in _colony.call("buildings_of_type", Types.TYPE_COPPER_WORK_LAMP):
				_lamp_building_changed(id, _colony.call("building_origin", id))
		_invalidate_lamp_grid()
	if next_fog != _fog:
		if is_instance_valid(_fog):
			_fog.disconnect("visible_tiles_changed", _repaint_lamps)
		_fog = next_fog
		if is_instance_valid(_fog):
			_fog.connect("visible_tiles_changed", _repaint_lamps)
		_repaint_lamps()


func _lamp_building_changed(id: String, origin: Vector2i) -> void:
	var record: Dictionary = _colony.call("get_building", id)
	if record.get("type", "") == Types.TYPE_COPPER_WORK_LAMP and record.get("state", "") == "complete":
		_lamps[id] = origin
	else:
		_lamps.erase(id)
	if not _lamps.is_empty() or not _powered_lamps.is_empty():
		_invalidate_lamp_grid()


func _invalidate_lamp_grid() -> void:
	_grid_dirty = true


func _refresh_lamp_grid() -> void:
	_grid_dirty = false
	_powered_lamps.clear()
	if not _lamps.is_empty():
		var power := Grid.evaluate_colony(_colony)
		for id: String in _lamps:
			if Grid.building_is_powered(power, id):
				_powered_lamps.append(_lamps[id])
	_lamp_layer.queue_redraw()


func _repaint_lamps() -> void:
	if not _powered_lamps.is_empty():
		_lamp_layer.queue_redraw()


func _paint_lamps() -> void:
	if _fog == null:
		return
	var world := get_parent()
	for lamp: Vector2i in _powered_lamps:
		# Observe neither the source nor its glow behind the same existing
		# visibility gate used for world selection. GPU clips at the window.
		if int(world.call("tile_state", lamp)) != World.VISIBLE:
			continue
		for y in range(-1, 2):
			for x in range(-1, 2):
				var tile := lamp + Vector2i(x, y)
				if int(world.call("tile_state", tile)) != World.VISIBLE:
					continue
				var spot := Rect2(Vector2(tile * TileSize), Vector2(TileSize, TileSize))
				var patch := Rect2(Vector2(Vector2i(x + 1, y + 1) * TileSize), spot.size)
				_lamp_layer.draw_texture_rect_region(_glow, spot, patch)
