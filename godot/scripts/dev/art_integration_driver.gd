extends Node

const RegressionResultScript = preload("res://scripts/dev/regression_result.gd")

## Issue #33 verification driver.
##
## Modes (pass with `-- --uf-art-mode=...`):
##   unit  -- asset integrity only: atlas geometry, fog row, variants, PNG sizes,
##            alpha, manifest agreement and the deterministic variant function.
##   scene -- drives the *real* production scene (colony_world.tscn): terrain rows,
##            fog semantics, variant stability across unload/reload, negative
##            coordinates and the research bench sprite.
##   shot  -- real window flow: main menu -> "Enter Colony" -> screenshots.
##
## Every check prints one `[ART_CHECK] name=true|false detail` line. The exit code
## is the contract: 0 only when every check passed, 2 otherwise. The runner reads
## the exit code, never the log text.

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkViewScript = preload("res://scripts/world/chunk_view.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")

const ATLAS_PATH: String = "res://assets/art/terrain/terrain_atlas_16x16.png"
const BUILDING_DIR: String = "res://assets/art/buildings/"
const MANIFEST_PATH: String = "res://assets/art/buildings/manifest.json"
const MAIN_MENU_PATH: String = "res://scenes/menus/main_menu/main_menu.tscn"
const COLONY_SCENE: String = "res://scenes/game/colony_world.tscn"

## id -> atlas cell size in pixels at 4x art resolution.
const BUILDINGS: Dictionary = {
	"campfire": Vector2i(64, 64),
	"research_bench": Vector2i(128, 64),
	"small_cabin": Vector2i(128, 128),
	"stone_furnace": Vector2i(128, 128),
	"wood_door": Vector2i(64, 64),
	"wood_floor": Vector2i(64, 64),
	"wood_wall": Vector2i(64, 64),
	"workshop": Vector2i(128, 128),
}

## Imported art that still has no building type. MVP-03-A enabled wood_wall and
## wood_door, so the "registered but not painted" set is now the remaining art.
const NOT_PAINTED: Array[String] = [
	"campfire", "small_cabin", "stone_furnace", "workshop", "wood_floor",
]

var _mode: String = "unit"
var _head: String = "unknown"
var _shot_prefix: String = ""
var _passed: int = 0
var _failed: int = 0
var _is_proxy: bool = false


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-art-mode="):
			_mode = arg.substr("--uf-art-mode=".length())
		elif arg.begins_with("--uf-head="):
			_head = arg.substr("--uf-head=".length())
		elif arg.begins_with("--uf-art-shot-prefix="):
			_shot_prefix = arg.substr("--uf-art-shot-prefix=".length())
	await get_tree().process_frame
	match _mode:
		"unit":
			await _run_unit()
		"scene":
			await _run_scene()
		"shot":
			# The shot flow changes scenes, which frees whichever node is the current
			# scene. This driver's scene root would die with it, so the run moves to a
			# proxy node parked on the tree root before the first scene change.
			if not _is_proxy:
				_spawn_proxy()
				return
			await _run_shot()
		_:
			_check("known_mode", false, "unknown mode %s" % _mode)
	_finish()


## Start the same driver again as a child of the tree root, which survives
## change_scene_to_file().
func _spawn_proxy() -> void:
	var proxy := Node.new()
	proxy.name = "ArtShotDriver"
	proxy.set_script(get_script())
	proxy.set("_is_proxy", true)
	proxy.set("_mode", "shot")
	proxy.set("_head", _head)
	proxy.set("_shot_prefix", _shot_prefix)
	get_tree().root.add_child(proxy)


# ---------------------------------------------------------------- unit checks

