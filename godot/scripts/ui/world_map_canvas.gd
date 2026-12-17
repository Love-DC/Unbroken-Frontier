extends Control
## Independent exploration-map canvas. The HUD owns opening, closing and world
## input isolation. Terrain reads exploration memory only. The optional live
## overlay receives positions already filtered by the current world.
const Memory = preload("res://scripts/world/exploration_state.gd")
const PlantTypes = preload("res://scripts/world/plant_types.gd")
const LEVELS: Array[int] = [64, 128, 256]
const PIXELS_PER_FRAME: int = 4096
const TERRAIN: Array[Color] = [
	Color("#344e65"), Color("#b8a77a"), Color("#637d43"),
	Color("#344d36"), Color("#8d8c85"), Color("#c6d2d3")]
const CORRUPTION := Color("#a052aa")
const IRON := Color("#e3b5a1")
const COPPER := Color("#e5a345")
const THREAT := Color("#ff5361")
signal jump_requested(tile: Vector2i)

var _memory: Object = null
var _center := Vector2i.ZERO
var _level: int = 1
var _origin := Vector2i.ZERO
var _next_pixel: int = 0
var _image: Image = null
var _texture: ImageTexture = null
var _elapsed: float = 0.0
var _dragging: bool = false
var _drag_fraction := Vector2.ZERO
var _hover_point: Variant = null
var _markers: Array[Vector2i] = []
var _camera_tile := Vector2i.ZERO
var _live_threat_provider: Callable
var _previous_visible_threats: Array[Vector2i] = []

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	clip_contents = true
	mouse_exited.connect(func() -> void: _hover_point = null)

func bind_memory(memory: Object, center: Vector2i, live_threat_provider: Callable = Callable()) -> void:
	_live_threat_provider = live_threat_provider
	_previous_visible_threats.clear()
	_hover_point = null
	_memory = memory
	_center = center
	_level = 1
	_dragging = false
	_drag_fraction = Vector2.ZERO
	_elapsed = 0.0
	_restart(true)

func unbind_memory() -> void:
	_hover_point = null
	_memory = null
	_image = null
	_texture = null
	_markers.clear()
	_previous_visible_threats.clear()
	_live_threat_provider = Callable()
	_dragging = false
	queue_redraw()


func set_markers(camera_tile: Vector2i, colonists: Array[Vector2i]) -> void:
	_camera_tile = camera_tile
	_markers = colonists.duplicate()
	queue_redraw()

func span() -> int:
	return LEVELS[_level]

func bounds() -> Rect2i:
	return Rect2i(_origin, Vector2i(span(), span()))

func set_center(tile: Vector2i) -> void:
	if _center == tile:
		return
	_center = tile
	_restart(true)

func change_zoom(direction: int, pointer: Variant = null) -> void:
	var next: int = clampi(_level + direction, 0, LEVELS.size() - 1)
	if next == _level:
		return
	var anchor: Variant = tile_at(pointer) if pointer is Vector2 else null
	_level = next
	if anchor is Vector2i:
		# Apply the same flooring as tile_at() after the scale changes.
		var rect := map_rect()
		var offset := Vector2i(((pointer - rect.position) / rect.size * float(span())).floor())
		@warning_ignore("integer_division")
		_center = anchor - offset + Vector2i(span() / 2, span() / 2)
	_restart(true)

func _restart(clear_display: bool) -> void:
	var side: int = span()
	_origin = _center - Vector2i(side / 2, side / 2)
	_image = Image.create_empty(side, side, false, Image.FORMAT_RGB8)
	_image.fill(Color.BLACK)
	_next_pixel = 0
	if clear_display:
		_texture = null
	queue_redraw()

## Uses only observations already stored in the colony's exploration memory.
func remembered_color(tile: Vector2i) -> Color:
	if _memory == null:
		return Color.BLACK
	var visibility: int = int(_memory.call("get_state", tile))
	if visibility == Memory.UNEXPLORED:
		return Color.BLACK
	var terrain_id: int = int(_memory.call("get_remembered_terrain", tile))
	var color: Color = TERRAIN[terrain_id] if terrain_id >= 0 and terrain_id < TERRAIN.size() else Color("#363c40")
	var plant: Dictionary = _memory.call("get_remembered_plant", tile)
	var ore: Dictionary = _memory.call("get_remembered_ore", tile)
	if bool(plant.get("corrupted", false)):
		color = CORRUPTION
	elif int(ore.get("ore_remaining", 0)) > 0:
		if int(ore.get("ore_id", 0)) == 1:
			color = IRON
		elif int(ore.get("ore_id", 0)) == 2:
			color = COPPER
	if visibility != Memory.VISIBLE:
		color = color.darkened(0.42)
	return color

## Returns the number of sampled cells, useful for deterministic budget tests.
func step_render(budget: int = PIXELS_PER_FRAME) -> int:
	if _image == null:
		return 0
	var side: int = span()
	var limit: int = mini(_next_pixel + clampi(budget, 0, PIXELS_PER_FRAME), side * side)
	var count: int = limit - _next_pixel
	while _next_pixel < limit:
		var local := Vector2i(_next_pixel % side, _next_pixel / side)
		_image.set_pixelv(local, remembered_color(_origin + local))
		_next_pixel += 1
	if count > 0 and _next_pixel == side * side:
		_texture = ImageTexture.create_from_image(_image)
		queue_redraw()
	return count

func _process(delta: float) -> void:
	if not is_visible_in_tree() or _memory == null:
		return
	var visible := _live_threat_tiles()
	if visible != _previous_visible_threats:
		_previous_visible_threats = visible
		queue_redraw()
	if step_render() > 0:
		return
	_elapsed += delta
	if _elapsed >= 1.0:
		_elapsed = 0.0
		_restart(false)

