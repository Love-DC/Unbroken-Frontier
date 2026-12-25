extends RefCounted

## One world-owned finger. The GUI has priority; the caller arms a raw press
## only after its matching emulated mouse press reached unhandled input.
const DRAG_PX_SQUARED := 64.0

var index := -1
var mode := ""
var generation := 0
var pending_mouse: Variant = null
var _origin := Vector2.ZERO
var _last := Vector2.ZERO
var _panning := false


func begin(event: InputEventScreenTouch, current_mode: String) -> bool:
	var matched := pending_mouse is Vector2 and event.position.is_equal_approx(pending_mouse)
	pending_mouse = null
	if not matched or current_mode.is_empty() or event.canceled or index != -1:
		return false
	generation += 1
	index = event.index
	mode = current_mode
	_origin = event.position
	_last = event.position
	_panning = false
	return true


func drag(position: Vector2) -> Vector2:
	if not _panning:
		if _origin.distance_squared_to(position) < DRAG_PX_SQUARED:
			return Vector2.ZERO
		_panning = true
	var delta := position - _last
	_last = position
	return delta


func finish(event: InputEventScreenTouch) -> bool:
	var tap := not event.canceled and not _panning \
		and _origin.distance_squared_to(event.position) < DRAG_PX_SQUARED
	reset()
	return tap


func reset() -> void:
	pending_mouse = null
	index = -1
	mode = ""