func _run_unit() -> void:
	await get_tree().process_frame
	var menu_scene: PackedScene = load(MAIN_MENU_PATH) as PackedScene
	_check("menu_scene_loads", menu_scene != null, MAIN_MENU_PATH)
	if menu_scene != null:
		var menu_root: Node = menu_scene.instantiate()
		var menu_art: TextureRect = menu_root.get_node_or_null("FrontierIllustration") as TextureRect
		var menu_container: Control = menu_root.get_node_or_null("MenuContainer") as Control
		var locale_helper: Node = menu_root.get_node_or_null("LocaleHelper")
		if locale_helper != null:
			locale_helper.call("_apply")
		var entry_button: Button = menu_root.get_node_or_null("MenuContainer/MenuButtonsMargin/MenuButtonsContainer/MenuButtonsBoxContainer/NewGameButton") as Button
		var expected_entry_key: String = str(locale_helper.call("_entry_action_key")) if locale_helper != null else ""
		_check("menu_entry_label_matches_save_state",
			entry_button != null and expected_entry_key != "" and entry_button.text == tr(expected_entry_key),
			"key=%s text=%s" % [expected_entry_key, entry_button.text if entry_button != null else "missing"])
		_check("menu_entry_labels_have_localized_keys",
			tr("Start Colony") != "Start Colony" or tr("Continue Colony") != "Continue Colony"
			or TranslationServer.get_locale().begins_with("en"),
			TranslationServer.get_locale())
		_check("menu_frontier_backdrop_imported",
			menu_art != null and menu_art.texture != null
			and menu_art.texture.get_width() == 1600 and menu_art.texture.get_height() == 900,
			"texture=%s" % str(menu_art.texture.resource_path) if menu_art != null and menu_art.texture != null else "missing")
		_check("menu_art_sits_behind_controls",
			menu_art != null and menu_container != null and menu_art.z_index < menu_container.z_index,
			"art=%d menu=%d" % [menu_art.z_index, menu_container.z_index]
			if menu_art != null and menu_container != null else "missing layer")
		_check("menu_column_leaves_art_visible",
			menu_container != null and menu_container.anchor_right <= 0.6,
			"right anchor=%.2f" % menu_container.anchor_right if menu_container != null else "missing")
		menu_root.free()

	var tex: Texture2D = ChunkViewScript.TERRAIN_ATLAS
	_check("atlas_path", tex != null and tex.resource_path == ATLAS_PATH, ATLAS_PATH)
	var img: Image = tex.get_image()
	var size: Vector2i = img.get_size()
	_check("atlas_size_4x13_tiles", size == Vector2i(64, 208),
		"%s (expect 64x208 = 4x13 of 16px)" % str(size))
	_check("atlas_grid_constants",
		ChunkViewScript.ATLAS_COLUMNS == 4 and ChunkViewScript.ATLAS_ROWS == 13
		and ChunkViewScript.UNEXPLORED_ROW == 6 and ChunkViewScript.DIM_ROW_OFFSET == 7,
		"cols=%d rows=%d fog=%d dim=%d" % [ChunkViewScript.ATLAS_COLUMNS, ChunkViewScript.ATLAS_ROWS,
			ChunkViewScript.UNEXPLORED_ROW, ChunkViewScript.DIM_ROW_OFFSET])
	check_atlas_looks_right(img)


func check_atlas_looks_right(img: Image) -> void:
	var tile: int = 16
	var cols: int = 4
	var rows: int = 13
	# Every (variant, row) cell must be fully opaque: a hole here means a tile that
	# renders as nothing at all.
	var opaque_cells: int = 0
	for row in rows:
		for col in cols:
			if _region_min_alpha(img, col, row, tile) == 255:
				opaque_cells += 1
	_check("atlas_all_cells_opaque", opaque_cells == rows * cols, "%d/%d" % [opaque_cells, rows * cols])

	# Row 6 is the unexplored mask: pure, fully opaque black.
	var fog_ok: bool = true
	var fog_worst: Color = Color(0, 0, 0, 0)
	for col in cols:
		for py in tile:
			for px in tile:
				var c: Color = img.get_pixel(col * tile + px, 6 * tile + py)
				if c.r8 > 2 or c.g8 > 2 or c.b8 > 2 or c.a8 < 250:
					fog_ok = false
					fog_worst = c
	_check("atlas_fog_row_pure_black", fog_ok, str(fog_worst))

	# Four visually distinct variants per terrain row: identical variants would mean
	# the variant picker is decoration instead of variety.
	for row in 6:
		var blobs: Array = []
		for col in cols:
			blobs.append(_region_bytes(img, col, row, tile))
		var distinct: int = 4
		for i in 4:
			for j in range(i + 1, 4):
				if blobs[i] == blobs[j]:
					distinct -= 1
		_check("atlas_terrain_row_%d_variants" % row, distinct == 4, "distinct=%d" % distinct)

	# Rows 7..12 must be the same six terrains, visibly darker but not black.
	for row in 6:
		var normal_lum: float = _region_luma(img, 0, row, tile)
		var dim_lum: float = _region_luma(img, 0, 7 + row, tile)
		var darker: bool = dim_lum < normal_lum * 0.85 and dim_lum > 0.02
		_check("atlas_dim_row_%d_darker" % row, darker,
			"normal=%.3f dim=%.3f" % [normal_lum, dim_lum])

	file_checks()


