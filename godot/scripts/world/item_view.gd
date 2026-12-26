class_name ItemView
extends Node2D

## Issue #31: ground item overlay.
##
## Before this layer existed the only piles a player could see were the ore
## piles painted by `OreView`. Everything else the colony produced -- above all
## the `wood.log` a felled tree leaves behind -- was real data with no pixels, so
## the first playable loop ("chop a tree, carry the wood to the blueprint") asked
## the player to right-click a tile that looked empty.
##
## This layer draws one icon per visible ground stack, straight from the active
## `ChunkData`. It never writes, never remembers and never invents a stack:
##
##   * the stack list comes from `ChunkStreamer.active_ground_stacks()`, which
##     only walks chunks that are already active and applies this layer's fog
##     gate before it fills the bounded result -- an invisible pile can never
##     take a slot away from a visible one;
##   * only `VISIBLE` tiles are painted. `EXPLORED` is the dimmed fog memory and
##     it has no item channel, so drawing a remembered pile would show a stack
##     the save cannot prove still exists;
##   * ore piles keep their existing representation in `OreView`. Painting them
##     twice on one tile would read as two stacks, so those ids are skipped here.
##
## The icons are generated in memory, exactly like `OreView`, `PlantView` and
## `TreeView`: this stage adds readability without shipping a new art direction.
## `docs/technical/issue-31-playable-slice/ASSET_PLAN.md` records the 16x16 icon
## contract an artist can replace them with.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const ItemDefinition = preload("res://scripts/rules/item_definition.gd")

const TILE: int = 16
## Icons are drawn 12x12 inside the 16 px cell, so a pile never covers the full
## tile and the terrain under it stays readable.
const ICON_SIZE: int = 12
const ICON_INSET: int = 2
const REFRESH_SECONDS: float = 0.15
## Bounded pass over VISIBLE stacks only: a 1280x720 view shows at most a few
## hundred tiles, and the streamer keeps the same order every pass so two frames
## never disagree. The fog/ore filter is pushed into the enumeration so this
## cap cannot be consumed by piles the player cannot see.
const MAX_STACKS: int = 2048

## Types already painted by `OreView`. Keep this in sync if that layer ever
## stops drawing piles; nothing else in this file assumes the split.
const ORE_VIEW_TYPES: Array[String] = ["ore.iron", "ore.copper"]

## Append-only paint styles; item identities and style selection live in data.
const ICON_ORDER: Array[String] = ItemDefinition.ICON_STYLES
const UNKNOWN_ICON_KEY: String = "__unknown__"

const OUTLINE := Color(0.06, 0.05, 0.04)
const WOOD_BARK := Color(0.47, 0.30, 0.16)
const WOOD_LIGHT := Color(0.60, 0.40, 0.21)
const WOOD_END := Color(0.72, 0.54, 0.32)
const PLANK_FACE := Color(0.82, 0.66, 0.44)
const PLANK_GRAIN := Color(0.66, 0.50, 0.30)
const PLANT_STALK := Color(0.34, 0.60, 0.26)
const PLANT_LIGHT := Color(0.46, 0.74, 0.34)
const PLANT_BAND := Color(0.66, 0.53, 0.28)
const BERRY_RED := Color(0.76, 0.18, 0.26)
const BERRY_DARK := Color(0.38, 0.10, 0.16)
const BERRY_LEAF := Color(0.36, 0.58, 0.28)

var _streamer: Object = null
var _fog_state: Object = null
var _atlas: ImageTexture = null
var _column_of: Dictionary = {}
var _elapsed: float = 0.0
var _last_signature: String = ""
## Read-only projection for the HUD/tests: tile -> Array[{item_type_id,count}].
## Several item types may coexist on one world cell.
var _drawn: Dictionary = {}
var _drawn_count: int = 0


func _ready() -> void:
	_build_atlas()
	set_process(true)


func set_streamer(streamer: Object) -> void:
	_streamer = streamer
	_elapsed = REFRESH_SECONDS
	queue_redraw()


func set_fog_state(state: Object) -> void:
	_fog_state = state
	_elapsed = REFRESH_SECONDS
	queue_redraw()


func reset_view() -> void:
	_drawn.clear()
	_drawn_count = 0
	_last_signature = ""
	queue_redraw()


