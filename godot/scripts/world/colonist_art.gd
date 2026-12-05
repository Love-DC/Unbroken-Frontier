class_name ColonistArt
extends RefCounted

## Issue #31: the readable colonist figure.
##
## Before this file a colonist was an 11 px radius `Polygon2D` octagon: a
## featureless orange dot. The first playable loop asks the player to select a
## person, walk them to a tree, watch them chop and carry the log to a
## blueprint -- and an octagon can show none of that. There is no colonist art in
## `assets/art/`, so the figure is painted here in memory, exactly like
## `OreView`, `PlantView`, `TreeView` and `ItemView` already do. No new art
## direction is introduced: it is a 12x16 front-view pixel figure on the same
## 16 px grid, at the same 1:1 scale as the downscaled buildings.
##
## Frames (one row, `FRAMES` columns):
##   0 idle   -- both feet planted
##   1 step A -- left foot lifted
##   2 step B -- right foot lifted
##   3 work   -- both arms down and forward, head dipped into the task
##
## `Sprite2D.flip_h` covers the facing, so four frames give eight readable
## poses. The tunic keeps the exact placeholder orange (242, 140, 51): the
## selection ring alone is too thin to find at a glance, and the body colour is
## what makes the colonist pop against grass, forest and stone.

const FRAME_W: int = 12
const FRAME_H: int = 16
const FRAMES: int = 4

const FRAME_IDLE: int = 0
const FRAME_STEP_A: int = 1
const FRAME_STEP_B: int = 2
const FRAME_WORK: int = 3

const OUTLINE := Color(0.10, 0.08, 0.07)
const SKIN := Color(0.86, 0.68, 0.52)
const SKIN_SHADE := Color(0.72, 0.55, 0.41)
const HAIR := Color(0.30, 0.20, 0.13)
## Same value as the retired placeholder octagon, kept on purpose so the figure
## stays the highest-contrast thing on screen and pixel probes still find it.
const SHIRT := Color(0.95, 0.55, 0.20)
const SHIRT_LIGHT := Color(1.0, 0.68, 0.34)
const SHIRT_SHADE := Color(0.78, 0.42, 0.13)
const BELT := Color(0.28, 0.20, 0.13)
const TROUSER := Color(0.29, 0.33, 0.44)
const TROUSER_SHADE := Color(0.21, 0.24, 0.33)
const BOOT := Color(0.17, 0.14, 0.11)


## One texture, `FRAMES` columns. `Sprite2D.hframes = FRAMES` slices it.
static func build_atlas() -> ImageTexture:
	var img := Image.create(FRAME_W * FRAMES, FRAME_H, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	_paint_frame(img, FRAME_IDLE * FRAME_W, 0, 0, 0, 0)
	_paint_frame(img, FRAME_STEP_A * FRAME_W, 0, 1, 0, 0)
	_paint_frame(img, FRAME_STEP_B * FRAME_W, 0, 0, 1, 0)
	_paint_frame(img, FRAME_WORK * FRAME_W, -1, 0, 0, 1)
	_outline_frame(img, 0)
	_outline_frame(img, FRAME_STEP_A * FRAME_W)
	_outline_frame(img, FRAME_STEP_B * FRAME_W)
	_outline_frame(img, FRAME_WORK * FRAME_W)
	return ImageTexture.create_from_image(img)


## `head_dy` dips the head into the shoulders (work pose), `left_lift` /
## `right_lift` raise one boot off the ground for a step, `arm_reach` extends
## both hands one pixel further down. Only the head moves vertically: the boots
## must stay on the ground, otherwise the figure floats above its own tile.
static func _paint_frame(img: Image, ox: int, head_dy: int, left_lift: int,
		right_lift: int, arm_reach: int) -> void:
	# Hair and face.
	_rect(img, ox + 4, 1 + head_dy, 4, 2, HAIR)
	_rect(img, ox + 4, 3 + head_dy, 4, 3, SKIN)
	_rect(img, ox + 5, 5 + head_dy, 2, 1, SKIN_SHADE)
	img.set_pixel(ox + 4, 4 + head_dy, OUTLINE)
	img.set_pixel(ox + 7, 4 + head_dy, OUTLINE)

	# Neck and tunic.
	_rect(img, ox + 5, 6 + head_dy, 2, 1, SKIN_SHADE)
	_rect(img, ox + 3, 6, 6, 5, SHIRT)
	_rect(img, ox + 4, 6, 4, 1, SHIRT_LIGHT)
	_rect(img, ox + 3, 7, 1, 4, SHIRT_SHADE)

	# Arms. The hand sits one pixel below the sleeve so the limb reads as an arm
	# and not as part of the tunic.
	var arm_top: int = 7
	var sleeve_h: int = 4 + arm_reach
	_rect(img, ox + 2, arm_top, 1, sleeve_h, SHIRT)
	_rect(img, ox + 9, arm_top, 1, sleeve_h, SHIRT_SHADE)
	img.set_pixel(ox + 2, arm_top + sleeve_h, SKIN)
	img.set_pixel(ox + 9, arm_top + sleeve_h, SKIN_SHADE)

	# Belt.
	_rect(img, ox + 3, 11, 6, 1, BELT)

	# Legs and boots. A lifted leg is one pixel shorter: that single pixel is
	# what makes the walk cycle readable at this size.
	_leg(img, ox, 3, 12, left_lift)
	_leg(img, ox, 7, 12, right_lift)


static func _leg(img: Image, ox: int, x: int, top: int, lift: int) -> void:
	var height: int = 3 - lift
	_rect(img, ox + x, top, 2, height, TROUSER)
	_rect(img, ox + x, top, 1, height, TROUSER_SHADE)
	_rect(img, ox + x, top + height, 2, 1, BOOT)


## A 1 px dark sticker edge around every opaque pixel. It is what separates the
## figure from grass and forest without adding another colour to the palette.
static func _outline_frame(img: Image, ox: int) -> void:
	var solid: Array[bool] = []
	solid.resize(FRAME_W * FRAME_H)
	for y in FRAME_H:
		for x in FRAME_W:
			solid[y * FRAME_W + x] = img.get_pixel(ox + x, y).a > 0.5
	for y in FRAME_H:
		for x in FRAME_W:
			if solid[y * FRAME_W + x]:
				continue
			var touching: bool = false
			for dir in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var nx: int = x + dir.x
				var ny: int = y + dir.y
				if nx < 0 or ny < 0 or nx >= FRAME_W or ny >= FRAME_H:
					continue
				if solid[ny * FRAME_W + nx]:
					touching = true
					break
			if touching:
				img.set_pixel(ox + x, y, OUTLINE)


static func _rect(img: Image, x: int, y: int, w: int, h: int, color: Color) -> void:
	for yy in range(y, y + h):
		for xx in range(x, x + w):
			img.set_pixel(xx, yy, color)