func file_checks() -> void:
	var manifest_text: String = FileAccess.get_file_as_string(MANIFEST_PATH)
	var parsed: Variant = JSON.parse_string(manifest_text)
	_check("manifest_parses", parsed is Dictionary, MANIFEST_PATH)
	var manifest: Dictionary = parsed if parsed is Dictionary else {}
	var assets: Array = manifest.get("assets", [])
	_check("manifest_asset_count", assets.size() == 8, "%d" % assets.size())
	_check("manifest_tile_size", int(manifest.get("tile_size", 0)) == 16
		and int(manifest.get("source_scale", 0)) == 4, str(manifest.get("tile_size")))

	var manifest_ids: Array = []
	for entry in assets:
		manifest_ids.append(str((entry as Dictionary).get("id", "")))
	manifest_ids.sort()
	var file_ids: Array = BUILDINGS.keys()
	file_ids.sort()
	_check("manifest_ids_match_files", manifest_ids == file_ids,
		"%s vs %s" % [str(manifest_ids), str(file_ids)])

	for id in BUILDINGS.keys():
		var path: String = "%s%s.png" % [BUILDING_DIR, id]
		_check("building_file_%s" % id, FileAccess.file_exists(path), path)
		var tex: Texture2D = load(path) as Texture2D
		if tex == null:
			_check("building_load_%s" % id, false, path)
			continue
		var img: Image = tex.get_image()
		_check("building_size_%s" % id, img.get_size() == BUILDINGS[id],
			"%s expect %s" % [str(img.get_size()), str(BUILDINGS[id])])
		# Transparent background is mandatory: a baked checkerboard would show up as
		# an opaque square behind the sprite.
		var total: int = img.get_width() * img.get_height()
		var clear_px: int = 0
		for y in img.get_height():
			for x in img.get_width():
				if img.get_pixel(x, y).a8 == 0:
					clear_px += 1
		var clear_ratio: float = float(clear_px) / float(maxi(total, 1))
		_check("building_alpha_%s" % id, clear_ratio > 0.05,
			"transparent=%.1f%%" % (clear_ratio * 100.0))
		var corners_clear: bool = (
			img.get_pixel(0, 0).a8 == 0
			and img.get_pixel(img.get_width() - 1, 0).a8 == 0
			and img.get_pixel(0, img.get_height() - 1).a8 == 0
			and img.get_pixel(img.get_width() - 1, img.get_height() - 1).a8 == 0
		)
		_check("building_corners_clear_%s" % id, corners_clear, path)

	variant_checks()


func variant_checks() -> void:
	# Same coordinate must always answer the same variant, including negatives.
	var stable: bool = true
	var out_of_range: int = 0
	for x in range(-80, 80, 7):
		for y in range(-80, 80, 11):
			var tile := Vector2i(x, y)
			var a: int = ChunkViewScript.variant_for(tile)
			var b: int = ChunkViewScript.variant_for(Vector2i(x, y))
			if a != b:
				stable = false
			if a < 0 or a >= 4:
				out_of_range += 1
	_check("variant_deterministic", stable, "repeat calls agree")
	_check("variant_in_range", out_of_range == 0, "out_of_range=%d" % out_of_range)

	# All four variants must actually appear in a normal neighbourhood, otherwise the
	# picker silently collapses to one sprite.
	var seen: Dictionary = {}
	for x in 64:
		for y in 64:
			seen[ChunkViewScript.variant_for(Vector2i(x, y))] = true
	_check("variant_covers_four", seen.size() == 4, "seen=%s" % str(seen.keys()))

	# A chunk-local hash would repeat the same pattern in every chunk; the mix must
	# depend on the absolute position, so two chunks differ.
	var same_as_neighbour: int = 0
	for i in 64:
		var t := Vector2i(i % 8, i / 8)
		if ChunkViewScript.variant_for(t) == ChunkViewScript.variant_for(t + Vector2i(32, 32)):
			same_as_neighbour += 1
	_check("variant_not_chunk_local", same_as_neighbour < 32,
		"%d/64 collisions with the chunk neighbour" % same_as_neighbour)

	var view: TileMapLayer = ChunkViewScript.new()
	add_child(view)
	_check("view_uses_real_art", bool(view.call("uses_real_art")), "tileset source texture")
	var source := view.tile_set.get_source(0) as TileSetAtlasSource
	var tiles: int = source.get_tiles_count() if source != null else -1
	_check("tileset_has_all_cells", tiles == 52, "%d tiles (expect 4x13)" % tiles)
	_check("tileset_tile_size", view.tile_set.tile_size == Vector2i(16, 16),
		str(view.tile_set.tile_size))
	view.queue_free()