func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed < REFRESH_SECONDS:
		return
	_elapsed = 0.0
	var stacks: Array = _visible_stacks()
	var signature: String = _signature_of(stacks)
	if signature == _last_signature:
		return
	_last_signature = signature
	_reindex(stacks)
	queue_redraw()


## Everything this layer is allowed to paint, in the streamer's stable order.
## The fog gate is a callback into the streamer so the MAX_STACKS bound is spent
## only on piles that can actually be painted.
func _visible_stacks() -> Array:
	var grouped: Dictionary = {}
	if _streamer == null or not _streamer.has_method("active_ground_stacks"):
		return []
	var raw: Array = _streamer.call("active_ground_stacks", MAX_STACKS,
		Callable(self, "_accept_stack")) as Array
	var out: Array = []
	var in_order := true
	for entry_v in raw:
		var entry: Dictionary = entry_v as Dictionary
		var tile: Vector2i = entry.get("tile", Vector2i.ZERO)
		var item: String = str(entry.get("item_type_id", ""))
		var count: int = int(entry.get("count", 0))
		if count <= 0:
			continue
		var key: String = "%d,%d:%s" % [tile.x, tile.y, item]
		if not grouped.has(key):
			var added: Dictionary = {"tile": tile, "item_type_id": item, "count": count}
			if in_order and not out.is_empty() and _stack_before(added, out.back()):
				in_order = false
			grouped[key] = added
			out.append(added)
		else:
			var existing: Dictionary = grouped[key]
			existing["count"] = int(existing.get("count", 0)) + count
	# ChunkStreamer already returns row/column/item order. Keep accepting
	# unordered injected providers without re-sorting the production list.
	if not in_order:
		out.sort_custom(_stack_before)
	return out


func _stack_before(a: Dictionary, b: Dictionary) -> bool:
	var ta: Vector2i = a["tile"]
	var tb: Vector2i = b["tile"]
	if ta.y != tb.y:
		return ta.y < tb.y
	if ta.x != tb.x:
		return ta.x < tb.x
	return str(a["item_type_id"]) < str(b["item_type_id"])


## Streamer-side gate: reject ore (OreView owns that channel) and anything the
## colony cannot currently see before the bounded result is filled.
func _accept_stack(tile: Vector2i, item_type_id: String) -> bool:
	if item_type_id.is_empty() or ORE_VIEW_TYPES.has(item_type_id):
		return false
	return _tile_visible(tile)


## Fog is authoritative: a tile the colony cannot see is a tile whose pile the
## player cannot see either. A missing fog object (tests building the layer
## alone) means "no gate", never "hide everything".
func _tile_visible(tile: Vector2i) -> bool:
	if _fog_state == null or not _fog_state.has_method("get_state"):
		return true
	return int(_fog_state.call("get_state", tile)) == ExplorationState.VISIBLE


func _signature_of(stacks: Array) -> String:
	var parts: Array[String] = []
	for entry_v in stacks:
		var entry: Dictionary = entry_v as Dictionary
		var tile: Vector2i = entry["tile"]
		parts.append("%d,%d:%s:%d" % [tile.x, tile.y, str(entry["item_type_id"]), int(entry["count"])])
	return "|".join(parts)


func _reindex(stacks: Array) -> void:
	_drawn.clear()
	_drawn_count = 0
	for entry_v in stacks:
		var entry: Dictionary = entry_v as Dictionary
		var tile: Vector2i = entry["tile"]
		if not _drawn.has(tile):
			_drawn[tile] = []
		(_drawn[tile] as Array).append(entry)
	for tile_v in _drawn.keys():
		var entries: Array = _drawn[tile_v] as Array
		entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var ca: int = icon_column(str(a.get("item_type_id", "")))
			var cb: int = icon_column(str(b.get("item_type_id", "")))
			if ca != cb:
				return ca < cb
			return str(a.get("item_type_id", "")) < str(b.get("item_type_id", "")))
		_drawn[tile_v] = entries
		_drawn_count += entries.size()


