extends Node2D

## One byte per rendered tile, padded by one cell from each neighbour.
## Use the view's fog-filtered atlas, never the live terrain data.
const Grid = preload("res://scripts/world/chunk_coords.gd")
const Paint = preload("res://assets/art/terrain/frontier_ground.png")
const GroundShader = preload("res://assets/art/terrain/painted_ground.gdshader")
const N := Grid.CHUNK_SIZE
const PADDED := N + 2
var _pages: Dictionary = {}
var _dirty: Dictionary = {}


func _ready() -> void:
	assert(N == 32) # Shader UVs use a 34x34 page.


func _invalidate(coord: Vector2i) -> void:
	if _dirty.is_empty():
		_flush.call_deferred()
	_dirty[coord] = true


func _touch_border(coord: Vector2i, local: Vector2i) -> void:
	var dx := -1 if local.x == 0 else (1 if local.x == N - 1 else 0)
	var dy := -1 if local.y == 0 else (1 if local.y == N - 1 else 0)
	if dx != 0:
		_invalidate(coord + Vector2i(dx, 0))
	if dy != 0:
		_invalidate(coord + Vector2i(0, dy))
	if dx != 0 and dy != 0:
		_invalidate(coord + Vector2i(dx, dy))


func write(tile: Vector2i, row: int) -> void:
	var coord := Grid.world_to_chunk(tile)
	var value := 0 if row < 0 or row == 6 else row + 1
	if not _pages.has(coord):
		if value == 0:
			return
		_pages[coord] = {"image": Image.create_empty(PADDED, PADDED, false, Image.FORMAT_R8),
			"sprite": null, "count": 0}
	var page: Dictionary = _pages[coord]
	var local := tile - Grid.chunk_to_world_origin(coord)
	var pixel := local + Vector2i.ONE
	var img: Image = page.image
	var old := roundi(img.get_pixelv(pixel).r * 255.0)
	if old == value:
		return
	page.count += int(value != 0) - int(old != 0)
	img.set_pixelv(pixel, Color8(value, 0, 0))
	_invalidate(coord)
	_touch_border(coord, local)


func _copy_edge(img: Image, origin: Vector2i, pixel: Vector2i) -> void:
	var tile := origin + pixel - Vector2i.ONE
	var row: int = get_parent().rendered_atlas(tile)
	img.set_pixelv(pixel, Color8(0 if row < 0 or row == 6 else row + 1, 0, 0))


func _flush() -> void:
	for coord in _dirty:
		if not _pages.has(coord):
			continue
		var page: Dictionary = _pages[coord]
		var sprite: Sprite2D = page.sprite
		if page.count == 0:
			if sprite != null:
				sprite.queue_free()
			_pages.erase(coord)
			continue
		var origin := Grid.chunk_to_world_origin(coord)
		var img: Image = page.image
		for i in PADDED:
			_copy_edge(img, origin, Vector2i(i, 0))
			_copy_edge(img, origin, Vector2i(i, PADDED - 1))
			if i > 0 and i < PADDED - 1:
				_copy_edge(img, origin, Vector2i(0, i))
				_copy_edge(img, origin, Vector2i(PADDED - 1, i))
		if sprite == null:
			sprite = Sprite2D.new()
			sprite.texture = ImageTexture.create_from_image(img)
			sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			sprite.centered = false
			sprite.region_enabled = true
			sprite.region_rect = Rect2(1, 1, N, N)
			sprite.position = Vector2(origin) * Grid.TILE_SIZE
			sprite.scale = Vector2.ONE * Grid.TILE_SIZE
			var mat := ShaderMaterial.new()
			mat.shader = GroundShader
			mat.set_shader_parameter("paint", Paint)
			mat.set_shader_parameter("origin", Vector2(origin))
			sprite.material = mat
			add_child(sprite)
			page.sprite = sprite
		else:
			sprite.texture.update(img)
	_dirty.clear()
	set_process(false)