func map_rect() -> Rect2:
	var length: float = minf(size.x, size.y)
	return Rect2((size - Vector2(length, length)) * 0.5, Vector2(length, length))

func tile_at(point: Vector2) -> Variant:
	var rect: Rect2 = map_rect()
	if rect.size.x <= 0.0 or not rect.has_point(point):
		return null
	var local: Vector2 = (point - rect.position) / rect.size * float(span())
	return _origin + Vector2i(floori(local.x), floori(local.y))

## Native hover text uses the same observation record as map pixels.
## Unknown cells return before any resource or hazard accessor.
func _get_tooltip(at_position: Vector2) -> String:
	if _memory == null:
		return ""
	var tile: Variant = tile_at(at_position)
	if tile == null:
		return ""
	var state: int = int(_memory.call("get_state", tile))
	if state == Memory.UNEXPLORED:
		return tr("Map: unexplored")
	var lines := PackedStringArray()
	lines.append(tr("Map: currently visible") if state == Memory.VISIBLE else tr("Map: last seen (not current)"))
	var plant: Dictionary = _memory.call("get_remembered_plant", tile)
	if bool(plant.get("corrupted", false)):
		lines.append(tr("Corrupted land"))
	elif int(plant.get("species", 0)) == PlantTypes.BERRY_BUSH:
		lines.append(tr("Berry bush"))
	var ore: Dictionary = _memory.call("get_remembered_ore", tile)
	if int(ore.get("ore_remaining", 0)) > 0:
		match int(ore.get("ore_id", 0)):
			1: lines.append(tr("Iron vein"))
			2: lines.append(tr("Copper vein"))
	return "\n".join(lines)


## Godot caches a visible popup's initial text until the pointer moves.
## While the native popup is open, refresh only its label instead of querying
## the world canvas every frame or reopening the popup.
class ObservationTooltip extends Label:
	var refresh_text: Callable
	var _remaining := 0.0

	func _process(delta: float) -> void:
		if not is_visible_in_tree():
			return
		_remaining -= delta
		if _remaining > 0.0:
			return
		_remaining = 0.1
		var next_text: String = refresh_text.call() if refresh_text.is_valid() else ""
		if next_text != text:
			text = next_text


func _make_custom_tooltip(for_text: String) -> Object:
	var label := ObservationTooltip.new()
	label.theme_type_variation = &"TooltipLabel"
	label.text = for_text
	label.refresh_text = func() -> String:
		return _get_tooltip(_hover_point) if _hover_point is Vector2 else ""
	return label


func is_jump_allowed(tile: Vector2i) -> bool:
	return _memory != null and bool(_memory.call("is_explored", tile))

func _draw() -> void:
	var rect: Rect2 = map_rect()
	draw_rect(rect, Color.BLACK)
	if _texture == null:
		return
	draw_texture_rect(_texture, rect, false)
	# Never draw the comparison cache: re-read the live view, including
	# visibility changes or a world switch since the last process tick.
	for tile in _live_threat_tiles():
		_draw_threat_diamond(tile)
	# The existing location markers stay on top when overlays overlap.
	_draw_marker(Vector2i.ZERO, Color("#f2d891"), 4.0)
	_draw_marker(_camera_tile, Color.WHITE, 3.0)
	for tile in _markers:
		_draw_marker(tile, Color("#77dcf4"), 3.0)


func _live_threat_tiles() -> Array[Vector2i]:
	if _memory == null or not _live_threat_provider.is_valid():
		return []
	return _live_threat_provider.call()


func _draw_threat_diamond(tile: Vector2i) -> void:
	if not bounds().has_point(tile):
		return
	var point := _marker_center(tile)
	var diamond := PackedVector2Array([
		point + Vector2(0.0, -6.0), point + Vector2(6.0, 0.0),
		point + Vector2(0.0, 6.0), point + Vector2(-6.0, 0.0), point + Vector2(0.0, -6.0)])
	draw_polyline(diamond, Color.BLACK, 3.5, true)
	draw_polyline(diamond, THREAT, 1.8, true)


func _marker_center(tile: Vector2i) -> Vector2:
	var rect := map_rect()
	return rect.position + (Vector2(tile - _origin) + Vector2(0.5, 0.5)) * rect.size / float(span())


func _draw_marker(tile: Vector2i, color: Color, radius: float) -> void:
	if not bounds().has_point(tile):
		return
	var point := _marker_center(tile)
	draw_circle(point, radius + 1.0, Color.BLACK)
	draw_circle(point, radius, color)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_hover_point = event.position
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT or mb.button_index == MOUSE_BUTTON_MIDDLE:
			_dragging = mb.pressed
			_drag_fraction = Vector2.ZERO
		elif mb.pressed:
			if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
				change_zoom(-1, mb.position)
			elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				change_zoom(1, mb.position)
			elif mb.button_index == MOUSE_BUTTON_LEFT:
				var tile: Variant = tile_at(mb.position)
				if _texture != null and tile != null and is_jump_allowed(tile):
					jump_requested.emit(tile)
		accept_event()
	elif event is InputEventMouseMotion and _dragging:
		var motion: InputEventMouseMotion = event as InputEventMouseMotion
		if map_rect().size.x > 0.0:
			_drag_fraction -= motion.relative * float(span()) / map_rect().size.x
			var shift := Vector2i(_drag_fraction)
			if shift != Vector2i.ZERO:
				_drag_fraction -= Vector2(shift)
				set_center(_center + shift)
		accept_event()