func _draw() -> void:
	if _atlas == null:
		return
	var mini_offsets: Array[Vector2i] = [
		Vector2i(1, 1), Vector2i(8, 1), Vector2i(1, 8), Vector2i(8, 8)
	]
	for tile_v in _drawn.keys():
		var tile: Vector2i = tile_v
		var entries: Array = _drawn[tile] as Array
		if entries.size() == 1:
			_draw_icon(tile, str((entries[0] as Dictionary).get("item_type_id", "")),
				Vector2i(ICON_INSET, ICON_INSET), ICON_SIZE)
			continue
		# Multiple item types on one tile get a compact 2x2 icon layout rather
		# than overwriting each other in the tile -> item index.
		for i in range(mini(entries.size(), mini_offsets.size())):
			var entry: Dictionary = entries[i] as Dictionary
			_draw_icon(tile, str(entry.get("item_type_id", "")), mini_offsets[i], 7)


func _draw_icon(tile: Vector2i, item_type_id: String, offset: Vector2i, size: int) -> void:
	var column: int = icon_column(item_type_id)
	if column < 0:
		return
	var target := Rect2(
		float(tile.x * TILE + offset.x),
		float(tile.y * TILE + offset.y),
		float(size),
		float(size))
	var source := Rect2(float(column * 16), 0.0, 16.0, 16.0)
	draw_texture_rect_region(_atlas, target, source)


# --------------------------------------------------------------- icon atlas

var _cargo_icons: Dictionary = {}


## Share the same wood, plank and food symbols on the ground and in transit.
func icon_column(item: String) -> int:
	return int(_column_of.get(ItemTypesScript.icon_style(item), _column_of.get(UNKNOWN_ICON_KEY, -1)))


func cargo_icon(item: String) -> Texture2D:
	var column: int = icon_column(item)
	if column < 0 or column == int(_column_of[UNKNOWN_ICON_KEY]):
		return null
	if not _cargo_icons.has(column):
		var icon := AtlasTexture.new()
		icon.atlas = _atlas
		icon.region = Rect2(16 * column, 0, 16, 16)
		_cargo_icons[column] = icon
	return _cargo_icons[column]


