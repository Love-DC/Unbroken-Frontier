extends Node2D

## One drag, one standing order. Only the controller can inspect or edit plants.
const Grid = preload("res://scripts/world/chunk_coords.gd")
const Tiles = preload("res://scripts/world/exploration_state.gd")
var active := false
var erase := false
var dragging := false
var origin: Vector2i
var cursor: Vector2i


func _ready() -> void:
	z_index = 100
	set_process(false)


func begin(removing: bool) -> void:
	cancel()
	active = true
	erase = removing
	get_parent().show_toast(tr("Drag to unmark bushes. Right click to cancel.") if erase
		else tr("Drag to mark berry bushes. Right click to cancel."), 5.0)


func cancel() -> void:
	active = false
	dragging = false
	set_process(false)
	queue_redraw()


func _process(_delta: float) -> void:
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		# A release over another control never commits a hidden drag.
		cancel()
		return
	var tile: Vector2i = get_parent().hover_tile()
	if cursor != tile:
		cursor = tile
		queue_redraw()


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
		queue_redraw()
	elif dragging:
		var count: int = get_parent().mark_berry_rect(origin, cursor, erase)
		get_parent().show_toast((tr("Bushes unmarked: %d") if erase else tr("Bushes marked: %d")) % count)
		cancel()
	return true


func _draw() -> void:
	var settings: Object = get_parent().work_settings
	if settings == null:
		return
	var size := float(Grid.TILE_SIZE)
	for tile in settings.berry_marks:
		var center := Tiles.tile_center_world(tile)
		draw_circle(center + Vector2(0, -5), 3.5, Color("173b30"))
		draw_circle(center + Vector2(0, -5), 2.2, Color("b5f58b"))
	if dragging:
		var rect := Rect2(Vector2(origin.min(cursor)) * size,
			Vector2((cursor - origin).abs() + Vector2i.ONE) * size)
		var tint := Color("ffb684") if erase else Color("b5f58b")
		draw_rect(rect, Color(tint, 0.18))
		draw_rect(rect, tint, false, 1.5)
