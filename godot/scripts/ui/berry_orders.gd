extends Node2D

## One drag, one standing order. Only the controller can inspect or edit plants.
const Grid = preload("res://scripts/world/chunk_coords.gd")
const Tiles = preload("res://scripts/world/exploration_state.gd")
const Content = preload("res://scripts/rules/active_content.gd")
var active := false
var erase := false
var farming := false
var stockpiling := false
var timber := false
# Only set when an Architect Zones button launched this temporary tool.
var returns_to_architect := false
var dragging := false
var origin: Vector2i
var cursor: Vector2i


## Pointer motion redraws only the translucent feedback. Existing zone marks
## are persisted draw commands on the parent and are rebuilt on their normal
## world-change notifications, not on every cursor tile in a drag.
class DragOutline extends Node2D:
	var outline := Rect2()
	var tint := Color.WHITE

	func configure(rect: Rect2, color: Color) -> void:
		if outline == rect and tint == color:
			return
		outline = rect
		tint = color
		queue_redraw()

	func clear() -> void:
		if outline.has_area():
			outline = Rect2()
			queue_redraw()

	func _draw() -> void:
		if outline.has_area():
			draw_rect(outline, Color(tint, 0.18))
			draw_rect(outline, tint, false, 1.5)


var _drag_outline: DragOutline


func _ready() -> void:
	z_index = 100
	_drag_outline = DragOutline.new()
	add_child(_drag_outline)
	set_process(false)


func begin(removing: bool, farm: bool = false, stockpile: bool = false, trees: bool = false) -> void:
	cancel()
	active = true
	erase = removing
	farming = farm
	stockpiling = stockpile
	timber = trees
	if timber:
		get_parent().show_toast(tr("Drag to clear timber priorities") if erase else tr("Drag over mature trees to prioritize timber"), 5.0)
		return
	if stockpiling:
		get_parent().show_toast(tr("Drag once to clear stockpile. Select the tool again for more. Right click to cancel.") if erase
			else tr("Drag once to mark stockpile. Select the tool again for more. Right click to cancel."), 5.0)
		return
	if farming:
		get_parent().show_toast(tr("Drag to remove growing zone") if erase else tr("Drag to mark growing zone"), 5.0)
		return
	var hint := tr("Drag to unmark bushes. Right click to cancel.") if erase \
		else tr("Drag to mark berry bushes. Right click to cancel.")
	if not Content.plants.is_empty():
		hint += "  + " + str(Content.plants[0].name).left(16)
		if Content.plants.size() > 1:
			hint += "…"
	get_parent().show_toast(hint, 5.0)


func cancel() -> void:
	active = false
	returns_to_architect = false
	dragging = false
	set_process(false)
	if _drag_outline != null:
		_drag_outline.clear()


func _process(_delta: float) -> void:
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		# A release over another control never commits a hidden drag.
		cancel()
		return
	var tile: Vector2i = get_parent().hover_tile()
	_move_drag_cursor(tile)


func _move_drag_cursor(tile: Vector2i) -> void:
	if dragging and cursor != tile:
		cursor = tile
		_update_drag_outline()


func _update_drag_outline() -> void:
	if _drag_outline == null or not dragging:
		return
	if get_parent().work_settings == null:
		_drag_outline.clear()
		return
	var size := float(Grid.TILE_SIZE)
	var rect := Rect2(Vector2(origin.min(cursor)) * size,
		Vector2((cursor - origin).abs() + Vector2i.ONE) * size)
	var tint := Color("ffb684") if erase else (Color("63b4ff") if stockpiling else (Color("58d58a") if farming else (Color("f6b35d") if timber else Color("b5f58b"))))
	_drag_outline.configure(rect, tint)