func _build_atlas() -> void:
	var img := Image.create((ICON_ORDER.size() + 1) * 16, 16, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for i in ICON_ORDER.size():
		var item: String = ICON_ORDER[i]
		_column_of[item] = i
		var ox: int = i * 16
		match item:
			"wood":
				_paint_wood(img, ox)
			"plant":
				_paint_plant(img, ox)
			"berry":
				_paint_berries(img, ox)
			"plank":
				_paint_planks(img, ox)
			"meal":
				_fill_rect(img, ox + 2, 5, 12, 8, OUTLINE)
				_fill_rect(img, ox + 3, 6, 10, 6, Color("e3d7b3"))
				_fill_rect(img, ox + 5, 7, 6, 4, Color("a84e47"))
			"ingot":
				# Readable interim ingot icon, not formal artwork.
				_fill_rect(img, ox + 3, 5, 10, 7, OUTLINE)
				_fill_rect(img, ox + 4, 6, 8, 4, Color("a8b0b6"))
				_fill_rect(img, ox + 4, 10, 8, 1, Color("657582"))
			"meat":
				_fill_rect(img, ox + 2, 5, 12, 7, OUTLINE)
				_fill_rect(img, ox + 3, 6, 10, 5, Color("bd555b"))
				_fill_rect(img, ox + 5, 7, 5, 2, Color("f09694"))
				_fill_rect(img, ox + 10, 8, 2, 2, Color("ffd4ad"))
			_:
				_paint_unknown(img, ox)
	_column_of[UNKNOWN_ICON_KEY] = ICON_ORDER.size()
	_paint_unknown(img, ICON_ORDER.size() * 16)
	_atlas = ImageTexture.create_from_image(img)


## A bundle of two logs seen from the side: bark body, lighter top edge and a
## visible end grain, so the pile reads as timber even at 12 px.
func _paint_wood(img: Image, ox: int) -> void:
	_fill_rect(img, ox + 2, 9, 10, 4, OUTLINE)
	_fill_rect(img, ox + 2, 9, 9, 3, WOOD_BARK)
	_fill_rect(img, ox + 3, 9, 7, 1, WOOD_LIGHT)
	_fill_rect(img, ox + 1, 10, 1, 2, WOOD_END)
	img.set_pixel(ox + 1, 10, WOOD_END)
	img.set_pixel(ox + 1, 11, WOOD_BARK)
	_fill_rect(img, ox + 3, 4, 9, 4, OUTLINE)
	_fill_rect(img, ox + 3, 4, 8, 3, WOOD_BARK)
	_fill_rect(img, ox + 4, 4, 6, 1, WOOD_LIGHT)
	img.set_pixel(ox + 2, 5, WOOD_END)
	img.set_pixel(ox + 2, 6, WOOD_BARK)


## Two sawn boards, flat face up: a different silhouette from the round log pile
## so the workshop output reads as planks at 12 px. Placeholder art in the same
## generated-icon style as the other stacks, not a final asset.
func _paint_planks(img: Image, ox: int) -> void:
	_fill_rect(img, ox + 2, 4, 11, 5, OUTLINE)
	_fill_rect(img, ox + 3, 5, 9, 3, PLANK_FACE)
	_fill_rect(img, ox + 4, 6, 7, 1, PLANK_GRAIN)
	_fill_rect(img, ox + 1, 9, 12, 5, OUTLINE)
	_fill_rect(img, ox + 2, 10, 10, 3, PLANK_FACE)
	_fill_rect(img, ox + 3, 11, 8, 1, PLANK_GRAIN)


## Wild vegetation gathered into a small sheaf: three stalks and a binding band.
func _paint_plant(img: Image, ox: int) -> void:
	for x in [5, 8, 10]:
		_fill_rect(img, ox + x, 3, 1, 10, OUTLINE)
	_fill_rect(img, ox + 5, 4, 1, 9, PLANT_STALK)
	_fill_rect(img, ox + 8, 2, 1, 10, PLANT_STALK)
	_fill_rect(img, ox + 10, 4, 1, 8, PLANT_STALK)
	_fill_rect(img, ox + 6, 2, 1, 3, PLANT_LIGHT)
	_fill_rect(img, ox + 9, 1, 1, 2, PLANT_LIGHT)
	_fill_rect(img, ox + 4, 8, 8, 2, OUTLINE)
	_fill_rect(img, ox + 4, 8, 7, 1, PLANT_BAND)


## A small cluster of red berries with two leaves: readable against the same
## grass/forest ground the berry shrub grows on, and distinct from the green
## plant-fibre sheaf. Placeholder art, not a final asset.
func _paint_berries(img: Image, ox: int) -> void:
	_fill_rect(img, ox + 6, 4, 1, 4, BERRY_LEAF)
	_fill_rect(img, ox + 9, 3, 1, 4, BERRY_LEAF)
	for point in [Vector2i(4, 8), Vector2i(7, 9), Vector2i(10, 8)]:
		_fill_rect(img, ox + point.x, point.y, 3, 3, BERRY_DARK)
		_fill_rect(img, ox + point.x, point.y, 2, 2, BERRY_RED)


## Any future item id gets a neutral crate icon instead of an invisible pile.
func _paint_unknown(img: Image, ox: int) -> void:
	_fill_rect(img, ox + 3, 5, 8, 8, OUTLINE)
	_fill_rect(img, ox + 4, 6, 6, 6, Color(0.55, 0.52, 0.46))
	_fill_rect(img, ox + 4, 6, 6, 1, Color(0.68, 0.65, 0.58))


func _fill_rect(img: Image, x: int, y: int, w: int, h: int, color: Color) -> void:
	for yy in range(y, y + h):
		for xx in range(x, x + w):
			if xx < 0 or yy < 0 or xx >= img.get_width() or yy >= img.get_height():
				continue
			img.set_pixel(xx, yy, color)


# ------------------------------------------------------------------ read-only

## Number of icons currently drawn. Used by the HUD test driver.
func drawn_count() -> int:
	return _drawn_count


func drawn_tiles() -> Array:
	var out: Array = _drawn.keys()
	out.sort()
	return out


func item_at(tile: Vector2i) -> String:
	var entries: Array = _drawn.get(tile, []) as Array
	if entries.is_empty():
		return ""
	return str((entries[0] as Dictionary).get("item_type_id", ""))


## All visible item types at one tile, in stable icon order.
func items_at(tile: Vector2i) -> Array:
	var out: Array = []
	for entry_v in (_drawn.get(tile, []) as Array):
		out.append(str((entry_v as Dictionary).get("item_type_id", "")))
	return out


func icon_columns() -> Dictionary:
	var projected := {UNKNOWN_ICON_KEY: _column_of.get(UNKNOWN_ICON_KEY, -1)}
	for id: String in ItemTypesScript.all_ids():
		if not ItemTypesScript.icon_style(id).is_empty():
			projected[id] = icon_column(id)
	return projected
