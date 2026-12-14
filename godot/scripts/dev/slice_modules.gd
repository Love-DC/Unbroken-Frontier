extends SceneTree

## Rebuild the runtime atlases from the approved 1536x1024 art board.
## Run with --headless --path godot --script res://scripts/dev/slice_modules.gd
const DEST := "res://assets/art/facilities/"
var sheet: Image


func _initialize() -> void:
	var path := ProjectSettings.globalize_path("res://").path_join("../docs/technical/evidence/painted-ground/modules/approved.png")
	sheet = Image.load_from_file(path)
	if sheet == null or sheet.get_size() != Vector2i(1536,1024):
		quit(1)
		return
	sheet.convert(Image.FORMAT_RGBA8)
	var door := Image.create(240,106,false,Image.FORMAT_RGBA8)
	door.blit_rect(sheet, Rect2i(265,149,32,104), Vector2i(0,1))
	door.blit_rect(sheet, Rect2i(297,155,176,97), Vector2i(32,7))
	door.blit_rect(sheet, Rect2i(473,149,32,104), Vector2i(208,1))
	_balance_wood(door, 34)
	if door.save_png(DEST+"door_closed.png") != OK:
		quit(1)
		return
	for stone in [false,true]:
		var atlas := Image.create(512,512,false,Image.FORMAT_RGBA8)
		var tiles: Array[Image] = []
		var run := _tile(3,stone)
		var upright := _tile(12,stone)
		for mask in 16:
			var tile := _tile(mask, stone)
			_match_edges(tile,mask,run,upright)
			tiles.append(tile)
			# Repeat border texels into the mip guard without stretching the art.
			var offset := Vector2i(mask%4,mask/4)*128
			for y in 128:
				for x in 128:
					atlas.set_pixelv(offset+Vector2i(x,y),tile.get_pixel(clampi(x-16,0,95),clampi(y-16,0,95)))
		if not _ports_match(tiles) or (not stone and not _wood_tones_match(tiles,door)):
			quit(1)
			return
		if atlas.save_png(DEST+("stone_tiles.png" if stone else "wood_tiles.png")) != OK:
			quit(1)
			return
	print("[SLICE_RESULT] ok=true")
	quit()


func _patch(tile: Image, rect: Rect2i, dest: Rect2i) -> void:
	var part := sheet.get_region(rect)
	if rect.size != dest.size:
		part.resize(dest.size.x,dest.size.y,Image.INTERPOLATE_LANCZOS)
	tile.blit_rect(part,Rect2i(Vector2i.ZERO,dest.size),dest.position)


## Bits west/east/north/south. Preserve vertical grain, front faces and mitres.
## Only mirror left/right. A vertical flip would put the fascia above the cap.
func _tile(mask: int, stone: bool) -> Image:
	var tile := Image.create(96,96,false,Image.FORMAT_RGBA8)
	var h := mask & 3
	var v := mask & 12
	var row := 763 if stone else 460
	var height := 106 if stone else 94
	var vertical := 445 if stone else 444
	if mask == 0:
		_patch(tile,Rect2i(1409,763 if stone else 458,63,104),Rect2i(18,2,60,92))
	elif h == 0:
		var y := 752 if stone else 439
		var length := 103
		if v == 4:
			y = 802 if stone else 495
		elif v == 8:
			y = 706 if stone else 402
		_patch(tile,Rect2i(vertical,y,58,length),Rect2i(19,0,58,96))
	elif v == 0:
		var x := 157
		if h == 1:
			x = 267 if stone else 263
		elif h == 2:
			x = 63 if stone else 64
		_patch(tile,Rect2i(x,row,96,height),Rect2i(0,3,96,90))
	elif h == 3:
		_patch(tile,Rect2i(157,row,96,height),Rect2i(0,3,96,90))
		if v & 8:
			# Let the vertical beam meet the underside of the cap.
			_patch(tile,Rect2i(vertical,752 if stone else 464,58,67),Rect2i(19,35,58,61))
		if v & 4:
			_patch(tile,Rect2i(vertical,752 if stone else 439,58,35),Rect2i(19,0,58,37))
	elif v == 12:
		_patch(tile,Rect2i(157,row,96,height),Rect2i(0 if h == 1 else 48,3,48,90))
		_patch(tile,Rect2i(vertical,752 if stone else 439,58,103),Rect2i(19,0,58,96))
	elif v == 8:
		# Remap the mitre and its horizontal exit separately. Its upright
		# must occupy x=19..76 all the way down, including below the fascia.
		var cut := 643 if stone else 641
		var x := 589 if stone else 590
		var y := 741 if stone else 440
		var depth := 89 if stone else 82
		_patch(tile,Rect2i(x,y,cut-x,depth),Rect2i(19,3,58,90))
		_patch(tile,Rect2i(cut,y,23,depth),Rect2i(77,3,19,90))
		_patch(tile,Rect2i(x,y+depth,cut-x,3),Rect2i(19,93,58,3))
		if h == 1:
			tile.flip_x()
	else:
		var cut := 918 if stone else 923
		var y := 782 if stone else 474
		var width := 53 if stone else 47
		_patch(tile,Rect2i(cut-21,y,21,92),Rect2i(0,3,19,90))
		_patch(tile,Rect2i(cut,y-3,width,95),Rect2i(19,0,58,93))
		if h == 2:
			tile.flip_x()
	if not stone:
		_balance_wood(tile)
	return tile