# --------------------------------------------------------------- scene checks

func _run_scene() -> void:
	var world: Node = get_node_or_null("World")
	_check("scene_world_present", world != null, "colony_world.tscn instance")
	if world == null:
		return
	var view: Object = world.get_node_or_null("TileMapLayer")
	_check("scene_terrain_layer", view != null, "TileMapLayer")
	if view == null:
		return
	_check("scene_has_building_layer", bool(world.call("has_building_layer")), "BuildingLayer")
	_check("scene_terrain_uses_art", bool(world.call("terrain_uses_real_art")), "real atlas")
	_check("scene_tilemap_nearest_filter",
		int((view as CanvasItem).texture_filter) == CanvasItem.TEXTURE_FILTER_NEAREST,
		"filter=%d" % int((view as CanvasItem).texture_filter))

	var loaded: bool = await _wait_until(func(): return int(view.call("rendered_atlas", Vector2i(1, 1))) >= 0, 900)
	_check("scene_chunks_painted", loaded, "tile (1,1) painted")

	await _check_visible_tiles(world, view)
	await _check_fog_semantics(world, view)
	await _check_reload_stability(world, view)
	await _check_negative_coords(world, view)
	await _check_building_sprite(world)


func _check_visible_tiles(world: Node, view: Object) -> void:
	await get_tree().process_frame
	# A tile next to a colonist is VISIBLE, so it must show its own terrain row.
	var tile := Vector2i(1, 1)
	var terrain: int = _terrain_at(world, tile)
	_check("visible_tile_has_terrain", terrain >= 0 and terrain < 6, "terrain=%d" % terrain)
	_check("visible_row_is_terrain", int(view.call("rendered_atlas", tile)) == terrain,
		"row=%d terrain=%d" % [int(view.call("rendered_atlas", tile)), terrain])
	var variant: int = int(view.call("rendered_variant", tile))
	_check("visible_variant_matches_formula", variant == ChunkViewScript.variant_for(tile),
		"painted=%d formula=%d" % [variant, ChunkViewScript.variant_for(tile)])
	var coords: Vector2i = view.call("rendered_atlas_coords", tile)
	_check("visible_coords_shape", coords == Vector2i(variant, terrain), str(coords))
	_check("visible_kind_normal", str(view.call("atlas_kind", int(view.call("rendered_atlas", tile)))) == "normal",
		str(view.call("atlas_kind", int(view.call("rendered_atlas", tile)))))


