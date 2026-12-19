extends RefCounted

## A presentation-only projection. Each gameplay door remains one walkable tile.
const SHEET = preload("res://assets/art/facilities/door_closed.png")
const WALL = preload("res://assets/art/facilities/wood_tiles.png")
const TILE := 16
const JAMB := 2.25
const HOLD := .26
var doors := {}
var opening := {}
var _hold := {}


func clear() -> void:
	doors.clear()
	opening.clear()
	_hold.clear()


func erase(tile: Vector2i) -> void:
	doors.erase(tile)
	opening.erase(tile)
	_hold.erase(tile)


## Isolated pairs share a clear centre. Longer runs use independent split doors.
func _single_neighbour(tile: Vector2i) -> Vector2i:
	var found := tile
	for step in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		if doors.has(tile + step):
			if found != tile:
				return tile
			found = tile + step
	return found


func _mate(tile: Vector2i) -> Vector2i:
	var other := _single_neighbour(tile)
	return other if other != tile and _single_neighbour(other) == tile else tile


func _vertical(tile: Vector2i, mate: Vector2i, timber: Dictionary) -> bool:
	if tile != mate:
		return mate.x == tile.x
	var sides := int(timber.has(tile + Vector2i.LEFT)) + int(timber.has(tile + Vector2i.RIGHT))
	var ends := int(timber.has(tile + Vector2i.UP)) + int(timber.has(tile + Vector2i.DOWN))
	return ends > sides


## Probe only nine tiles per worker. Opening is measured in simulation seconds.
func advance(workers: Array, delta: float, timber: Dictionary) -> Array:
	if doors.is_empty() or delta <= 0.:
		return []
	var near := {}
	for worker in workers:
		var pos: Vector2 = worker.global_position / TILE
		var here := Vector2i(pos.floor())
		for y in range(here.y - 1, here.y + 2):
			for x in range(here.x - 1, here.x + 2):
				var tile := Vector2i(x, y)
				if not doors.has(tile):
					continue
				var mate := _mate(tile)
				var d := (pos - Vector2(tile) - Vector2(.5,.5)).abs()
				if _vertical(tile, mate, timber):
					d = Vector2(d.y,d.x)
				if d.x <= .65 and d.y <= 1.32:
					near[tile] = true
					near[mate] = true
	for tile in near:
		_hold[tile] = HOLD
	var dirty := []
	for tile in _hold.keys():
		var before: float = opening.get(tile, 0.)
		if not near.has(tile):
			_hold[tile] -= delta
		var target := 1. if _hold[tile] > 0. else 0.
		var after := move_toward(before, target, delta * (9. if target > 0. else 5.))
		if after != before:
			dirty.append(tile)
		if after == 0.:
			_hold.erase(tile)
			opening.erase(tile)
		else:
			opening[tile] = after
	return dirty


func _strip(canvas: Node2D, p: Vector2, vertical: bool, offset: float, length: float, src: Rect2, tint: Color) -> void:
	if length > .001:
		# Match the wall atlas ports at x=19..76 and y=3..92 of 96.
		var inset := (19. if vertical else 3.) * TILE / 96.
		var thickness := TILE - 2. * inset
		var start := p + (Vector2(inset, offset) if vertical else Vector2(offset, inset))
		canvas.draw_texture_rect_region(SHEET, Rect2(start, Vector2(length, thickness)), src, tint, vertical)


func draw_door(canvas: Node2D, tile: Vector2i, timber: Dictionary, tint := Color.WHITE) -> void:
	var mate := _mate(tile)
	var vertical := _vertical(tile, mate, timber)
	var p := Vector2(tile * TILE)
	var amount: float = opening.get(tile, 0.)
	var split := tile == mate
	var jamb := JAMB if split else 3.75
	var span := (8. if split else 16.) - jamb
	var visible := span * (1. - amount)
	var width := 88. * (1. - amount)
	if split or tile < mate:
		_strip(canvas, p, vertical, jamb, visible, Rect2(120.-width,0,width,106), tint)
		_strip(canvas, p, vertical, 0., jamb, Rect2(0,1,32,104), tint)
	if split or tile > mate:
		_strip(canvas, p, vertical, 16.-jamb-visible, visible, Rect2(120,0,width,106), tint)
		_strip(canvas, p, vertical, 16.-jamb, jamb, Rect2(208,1,32,104), tint)


func draw_wall(canvas: Node2D, tile: Vector2i, timber: Dictionary) -> void:
	var mask := int(timber.has(tile + Vector2i.LEFT)) | (int(timber.has(tile + Vector2i.RIGHT)) << 1) \
			| (int(timber.has(tile + Vector2i.UP)) << 2) | (int(timber.has(tile + Vector2i.DOWN)) << 3)
	var origin := Vector2((mask % 4) * 128 + 16, (mask >> 2) * 128 + 16)
	canvas.draw_texture_rect_region(WALL, Rect2(Vector2(tile * TILE), Vector2(TILE,TILE)),
			Rect2(origin, Vector2(96,96)))
