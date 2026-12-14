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
	if door.save_png(DEST+"door_closed.png") != OK:
		quit(1)
		return
	for stone in [false,true]:
		var atlas := Image.create(512,512,false,Image.FORMAT_RGBA8)
		for mask in 16:
			var tile := _tile(mask, stone)
			# Repeat border texels into the mip guard without stretching the art.
			var offset := Vector2i(mask%4,mask/4)*128
			for y in 128:
				for x in 128:
					atlas.set_pixelv(offset+Vector2i(x,y),tile.get_pixel(clampi(x-16,0,95),clampi(y-16,0,95)))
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
		# Downward T is supplied directly. An upward branch joins the top beam.
		if v & 8:
			_patch(tile,Rect2i(1143 if stone else 1144,741 if stone else 439,96,93 if stone else 85),Rect2i(0,3,96,90))
			_patch(tile,Rect2i(vertical,775 if stone else 472,58,13),Rect2i(19,83,58,13))
		else:
			_patch(tile,Rect2i(157,row,96,height),Rect2i(0,3,96,90))
		if v & 4:
			_patch(tile,Rect2i(vertical,752 if stone else 439,58,32),Rect2i(19,0,58,35))
	elif v == 8:
		_patch(tile,Rect2i(589 if stone else 591,741 if stone else 441,78,89 if stone else 80),Rect2i(19,3,77,90))
		_patch(tile,Rect2i(vertical,775 if stone else 472,58,13),Rect2i(19,83,58,13))
		if h == 1:
			tile.flip_x()
	else:
		_patch(tile,Rect2i(895,783 if stone else 474,75,92),Rect2i(0,3,77,90))
		if v == 12:
			_patch(tile,Rect2i(vertical,752 if stone else 439,58,103),Rect2i(19,0,58,96))
		else:
			_patch(tile,Rect2i(vertical,775 if stone else 472,58,8),Rect2i(19,0,58,8))
		if h == 2:
			tile.flip_x()
	return tile