func _check_fog_semantics(world: Node, view: Object) -> void:
	var fog: Object = world.get("fog")
	_check("scene_fog_present", fog != null, "FogController")
	var state: Object = fog.get("state") if fog != null else null
	if state == null:
		return

	# Far outside the 8-tile vision radius but inside the loaded chunk grid.
	var hidden := Vector2i(74, 74)
	var hidden_painted: bool = await _wait_until(
		func(): return int(view.call("rendered_atlas", hidden)) >= 0, 1500)
	_check("unexplored_tile_painted", hidden_painted, "tile %s" % str(hidden))
	var hidden_state: int = int(state.call("get_state", hidden))
	_check("unexplored_tile_is_black", hidden_state == 0, "state=%d" % hidden_state)
	_check("unexplored_row_is_fog_row", int(view.call("rendered_atlas", hidden)) == 6,
		"row=%d" % int(view.call("rendered_atlas", hidden)))
	_check("unexplored_kind", str(view.call("atlas_kind", int(view.call("rendered_atlas", hidden)))) == "unexplored",
		str(view.call("atlas_kind", int(view.call("rendered_atlas", hidden)))))
	var hidden_coords: Vector2i = view.call("rendered_atlas_coords", hidden)
	_check("unexplored_has_no_variant", hidden_coords.x == 0, str(hidden_coords))

	# The renderer must not care which terrain lives under an unexplored cell: two
	# different terrains must both come out as the same black row, which is what
	# "never reveal real terrain" means at the painting layer.
	view.call("_set_world_tile", hidden, 0)
	var row_a: int = int(view.call("rendered_atlas", hidden))
	view.call("_set_world_tile", hidden, 5)
	var row_b: int = int(view.call("rendered_atlas", hidden))
	_check("unexplored_hides_terrain_id", row_a == 6 and row_b == 6, "%d/%d" % [row_a, row_b])

	# Explored but currently out of sight: dimmed remembered terrain, same variant.
	var remembered_tile := Vector2i(70, 70)
	var remembered_terrain: int = 2
	state.call("mark_visible", remembered_tile, remembered_terrain, null, -1)
	state.call("clear_visible")
	_check("explored_state_is_dim_source",
		int(state.call("get_state", remembered_tile)) == 1, "state=%d" % int(state.call("get_state", remembered_tile)))
	view.call("_set_world_tile", remembered_tile, remembered_terrain)
	var dim_row: int = int(view.call("rendered_atlas", remembered_tile))
	_check("explored_row_is_dim_row", dim_row == 7 + remembered_terrain,
		"row=%d expect %d" % [dim_row, 7 + remembered_terrain])
	_check("explored_kind_dim", str(view.call("atlas_kind", dim_row)) == "dim", str(view.call("atlas_kind", dim_row)))
	var dim_coords: Vector2i = view.call("rendered_atlas_coords", remembered_tile)
	_check("explored_variant_stable", dim_coords.x == ChunkViewScript.variant_for(remembered_tile),
		"painted=%d formula=%d" % [dim_coords.x, ChunkViewScript.variant_for(remembered_tile)])

	# Remembered terrain wins over the live chunk: a dim tile keeps the terrain the
	# player last saw, never the current one.
	state.call("mark_visible", remembered_tile, 4, null, -1)
	state.call("clear_visible")
	view.call("_set_world_tile", remembered_tile, remembered_terrain)
	_check("explored_uses_remembered_terrain", int(view.call("rendered_atlas", remembered_tile)) == 7 + 4,
		"row=%d" % int(view.call("rendered_atlas", remembered_tile)))

	# Restore the tile to unexplored so later checks are not affected.
	state.call("mark_visible", Vector2i(70, 70), 0, null, -1)
	await get_tree().process_frame


func _check_reload_stability(world: Node, view: Object) -> void:
	# Sample variants of a whole chunk, force it out of view, then come back. The
	# same cells must repaint with the same sprites.
	var samples: Array[Vector2i] = []
	for i in 16:
		samples.append(Vector2i(i % 4, i / 4))
	var before: Dictionary = {}
	for tile in samples:
		var c: Vector2i = view.call("rendered_atlas_coords", tile)
		if c.x >= 0:
			before[str(tile)] = c
	_check("reload_sample_available", before.size() >= 12, "%d/%d tiles painted" % [before.size(), samples.size()])

	world.call("debug_move_camera", Vector2(16008.0, 16008.0))
	var erased: bool = await _wait_until(func(): return int(view.call("rendered_atlas", Vector2i(1, 1))) < 0, 1200)
	_check("reload_chunk_unloaded", erased, "old chunk erased after camera jump")

	world.call("debug_move_camera", Vector2(8.0, 8.0))
	var repainted: bool = await _wait_until(func(): return int(view.call("rendered_atlas", Vector2i(1, 1))) >= 0, 1200)
	_check("reload_chunk_reloaded", repainted, "old chunk repainted")

	var mismatches: int = 0
	var changed_samples: Array = []
	for tile in samples:
		var key: String = str(tile)
		if not before.has(key):
			continue
		var now: Vector2i = view.call("rendered_atlas_coords", tile)
		if now != before[key]:
			mismatches += 1
			changed_samples.append("%s %s->%s" % [key, str(before[key]), str(now)])
	_check("reload_variants_identical", mismatches == 0, "%d/%d changed %s" % [mismatches, before.size(), str(changed_samples)])


