extends SceneTree

## Render the shipping ArchitectMode and BlueprintPreview at the batch limit.
## Only placement legality is controlled; no game save or external assets needed.
const Mode = preload("res://scripts/world/architect_mode.gd")
const Preview = preload("res://scripts/world/blueprint_preview.gd")
const BASE := Vector2i(2, 2)
const SIDE := 12
var checks: int = 0

class AlternateFloor extends RefCounted:
	var flip: bool = false

	func can_place(_type_id: String, tile: Vector2i) -> Dictionary:
		return {"ok": ((tile.x + tile.y) % 2 == 0) != flip}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Run the batch preview colors check with a real rendering window.")
		quit(1)
		return
	var deadline := create_timer(12.0)
	deadline.timeout.connect(func(): quit(1))
	var backing := ColorRect.new()
	backing.color = Color.BLACK
	backing.size = Vector2(360, 360)
	root.add_child(backing)
	var placement := AlternateFloor.new()
	var mode := Mode.new()
	mode.set_colony(placement)
	var preview := Preview.new()
	root.add_child(preview)
	preview.set_mode(mode)
	var armed := bool(mode.choose_type("wood_floor").get("ok", false)) and mode.begin_drag(BASE)
	mode.set_origin(BASE + Vector2i(SIDE - 1, SIDE - 1))
	var initial := await _capture()
	_check(armed and preview.drawn_preview and preview.drawn_cells == SIDE * SIDE)
	_check(_matches(initial, false))
	placement.flip = true
	var revised := await _capture()
	_check(_matches(revised, true))
	mode.close()
	var closed := await _capture()
	var sample := _sample(closed, BASE)
	_check(not preview.drawn_preview and sample.r < 0.02 and sample.g < 0.02)
	print("UF_BATCH_PREVIEW_COLORS checks=%d/4" % checks)
	quit(0 if checks == 4 else 1)


func _capture() -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	await process_frame
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _sample(frame: Image, tile: Vector2i) -> Color:
	if frame == null:
		return Color(1.0, 1.0, 1.0)
	# Convert logical canvas pixels into backing image pixels so Windows screen
	# scaling cannot move the point onto a different tile.
	var logical := Vector2(tile * 16 + Vector2i(8, 8))
	var size := root.get_visible_rect().size
	if size.x < 224.0 or size.y < 224.0:
		return Color(1.0, 1.0, 1.0)
	var pixel := Vector2i(logical * Vector2(frame.get_size()) / size)
	if not Rect2i(Vector2i.ZERO, frame.get_size()).has_point(pixel):
		return Color(1.0, 1.0, 1.0)
	return frame.get_pixelv(pixel)


func _matches(frame: Image, flip: bool) -> bool:
	for y in SIDE:
		for x in SIDE:
			var tile := BASE + Vector2i(x, y)
			var c := _sample(frame, tile)
			var should_be_green := ((tile.x + tile.y) % 2 == 0) != flip
			if should_be_green:
				if c.g <= c.r + 0.035:
					return false
			elif c.r <= c.g + 0.035:
				return false
	return true


func _check(ok: bool) -> void:
	if ok:
		checks += 1