## Use the same cross-section for every connected edge, including its
## transparent margins. Sample opposite sides of a real grain line and
## feather inward, so no join starts with a new plank or a cut-off cap.
func _match_edges(tile: Image, mask: int, run: Image, upright: Image) -> void:
	for side in 4:
		if not (mask & (1 << side)):
			continue
		var horizontal := side < 2
		var forward := side % 2 == 0
		var depth := 17 if horizontal else 25
		if not horizontal and mask & 3 and side == 2:
			depth = 16
		for i in depth:
			var edge := i if forward else 95-i
			var sample := 48 + (i if forward else -i)
			var weight := 1.0 - smoothstep(2.,float(depth),float(i))
			for j in 96:
				if not horizontal and (j < 19 or j >= 77):
					if i >= 3 and mask & 3:
						continue
				var at := Vector2i(edge,j) if horizontal else Vector2i(j,edge)
				var ref := run.get_pixel(sample,j) if horizontal else upright.get_pixel(j,sample)
				tile.set_pixelv(at,ref if i <= 2 else tile.get_pixelv(at).lerp(ref,weight))


## All eight possible sources against all eight destinations on both axes.
func _ports_match(tiles: Array[Image]) -> bool:
	for side in [0,2]:
		for a in 16:
			if not (a & (2 << side)):
				continue
			for b in 16:
				if not (b & (1 << side)):
					continue
				for j in 96:
					var end := Vector2i(95,j) if side == 0 else Vector2i(j,95)
					var start := Vector2i(0,j) if side == 0 else Vector2i(j,0)
					if tiles[a].get_pixelv(end) != tiles[b].get_pixelv(start):
						push_error("Broken join %s %s %s %s" % [side,a,b,j])
						return false
	return true


## The concept board lights each module independently. Match diffuse timber
## across orientations while retaining high-frequency grain and dark outlines.
## Filter only wood samples so the fascia cannot darken the top at a mitre.
func _balance_wood(img: Image, cap_height := 0) -> void:
	var target := Vector3(156,115,79) / 255.
	var base := img.duplicate() as Image
	var size := img.get_size()
	for y in size.y:
		for x in size.x:
			var c := base.get_pixel(x,y)
			if c.a < .99 or c.r8 < 102 or c.r8 > 213:
				continue
			var sum := Vector3.ZERO
			var count := 0
			for sy in range(maxi(y-6,0),mini(y+7,size.y),2):
				for sx in range(maxi(x-6,0),mini(x+7,size.x),2):
					var p := base.get_pixel(sx,sy)
					if p.a > .99 and p.r8 >= 116 and p.r8 <= 201 and p.r > p.b * 1.4:
						sum += Vector3(p.r,p.g,p.b)
						count += 1
			if count < 5:
				continue
			var weight := smoothstep(102.,130.,c.r8) * (1. - smoothstep(186.,213.,c.r8))
			if cap_height > 0:
				weight *= 1. - smoothstep(cap_height-6.,cap_height+7.,float(y))
			var delta := (target - sum / count) * weight
			img.set_pixel(x,y,Color(c.r+delta.x,c.g+delta.y,c.b+delta.z,c.a))


## Check broad wood surfaces as well as the outermost seam pixels.
func _mean_rgb(img: Image, start: Vector2i, width: int) -> Vector3:
	var total := Vector3.ZERO
	for y in range(start.y, start.y + 10):
		for x in range(start.x, start.x + width):
			var c := img.get_pixel(x,y)
			total += Vector3(c.r8,c.g8,c.b8)
	return total / (10 * width)


func _wood_tones_match(tiles: Array[Image], door: Image) -> bool:
	var centre := Vector2i(30,10)
	var beam := _mean_rgb(tiles[3],centre,36)
	var samples := [_mean_rgb(door,Vector2i(6,10),16),_mean_rgb(door,Vector2i(215,10),16)]
	for mask in [5,6,9,10,12,15]:
		samples.append(_mean_rgb(tiles[mask],centre,36))
	for sample: Vector3 in samples:
		if beam.distance_to(sample) > 12.:
			push_error("Wood surface colour mismatch %s vs %s" % [beam,sample])
			return false
	return true