func _check_negative_coords(world: Node, view: Object) -> void:
	var fog: Object = world.get("fog")
	var state: Object = fog.get("state") if fog != null else null
	var centre := Vector2i(-115, -115)
	# This check targets atlas/fog rendering at negative coordinates, not
	# navigation or work scheduling. Stop the current command and hold simulation
	# while FogController refreshes around a stable colonist position; otherwise
	# an active work target can move the colonist away between refresh frames.
	world.call("set_simulation_paused", true)
	world.call("teleport_colonist", 0, Vector2(centre.x * 16 + 8, centre.y * 16 + 8))
	world.call("debug_move_camera", Vector2(centre.x * 16 + 8, centre.y * 16 + 8))
	var painted: bool = await _wait_until(func(): return int(view.call("rendered_atlas", centre)) >= 0, 1500)
	_check("negative_tiles_painted", painted, "tile %s" % str(centre))
	var revealed: bool = await _wait_until(func():
		return state != null and int(state.call("get_state", centre)) == 2, 600)
	_check("negative_tiles_visible", revealed,
		"state=%d" % int(state.call("get_state", centre)) if state != null else "no fog")

	var checked: int = 0
	var bad_row: int = 0
	var bad_variant: int = 0
	var black_ok: int = 0
	for dx in range(-2, 3):
		for dy in range(-2, 3):
			var tile := Vector2i(centre.x + dx, centre.y + dy)
			var row: int = int(view.call("rendered_atlas", tile))
			if row < 0:
				continue
			var fog_state: int = int(state.call("get_state", tile)) if state != null else 2
			var variant: int = int(view.call("rendered_variant", tile))
			if fog_state == 0:
				# Unexplored stays black, even in negative space.
				if row == 6 and variant == 0:
					black_ok += 1
				else:
					bad_row += 1
				continue
			checked += 1
			if row > 5:
				bad_row += 1
			if variant != ChunkViewScript.variant_for(tile):
				bad_variant += 1
	_check("negative_tiles_checked", checked >= 12, "%d visible tiles, %d black" % [checked, black_ok])
	_check("negative_rows_are_terrain", bad_row == 0, "%d rows outside expectation" % bad_row)
	_check("negative_variants_follow_formula", bad_variant == 0, "%d mismatches" % bad_variant)

	# Negative coordinates must be as stable as positive ones across a reload.
	var snapshot: Dictionary = {}
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			var tile := Vector2i(centre.x + dx, centre.y + dy)
			snapshot[str(tile)] = view.call("rendered_atlas_coords", tile)
	world.call("debug_move_camera", Vector2(8.0, 8.0))
	await _wait_until(func(): return int(view.call("rendered_atlas", centre)) < 0, 1200)
	world.call("debug_move_camera", Vector2(centre.x * 16 + 8, centre.y * 16 + 8))
	await _wait_until(func(): return int(view.call("rendered_atlas", centre)) >= 0, 1500)
	var changed: int = 0
	for key in snapshot.keys():
		var tile: Vector2i = _tile_from_key(str(key))
		if view.call("rendered_atlas_coords", tile) != snapshot[key]:
			changed += 1
	_check("negative_reload_stable", changed == 0, "%d/%d changed" % [changed, snapshot.size()])
	world.call("set_simulation_paused", false)


