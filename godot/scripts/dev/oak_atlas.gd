extends RefCounted

## Offline oak mill. All coordinates are in 96px module space. The beam has
## a 58px cross-section, a 36px exposed top and a 54px recessed front.
const INK := Color("291f19")
const LIGHT := Color("ecc58c")
var grain: Image


func _init(source: Image) -> void:
	source.resize(384,384,Image.INTERPOLATE_LANCZOS)
	grain = Image.create(96,384,false,Image.FORMAT_RGBA8)
	# One periodic strip for every joint. Both ends sample the same fibre.
	for y in 384:
		for x in 96:
			var a := source.get_pixel(144+x,y)
			var b := source.get_pixel(49+x,y)
			grain.set_pixel(x,y,a.lerp(b,smoothstep(12.,83.,x)) if x < 95 else source.get_pixel(144,y))


func _oak(along: int, across: int, shade := 1.) -> Color:
	var c := grain.get_pixel(posmod(along,96),posmod(across,384))
	# A single material palette, including the bevels and the door.
	var fibre := (c.r - .61) * .55
	return Color((c.r+fibre)*shade,(c.g+.046+fibre*.8)*shade,(c.b+.069+fibre*.55)*shade)


func _front(x: int, y: int) -> Color:
	var board := (x+12) % 24
	var value := .36 + .22 * smoothstep(44.,63.,y) - .13 * smoothstep(75.,91.,y)
	var c := _oak(y, x % 95 + 120, value)
	if y < 45:
		return _oak(x,45,.48) if y < 43 else INK
	if board == 0 or board == 1 or y >= 90:
		return INK
	if board == 2 or y == 86:
		return c.lerp(LIGHT,.16)
	return c


## Project one continuous top silhouette before adding the front. At elbows
## the cut runs diagonally from the outside corner to the inside corner.
func wall(mask: int) -> Image:
	var tile := Image.create(96,96,false,Image.FORMAT_RGBA8)
	var west := bool(mask & 1)
	var east := bool(mask & 2)
	var north := bool(mask & 4)
	var south := bool(mask & 8)
	var left := 0 if west else 19
	var right := 96 if east else 77
	var elbow := (west != east) and (north != south)
	for x in range(left,right):
		var core := x >= 19 and x < 77
		var top := 0 if north and core else 3
		var through := south and core
		var foot := 96 if through else 93
		for y in range(top,foot):
			var end := (not west and x < 22) or (not east and x >= 74)
			var side := (x < 22 or x >= 74) and core and (y < 4 or y >= 38 and through)
			var c: Color
			if end or side or (top == 3 and y < 6):
				c = INK
			elif not through and y >= 39:
				c = _front(x,y)
			else:
				var vertical := core and ((not west and not east) or (north and y < 36) or (south and y >= 34))
				var mitre := 100.
				if elbow and core:
					var u := float(x-19 if east else 76-x) / 57.
					mitre = y - (3. + u * 35. if south else 38. - u * 35.)
					vertical = mitre > 0. if south else mitre < 0.
				c = _oak(y,x-19) if vertical else _oak(x,y)
				if not through and y >= 36:
					c = c.lerp(INK,.72)
				elif not through and y >= 33:
					c = c.lerp(LIGHT,.42)
				elif (y in [6,7] and top == 3) or (vertical and x in [22,23]):
					c = c.lerp(LIGHT,.52)
				elif vertical and x >= 70:
					c = c.lerp(INK,.42)
				if absf(mitre) < 3.5:
					c = c.lerp(LIGHT,.42 * (1.-smoothstep(0.,1.6,absf(mitre-1.6))))
					c = c.lerp(INK,.80 * (1.-smoothstep(.2,1.65,absf(mitre))))
			tile.set_pixel(x,y,c)
	if mask == 0:
		_post(tile,Rect2i(19,3,58,90))
	elif mask == 1 or mask == 2:
		_post(tile,Rect2i(0 if east else 66,3,30,90))
	elif mask == 4 or mask == 8:
		_post(tile,Rect2i(19,0 if south else 28,58,28))
	return tile


func _post(img: Image, r: Rect2i) -> void:
	img.fill_rect(r,INK)
	var cap := mini(36,r.size.y)
	for x in range(3,r.size.x-3):
		for y in range(3,r.size.y-3):
			var c := _oak(x,y) if y < cap else _oak(y,x+120,.57)
			if y == 4 or y == cap-3 or x == 3:
				c = c.lerp(LIGHT,.48)
			elif y == cap-1 or x == r.size.x-4:
				c = c.lerp(INK,.65)
			if Vector2(x-8,y-cap+10).length_squared() < 6. or Vector2(x-r.size.x+9,y-cap+10).length_squared() < 6.:
				c = INK
			img.set_pixelv(r.position+Vector2i(x,y),c)


func door() -> Image:
	var out := Image.create(240,106,false,Image.FORMAT_RGBA8)
	for origin in [32,120]:
		out.fill_rect(Rect2i(origin,6,88,96),INK)
		for x in range(4,84):
			for y in range(10,98):
				var line := (y-10)%22
				var shade := 1. if y < 32 else .85 - .12 * float(y-32)/66.
				var c := _oak(x,y+origin,shade)
				if line < 2:
					c = c.lerp(INK,.83)
				elif line == 2 or x == 4:
					c = c.lerp(LIGHT,.54)
				out.set_pixel(origin+x,y,c)
	_post(out,Rect2i(0,1,32,104))
	_post(out,Rect2i(208,1,32,104))
	return out
