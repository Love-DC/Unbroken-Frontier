class_name BlueprintPreview
extends Node2D

## MVP-03-A placement preview.
##
## Reads one ArchitectMode and paints what a click would do: the footprint
## outline plus a translucent copy of the sprite. It never decides anything --
## `valid` comes from ArchitectMode/ColonyState -- so a green frame and a
## successful click can never disagree.
##
## Illegal feedback is a red outline AND the reason text is available on the
## node (`preview_error`) for the HUD: a colour alone would not say whether the
## spot is occupied, out of range or overlapping another blueprint.

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")

const TILE_SIZE: int = 16
const VALID_COLOR := Color(0.45, 0.95, 0.45)
const INVALID_COLOR := Color(1.0, 0.35, 0.30)
const GHOST_ALPHA: float = 0.45

var _mode: Object = null
var _building_view: Node2D = null
var _signature: String = ""

## Test-facing: describes the last _draw(). `drawn_cells` is 0 while closed.
var draw_calls: int = 0
var drawn_preview: bool = false
var drawn_cells: int = 0
var drawn_origin: Vector2i = Vector2i.ZERO
var drawn_type_id: String = ""
var preview_valid: bool = false
var preview_error: String = ""
var drawn_color: Color = VALID_COLOR


func _ready() -> void:
	# Above the building layer, below HUD: the preview must never be hidden by
	# the very building it is about to become.
	z_index = 10


func set_mode(mode: Object) -> void:
	_mode = mode
	_signature = ""
	queue_redraw()


## Optional: when the building view is available the preview reuses its textures
## instead of duplicating the art table.
func set_building_view(view: Node2D) -> void:
	_building_view = view
	_signature = ""


func signature() -> String:
	return _mode_signature()


func _mode_signature() -> String:
	if _mode == null:
		return "none"
	var view: Dictionary = _mode.call("preview")
	if not bool(view.get("active", false)):
		return "closed"
	if bool(view.get("dragging", false)):
		return "%s|%s|%s" % [str(view.get("type_id", "")), str(view.get("cells", [])), str(view.get("allowed_cells", []))]
	return "%s|%d,%d|%s|%s" % [
		str(view.get("type_id", "")),
		int((view.get("origin") as Vector2i).x),
		int((view.get("origin") as Vector2i).y),
		str(bool(view.get("valid", false))),
		str(view.get("error", "")),
	]


func _process(_delta: float) -> void:
	var next: String = _mode_signature()
	if next != _signature:
		_signature = next
		queue_redraw()


func _draw() -> void:
	draw_calls += 1
	drawn_preview = false
	drawn_cells = 0
	drawn_type_id = ""
	preview_valid = false
	preview_error = ""
	if _mode == null:
		return
	var view: Dictionary = _mode.call("preview")
	if not bool(view.get("active", false)):
		return
	var type_id: String = str(view.get("type_id", ""))
	if type_id == "":
		return
	var origin: Vector2i = view.get("origin") as Vector2i
	var cells: Array = view.get("cells", [])
	preview_valid = bool(view.get("valid", false))
	preview_error = str(view.get("error", ""))
	drawn_color = VALID_COLOR if preview_valid else INVALID_COLOR
	drawn_preview = true
	drawn_cells = cells.size()
	drawn_origin = origin
	drawn_type_id = type_id

	if bool(view.get("dragging", false)):
		# A 12×12 placement sweep used to linearly scan the allowed list for
		# each tile. Index it once without changing preview order or legality.
		var allowed: Dictionary = {}
		for tile in view.get("allowed_cells", []):
			allowed[tile] = true
		for cell in cells:
			var tile: Vector2i = cell
			var color: Color = VALID_COLOR if allowed.has(tile) else INVALID_COLOR
			var cell_rect := Rect2(tile.x * TILE_SIZE, tile.y * TILE_SIZE, TILE_SIZE, TILE_SIZE)
			draw_rect(cell_rect, Color(color, 0.20))
			draw_rect(cell_rect, color, false, 1.5)
		return

	# Ghost sprite first, outline second: the frame has to stay readable on top
	# of its own texture.
	var rect: Rect2 = Rect2(
		origin.x * TILE_SIZE, origin.y * TILE_SIZE,
		BuildingTypesScript.footprint(type_id).x * TILE_SIZE,
		BuildingTypesScript.footprint(type_id).y * TILE_SIZE)
	# A flat tint under the ghost makes the verdict readable at a glance: green
	# means the click lands, red means it will be refused and the HUD explains
	# why. A colour alone is never the only feedback -- `preview_error` is the
	# reason text the HUD prints.
	draw_rect(rect, Color(drawn_color, 0.20), true)
	var tex: Texture2D = _texture_for(type_id)
	if tex != null:
		draw_texture_rect(tex, rect, false, Color(1, 1, 1, GHOST_ALPHA))
	for cell in cells:
		var tile: Vector2i = cell
		draw_rect(
			Rect2(tile.x * TILE_SIZE, tile.y * TILE_SIZE, TILE_SIZE, TILE_SIZE),
			drawn_color, false, 1.5
		)


func _texture_for(type_id: String) -> Texture2D:
	if _building_view != null and _building_view.has_method("texture_for"):
		return _building_view.call("texture_for", type_id) as Texture2D
	return null