func _check_building_sprite(world: Node) -> void:
	# MVP-03-A promoted the two structural pieces from candidate art to real
	# placeable types, so this section now proves they PAINT instead of proving
	# they are refused.
	_check("placeable_types_are_the_build_loop",
		(BuildingTypesScript.placeable_types() as Array)
		== ["basic_generator", "deep_driller", "power_conduit", "research_bench", "underground_scanner", "wood_bed", "wood_chair", "wood_cookstove", "wood_door", "wood_floor", "wood_food_bin", "wood_roof", "wood_storage", "wood_storehouse", "wood_table", "wood_wall", "wood_workshop"],
		str(BuildingTypesScript.placeable_types()))
	_check("wood_wall_is_placeable", BuildingTypesScript.is_placeable("wood_wall"), "structure")
	_check("wood_door_is_placeable", BuildingTypesScript.is_placeable("wood_door"), "structure")

	var view: Node = world.get_node_or_null("BuildingLayer")
	_check("building_layer_is_sprite_view", view != null and view.has_method("has_texture"), "BuildingLayer")
	_check("bench_has_texture", bool(view.call("has_texture", "research_bench")), "research_bench.tres")
	_check("bench_texture_path", str(view.call("texture_path_for", "research_bench")) == "res://assets/art/facilities/research_bench.tres",
		str(view.call("texture_path_for", "research_bench")))
	_check("bench_not_fallback_rect", bool(view.call("has_texture", "research_bench")), "no coloured rect")
	for kind in BuildingTypesScript.placeable_types():
		var part := view.call("texture_for", kind) as AtlasTexture
		_check("facility_%s" % kind, part != null and part.atlas != null
			and part.resource_path == "res://assets/art/facilities/%s.tres" % kind
			and Rect2(Vector2.ZERO, part.atlas.get_size()).encloses(part.region)
			and part.atlas.get_image().has_mipmaps(), str(kind))

	_check("wall_and_door_have_textures",
		bool(view.call("has_texture", "wood_wall")) and bool(view.call("has_texture", "wood_door")),
		"wood_wall.tres / wood_door.tres")
	_check("wall_texture_path",
		str(view.call("texture_path_for", "wood_wall")) == "res://assets/art/facilities/wood_wall.tres",
		str(view.call("texture_path_for", "wood_wall")))
	var registered: Array = view.call("registered_not_painted")
	# Unused art must still be listed, so a later slice enables a type by adding it
	# to BuildingTypes rather than by re-importing the sprite.
	_check("unused_art_still_registered",
		registered.has("campfire") and registered.has("small_cabin")
		and not bool(view.call("has_texture", "campfire")),
		str(registered))

	var origin := Vector2i(-114, -117)
	var placed: Dictionary = world.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, origin)
	_check("bench_place_ok", bool(placed.get("ok", false)), str(placed))
	await _wait_frames(4)

	_check("bench_drawn", int(world.call("drawn_building_count")) == 1,
		"drawn=%d" % int(world.call("drawn_building_count")))
	_check("bench_drawn_with_sprite", int(world.call("drawn_building_sprites")) == 1,
		"sprites=%d" % int(world.call("drawn_building_sprites")))
	var paths: Array = world.call("drawn_building_texture_paths")
	_check("bench_sprite_path_used", paths.size() == 1 and str(paths[0]).ends_with("research_bench.tres"), str(paths))
	var origins: Array = world.call("drawn_building_origins")
	_check("bench_drawn_at_origin", origins.size() == 1 and origins[0] == origin, str(origins))

	# Sprite own maths: 2x1 footprint at 16 px, exactly over the two footprint cells.
	var rect: Rect2 = view.call("building_rect", "research_bench", origin)
	_check("bench_rect_matches_footprint", rect == Rect2(origin.x * 16, origin.y * 16, 32, 16), str(rect))
	var tex: Texture2D = view.call("texture_for", "research_bench")
	var tex_size: String = "%dx%d" % [tex.get_width(), tex.get_height()] if tex != null else "null"
	_check("bench_texture_region", tex != null and tex.get_width() == 576 and tex.get_height() == 252, tex_size)

	# The interaction cell sits south of the bench and must not be covered by the
	# sprite: readability of the marker is part of the contract.
	var station: Vector2i = world.call("building_interact", str(placed.get("id", "")))
	_check("bench_interact_tile_south", station == Vector2i(origin.x, origin.y + 1), str(station))
	_check("bench_sprite_does_not_cover_interact", not rect.has_point(Vector2(station.x * 16 + 8, station.y * 16 + 8)),
		"rect=%s station=%s" % [str(rect), str(station)])


# ---------------------------------------------------------------- shot checks

func _run_shot() -> void:
	var tree: SceneTree = get_tree()
	tree.change_scene_to_file(MAIN_MENU_PATH)
	await _wait_frames(8)
	await _shot("01_main_menu")
	_check("shot_menu_loaded", tree.current_scene != null and str(tree.current_scene.scene_file_path) == MAIN_MENU_PATH,
		str(tree.current_scene.scene_file_path) if tree.current_scene != null else "null")

	var button: Button = _find_button(tree.current_scene, "NewGameButton")
	_check("shot_menu_entry_button", button != null, "NewGameButton")
	if button == null:
		return
	button.emit_signal("pressed")

	var arrived: bool = await _wait_until(func():
		return tree.current_scene != null and str(tree.current_scene.scene_file_path) == COLONY_SCENE, 1200)
	_check("shot_entered_colony", arrived,
		str(tree.current_scene.scene_file_path) if tree.current_scene != null else "null")
	if not arrived:
		return
	await _wait_frames(30)

	var world: Node = tree.current_scene
	var view: Object = world.get_node_or_null("TileMapLayer")
	_check("shot_world_has_art", bool(world.call("terrain_uses_real_art")), "terrain atlas")
	await _wait_until(func(): return int(view.call("rendered_atlas", Vector2i(1, 1))) >= 0, 900)
	await _shot("02_colony_terrain")

	# Zoom in on the starting area so the tile art is legible in the screenshot.
	var camera: Camera2D = world.get_node_or_null("Camera2D") as Camera2D
	if camera != null:
		camera.zoom = Vector2(4, 4)
		camera.global_position = Vector2(40, 40)
	await _wait_frames(6)
	await _shot("03_terrain_closeup")

	# Fog edge built from real movement: colonist 0 sweeps a corridor eastwards and
	# then leaves, so the corridor becomes explored-but-hidden (dimmed memory), while
	# colonist 1 stays at its end to keep a genuinely visible island next to it.
	if camera != null:
		camera.zoom = Vector2(1.5, 1.5)
	await _reveal_corridor(world, camera)
	await _shot("04_fog_edge")

	# Research bench in the production scene, on revealed terrain so the sprite is
	# readable against real ground rather than against the fog mask.
	if camera != null:
		camera.zoom = Vector2(4, 4)
	var origin := Vector2i(4, 6)
	var placed: Dictionary = world.call("place_building", BuildingTypesScript.TYPE_RESEARCH_BENCH, origin)
	_check("shot_bench_placed", bool(placed.get("ok", false)), str(placed))
	await _wait_frames(6)
	if camera != null:
		camera.global_position = Vector2(origin.x * 16 + 16, origin.y * 16 + 16)
	await _wait_frames(20)
	_check("shot_bench_sprite", int(world.call("drawn_building_sprites")) == 1,
		"sprites=%d" % int(world.call("drawn_building_sprites")))
	await _shot("05_research_bench")