func handle_event(event: InputEvent) -> bool:
	if not active:
		return false
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		cancel()
		return true
	if not event is InputEventMouseButton:
		return false
	if event.button_index == MOUSE_BUTTON_RIGHT:
		cancel()
		return true
	if event.button_index != MOUSE_BUTTON_LEFT:
		return false
	cursor = Tiles.world_pos_to_tile(get_parent().screen_to_world(event.position))
	if event.pressed:
		origin = cursor
		dragging = true
		set_process(true)
		_update_drag_outline()
	elif dragging:
		if timber:
			var changed: int = get_parent().mark_timber_rect(origin, cursor, erase)
			get_parent().show_toast(tr("Timber marks changed: %d") % changed)
			cancel()
			return true
		if stockpiling:
			var changed: int = get_parent().mark_stockpile_rect(origin, cursor, erase)
			if changed > 0:
				get_parent().show_toast(tr("Stockpile tiles changed: %d") % changed)
			elif erase:
				get_parent().show_toast(tr("No stockpile tiles cleared. Drag over an existing stockpile."))
			else:
				get_parent().show_toast(_stockpile_add_rejection())
			cancel()
			return true
		var count: int = get_parent().mark_farm_rect(origin, cursor, erase) if farming else get_parent().mark_berry_rect(origin, cursor, erase)
		if farming:
			get_parent().show_toast(tr("Growing zone tiles changed: %d") % count)
		elif not erase and count == 0:
			get_parent().show_toast(tr("No new harvest marks. Choose a visible unmarked crop."))
		else:
			get_parent().show_toast((tr("Bushes unmarked: %d") if erase else tr("Bushes marked: %d")) % count)
		cancel()
	return true


# Only name a known single-tile reason. Never reveal designations in fog.
func _stockpile_add_rejection() -> String:
	if origin == cursor:
		if get_parent().tile_state(origin) != Tiles.VISIBLE:
			return tr("This tile is not visible. Move a resident closer before marking a stockpile.")
		var settings: Object = get_parent().work_settings
		if settings != null and settings.stockpile_tiles.has(origin):
			return tr("This tile is already a stockpile. Choose Stockpile again and drag across unmarked ground.")
		if not (get_parent().building_at(origin) as Dictionary).is_empty():
			return tr("A building or blueprint occupies this tile. Mark empty ground instead.")
		if not get_parent().is_tile_walkable(origin):
			return tr("Residents cannot walk here. Mark a nearby walkable tile for the stockpile.")
	return tr("No new stockpile tiles. Drag over visible open ground that is not already marked.")


func stockpile_paused_by_farm(tile: Vector2i) -> bool:
	var settings: Object = get_parent().work_settings
	return settings != null and settings.stockpile_tiles.has(tile) and settings.farm_marks.has(tile)


func stockpile_paused_by_placement(tile: Vector2i) -> bool:
	return stockpile_paused_by_farm(tile) or not (get_parent().building_at(tile) as Dictionary).is_empty()


func _draw() -> void:
	var settings: Object = get_parent().work_settings
	if settings == null:
		return
	var size := float(Grid.TILE_SIZE)
	var fog: Object = get_parent().get("fog")
	if fog != null and not settings.stockpile_tiles.is_empty():
		for key in fog.state.visible_keys():
			var tile := Tiles.tile_from_key(key)
			if not settings.stockpile_tiles.has(tile):
				continue
			var rect := Rect2(Vector2(tile) * size, Vector2(size, size))
			if stockpile_paused_by_placement(tile):
				# Keep the designation visible when farming or a footprint stops intake.
				draw_rect(rect.grow(-1.0), Color("ffb684"), false, 1.0)
				continue
			draw_rect(rect.grow(-1.0), Color(0.37, 0.71, 1.0, 0.19))
			draw_rect(rect.grow(-1.0), Color(0.37, 0.71, 1.0, 0.70), false, 1.0)
	if fog != null and not settings.timber_marks.is_empty():
		for key in fog.state.visible_keys():
			var tile := Tiles.tile_from_key(key)
			if settings.timber_marks.has(tile):
				draw_rect(Rect2(Vector2(tile) * size, Vector2(size, size)).grow(-1.0), Color("f6b35d"), false, 1.5)
	for tile in settings.farm_marks:
		var rect := Rect2(Vector2(tile) * size, Vector2(size, size))
		draw_rect(rect.grow(-1.0), Color(0.35, 0.80, 0.52, 0.13))
		draw_rect(rect.grow(-1.0), Color(0.35, 0.80, 0.52, 0.60), false, 1.0)
	for tile in settings.berry_marks:
		var center := Tiles.tile_center_world(tile)
		draw_circle(center + Vector2(0, -5), 3.5, Color("173b30"))
		draw_circle(center + Vector2(0, -5), 2.2, Color("b5f58b"))
