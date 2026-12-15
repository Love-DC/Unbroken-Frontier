extends Control

## Screen-space overlay for multi-selection: the drag rectangle and a ring
## around every selected colonist. Draws only; the controller owns all state.
## Lives on its own CanvasLayer below the HUD so it never eats mouse events.

var controller: Object = null
var drag_active: bool = false
var drag_start: Vector2 = Vector2.ZERO
var drag_current: Vector2 = Vector2.ZERO
var _last_signature: String = ""
var _markers: Array = []


func _ready() -> void:
	name = "SelectionOverlay"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(_delta: float) -> void:
	if controller == null or not controller.has_method("selection_overlay_signature"):
		return
	var signature: String = str(controller.call("selection_overlay_signature", drag_active, drag_start, drag_current))
	_markers = []
	if controller.has_method("order_marker_points"):
		_markers = controller.call("order_marker_points") as Array
	var parts: PackedStringArray = [signature]
	for m_v in _markers:
		var m: Dictionary = m_v as Dictionary
		var pv: Variant = controller.call("world_to_screen", m.get("pos", Vector2.ZERO))
		var p: Vector2 = pv as Vector2 if pv is Vector2 else Vector2.ZERO
		parts.append("%s:%d:%d:%s" % [str(m.get("kind", "")), int(p.x), int(p.y), str(m.get("queued", false))])
		if parts.size() > 48:
			break
	var full: String = "|".join(parts)
	if full == _last_signature:
		return
	_last_signature = full
	queue_redraw()


func _draw() -> void:
	if controller == null:
		return
	var view_size: Vector2 = size
	if view_size.x <= 0.0 or view_size.y <= 0.0:
		view_size = get_viewport_rect().size
	# Rings around every selected colonist (primary selection in brighter gold).
	var ids: Array = controller.call("selected_colonist_ids") as Array
	var primary: String = str(controller.call("selected_colonist_id"))
	for id_v in ids:
		var id: String = str(id_v)
		var screen: Variant = controller.call("colonist_screen_position", id)
		if not (screen is Vector2):
			continue
		var pos: Vector2 = screen as Vector2
		if pos.x < -24.0 or pos.y < -24.0 or pos.x > view_size.x + 24.0 or pos.y > view_size.y + 24.0:
			continue
		var primary_sel: bool = id == primary
		var ring := Color(1.0, 0.86, 0.32, 0.98) if primary_sel else Color(0.42, 0.88, 1.0, 0.95)
		draw_arc(pos + Vector2(0.0, -1.0), 15.0, 0.0, TAU, 28, Color(0.03, 0.05, 0.06, 0.75), 4.5, true)
		draw_arc(pos + Vector2(0.0, -1.0), 15.0, 0.0, TAU, 28, ring, 2.4, true)
		if ids.size() > 1:
			var idx: int = ids.find(id_v)
			if idx >= 0:
				var badge := Vector2(pos.x + 12.0, pos.y - 13.0)
				draw_circle(badge, 8.0, Color(0.04, 0.07, 0.08, 0.92))
				draw_arc(badge, 8.0, 0.0, TAU, 16, ring, 1.6, true)
				draw_string(ThemeDB.fallback_font, badge + Vector2(-3.0 + (0.0 if idx < 9 else -3.0), 4.5),
					str(idx + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, ring)
	# Order destination markers: bold ring = current order, faded = queued.
	# Colour/shape tells the order kind (move / explore / work) without text.
	for m_v in _markers:
		var m: Dictionary = m_v as Dictionary
		var screen: Variant = controller.call("world_to_screen", m.get("pos", Vector2.ZERO))
		if not (screen is Vector2):
			continue
		var p: Vector2 = screen as Vector2
		if p.x < -24.0 or p.y < -24.0 or p.x > view_size.x + 24.0 or p.y > view_size.y + 24.0:
			continue
		var kind: String = str(m.get("kind", "move"))
		var queued: bool = bool(m.get("queued", false))
		var col := Color(1.0, 0.86, 0.32, 0.97)
		if kind == "explore":
			col = Color(0.42, 0.88, 1.0, 0.97)
		elif kind == "mine":
			col = Color(1.0, 0.52, 0.36, 0.97)
		elif kind == "pickup":
			col = Color(0.66, 0.95, 0.55, 0.97)
		if queued:
			col.a = 0.62
		var r: float = 6.0 if queued else 10.0
		draw_arc(p, r + 1.2, 0.0, TAU, 22, Color(0.03, 0.05, 0.06, 0.8), 4.2, true)
		draw_arc(p, r + 1.2, 0.0, TAU, 22, col, 2.2, true)
		match kind:
			"move":
				draw_circle(p, 2.4, col)
			"explore":
				draw_arc(p, 3.4, 0.0, TAU, 14, col, 1.8, true)
				draw_line(p + Vector2(5.0, 0.0), p + Vector2(r + 8.0, 0.0), col, 2.0, true)
			_:
				draw_rect(Rect2(p - Vector2(4.0, 4.0), Vector2(8.0, 8.0)), col, false, 2.0)
	if drag_active:
		var rect: Rect2 = Rect2(drag_start, drag_current - drag_start).abs()
		draw_rect(rect, Color(0.35, 0.86, 1.0, 0.14), true)
		draw_rect(rect, Color(0.55, 0.93, 1.0, 0.95), false, 2.0)
		var label: String = "%s x %s" % [str(int(rect.size.x)), str(int(rect.size.y))]
		draw_string(ThemeDB.fallback_font, rect.position + Vector2(4.0, -6.0), label,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.85, 0.97, 1.0, 0.95))