func _reveal_corridor(world: Node, camera: Camera2D) -> void:
	for tile in [Vector2i(24, 8), Vector2i(32, 8)]:
		world.call("debug_move_colonist_keep_work", 0, Vector2(tile.x * 16 + 8, tile.y * 16 + 8))
		await _wait_frames(4)
	# Leave the corridor: what the colony already saw turns into dimmed memory.
	world.call("debug_move_colonist_keep_work", 0, Vector2(60 * 16 + 8, 60 * 16 + 8))
	# A second colonist keeps the western end genuinely visible, so one frame shows
	# all three states side by side: visible, dimmed memory, never-explored black.
	world.call("debug_move_colonist_keep_work", 1, Vector2(12 * 16 + 8, 8 * 16 + 8))
	if camera != null:
		camera.global_position = Vector2(26 * 16 + 8, 8 * 16 + 8)
	await _wait_frames(30)


# --------------------------------------------------------------------- helpers

func _finish() -> void:
	var code: int = RegressionResultScript.finish(
		_passed + _failed, _passed, _failed, _failed == 0)
	print("[ART_RESULT] mode=%s ok=%s passed=%d failed=%d exit=%d head=%s" % [
		_mode, str(code == 0), _passed, _failed, code, _head,
	])
	await _wait_frames(60)
	get_tree().quit(code)


func _check(name: String, condition: bool, detail: String = "") -> void:
	if condition:
		_passed += 1
	else:
		_failed += 1
	print("[ART_CHECK] %s=%s %s" % [name, "true" if condition else "false", detail])


func _terrain_at(world: Node, world_tile: Vector2i) -> int:
	var chunk: Vector2i = CoordsScript.world_to_chunk(world_tile)
	var data: Object = world.call("chunk_data", chunk)
	if data == null:
		return -1
	return int(data.call("get_tile", CoordsScript.world_to_local_tile(world_tile)))


func _region_bytes(img: Image, col: int, row: int, tile: int) -> PackedByteArray:
	return img.get_region(Rect2i(col * tile, row * tile, tile, tile)).get_data()


func _region_min_alpha(img: Image, col: int, row: int, tile: int) -> int:
	var lowest: int = 255
	for y in tile:
		for x in tile:
			lowest = mini(lowest, img.get_pixel(col * tile + x, row * tile + y).a8)
	return lowest


func _region_luma(img: Image, col: int, row: int, tile: int) -> float:
	var total: float = 0.0
	var count: int = 0
	for y in tile:
		for x in tile:
			var c: Color = img.get_pixel(col * tile + x, row * tile + y)
			total += 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
			count += 1
	return total / float(maxi(count, 1))


func _tile_from_key(key: String) -> Vector2i:
	var parts: PackedStringArray = key.trim_prefix("(").trim_suffix(")").split(",")
	if parts.size() != 2:
		return Vector2i.ZERO
	return Vector2i(int(parts[0].strip_edges()), int(parts[1].strip_edges()))


func _find_button(root: Node, name_hint: String) -> Button:
	if root == null:
		return null
	if root is Button and (root.name == name_hint or str(root.name).contains("NewGame")):
		return root as Button
	for child in root.get_children():
		var found: Button = _find_button(child, name_hint)
		if found != null:
			return found
	return null


func _shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	var err: int = img.save_png(path)
	_check("shot_%s" % tag, err == OK, path)


func _wait_frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 600) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false
