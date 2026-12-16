extends Node

## Issue #31 verification driver: "can the player see what the first loop is
## about?"
##
## The first playable slice ("chop a tree, carry the wood, finish the bench")
## was mechanically complete before this task but visually blind in three places:
##
##   * a ground item stack had NO pixel at all, so the log a felled tree leaves
##     behind was visible only as a HUD text line;
##   * the production scene had no `TreeLayer`, so `TreeView` was never bound and
##     every tree in the world was invisible;
##   * a colonist was an 11 px octagon with no facing and no pose.
##
## This driver asserts the three fixes against the REAL production scene
## (`colony_world.tscn`), not a test-only stand-in:
##
##   structure -- ItemLayer/TreeLayer exist, are bound, and draw in the right
##                order (above trees, below buildings);
##   trees     -- a mature tree tile in a real forest actually renders a sprite,
##                and a treeless tile stays empty;
##   items     -- a wood pile renders an icon, an unseen pile does not, a pile
##                that comes back into sight does again, an ore pile stays owned
##                by OreView, and the icon survives a chunk unload/reload;
##   figure    -- a colonist is a 4-frame Sprite2D with distinct poses, not the
##                placeholder polygon, and keeps the identity colour.
##
## Every check prints one `[READ_CHECK] name=true|false detail` line. The exit
## code is the contract: 0 only when every check passed, 2 otherwise.
##
## Run:
##   <godot> --headless --path godot res://scenes/dev/readability_test.tscn

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const ColonistArtScript = preload("res://scripts/world/colonist_art.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")

## A tile inside the initially resident chunk that no colonist can see: it is
## the "pile the player has not discovered yet" subject.
const HIDDEN_TILE := Vector2i(30, 30)
## Trees only grow on forest terrain, so the search radius has to leave the
## grass the colony starts on.
const TREE_SEARCH_RADIUS: int = 72

var _passed: int = 0
var _failed: int = 0


func _ready() -> void:
	await get_tree().process_frame
	await _run()
	_finish()


func _run() -> void:
	var world: Node = get_node_or_null("World")
	_check("scene_world_present", world != null, "colony_world.tscn instance")
	if world == null:
		return
	var streamer: Object = world.get_node_or_null("ChunkStreamer")
	var fog: Object = world.get("fog")
	var state: Object = fog.get("state") if fog != null else null
	var terrain: Object = world.get_node_or_null("TileMapLayer")
	_check("scene_streamer_present", streamer != null, "ChunkStreamer")
	_check("scene_fog_present", state != null, "FogState")
	if streamer == null or state == null:
		return
	# Chunks apply over several frames; every later check needs a settled world.
	var settled: bool = await _wait_until(func():
		return terrain != null and int(terrain.call("rendered_atlas", Vector2i(1, 1))) >= 0, 900)
	_check("scene_chunks_settled", settled, "tile (1,1) painted")

	_check_exploration_map()
	_check_layer_wiring(world)
	_check_player_reason_localization()
	await _check_trees(world, streamer)
	await _check_building_vegetation(world, state, streamer)
	await _check_ground_items(world, streamer, state)
	await _check_ore_ownership(world, streamer)
	await _check_item_reload(world)
	_check_visible_stack_budget(world, streamer)
	await _check_colonist_figure(world)


# Exploration map is a projection, never a generator or live resource query.
func _check_exploration_map() -> void:
	var memory = preload("res://scripts/world/exploration_state.gd").new()
	var map = preload("res://scripts/ui/world_map_canvas.gd").new()
	map.size = Vector2(320, 240)
	var center := Vector2i(-100, -200)
	var ore_tile: Vector2i = center + Vector2i(1, 0)
	var corrupt_tile: Vector2i = center + Vector2i(0, 1)
	var unknown_tile: Vector2i = center + Vector2i(2, 0)
	memory.mark_visible(center, 2)
	memory.mark_visible(ore_tile, 4, {"ore_id": 1, "remaining": 3})
	memory.mark_visible(corrupt_tile, 3, null, memory.PLANT_CORRUPT_BIT)
	map.bind_memory(memory, center)
	_check("map_negative_coordinates", map.tile_at(map.map_rect().get_center()) == center,
		"center remains an absolute negative tile")
	_check("map_outside_letterbox_not_selectable", map.tile_at(Vector2(1, 120)) == null,
		"blank margins do not map to world coordinates")
	_check("map_unknown_black_and_no_jump", map.remembered_color(unknown_tile) == Color.BLACK
		and not map.is_jump_allowed(unknown_tile), "unknown stays unknown")
	_check("map_known_jump", map.is_jump_allowed(center), "explored tile can be visited")
	var iron_color: Color = map.remembered_color(ore_tile)
	var purple: Color = map.remembered_color(corrupt_tile)
	_check("map_ore_and_corruption_distinct", iron_color == map.IRON and purple == map.CORRUPTION,
		"remembered iron and corrupted land use distinct colors")
	memory.clear_visible()
	_check("map_fog_retains_dimmed_memory", map.remembered_color(ore_tile) == iron_color.darkened(0.42)
		and map.remembered_color(corrupt_tile) == purple.darkened(0.42),
		"only visibility changes while observations persist")
	memory.mark_visible(ore_tile, 4, {"ore_id": 1, "remaining": 0})
	_check("map_depleted_ore_loses_marker", map.remembered_color(ore_tile) == map.TERRAIN[4],
		"new observation replaces old ore memory")
	map.change_zoom(1)
	var before: Dictionary = memory.serialize()
	_check("map_zoom_bounded", map.span() == 256 and map.bounds().size == Vector2i(256, 256),
		"largest view has fixed cell budget")
	_check("map_render_budget", map.step_render(100000) == 4096,
		"requested work cannot exceed per-frame cap")
	map.set_center(center + Vector2i(64, 0))
	_check("map_pan_restarts_at_new_coordinates", map.tile_at(map.map_rect().get_center()) == center + Vector2i(64, 0)
		and map.step_render(4096) == 4096, "pan invalidates pending pixels")
	_check("map_render_does_not_mutate_memory", before == memory.serialize(),
		"zoom, pan and painting do not reveal new cells")
	map.free()


# ----------------------------------------------------------------- structure

func _check_layer_wiring(world: Node) -> void:
	var item: Node = world.get_node_or_null("ItemLayer")
	_check("item_layer_present", item != null, "ItemLayer in colony_world.tscn")
	_check("item_layer_uses_item_view", item != null and item.has_method("drawn_count"),
		"ItemView script / drawn_count")
	_check("item_layer_bound_by_controller", world.get("_item_view") != null,
		"controller _item_view")
	_check("item_layer_has_streamer", item != null and item.get("_streamer") != null,
		"ItemView._streamer")
	_check("item_layer_receives_fog", item != null and item.get("_fog_state") != null,
		"ItemView._fog_state")

	var tree: Node = world.get_node_or_null("TreeLayer")
	_check("tree_layer_present", tree != null, "TreeLayer in colony_world.tscn")
	_check("tree_layer_uses_tree_view", tree != null and tree.has_method("rendered_tree_kind"),
		"TreeView script / rendered_tree_kind")
	_check("tree_layer_bound_by_controller", world.get("_tree_view") != null,
		"controller _tree_view")

	# Draw order matters for readability: items sit above terrain/plants/trees and
	# below buildings, so a wall never hides the pile at its foot.
	var order: Array = []
	for child in world.get_children():
		order.append(str(child.name))
	var item_index: int = order.find("ItemLayer")
	var tree_index: int = order.find("TreeLayer")
	var building_index: int = order.find("BuildingLayer")
	_check("item_layer_above_trees", item_index > tree_index and tree_index >= 0, str(order))
	_check("item_layer_below_buildings", item_index >= 0 and item_index < building_index, str(order))


# --------------------------------------------------------------------- trees

func _check_trees(world: Node, streamer: Object) -> void:
	var view: Object = world.get_node_or_null("TreeLayer")
	if view == null:
		_check("trees_are_painted", false, "no TreeLayer")
		return
	# Find a mature tree deterministically instead of hoping one is next door.
	var tree_tile: Vector2i = _find_mature_tree(streamer, Vector2i(1, 1), TREE_SEARCH_RADIUS)
	_check("world_contains_mature_trees", tree_tile != Vector2i(-1, -1),
		"nearest mature tree: %s (search radius %d)" % [str(tree_tile), TREE_SEARCH_RADIUS])
	if tree_tile == Vector2i(-1, -1):
		return

	# Walking there is the player path: a colonist must actually see the tile,
	# because TreeView refuses to paint anything the colony cannot see. The work
	# scheduler keeps issuing orders, so the colonist is pinned every frame --
	# otherwise it walks off, the tile falls back to dimmed memory and the tree is
	# correctly erased again mid-wait.
	var eye: Vector2 = Vector2(tree_tile.x * 16 + 8, tree_tile.y * 16 + 8)
	world.call("debug_move_camera", eye)
	var painted: bool = await _wait_until(_tree_painted_with_colonist.bind(world, view, tree_tile, eye), 900)
	_check("mature_tree_is_painted", painted,
		"rendered_tree_kind(%s)=%d" % [str(tree_tile), int(view.call("rendered_tree_kind", tree_tile))])
	_check("tree_sprite_is_not_the_stump",
		int(view.call("rendered_tree_kind", tree_tile)) == 1,
		"kind=%d (1 = mature canopy)" % int(view.call("rendered_tree_kind", tree_tile)))

	# Negative: a tile with no tree must stay empty, otherwise a layer that paints
	# everything would pass the positive check too.
	var found_empty: bool = false
	var empty_tile := Vector2i(-1, -1)
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			var t := Vector2i(tree_tile.x + dx, tree_tile.y + dy)
			if t == tree_tile:
				continue
			if int(view.call("rendered_tree_kind", t)) < 0 \
					and not bool(streamer.call("tree_cell_anywhere", t).get("mature", false)):
				found_empty = true
				empty_tile = t
	_check("treeless_tile_stays_empty", found_empty,
		"tile %s rendered=%d" % [str(empty_tile),
			int(view.call("rendered_tree_kind", empty_tile))])

	# Back to the colony so the item checks run on the spawn chunks.
	world.call("debug_move_colonist_keep_work", 0, Vector2(24.0, 24.0))
	world.call("debug_move_camera", Vector2(8.0, 8.0))
	await _wait_frames(4)


## Predicate for the tree wait: keeps a colonist standing on the tile so the fog
## cannot take the tile away between frames.
func _tree_painted_with_colonist(world: Node, view: Object, tree_tile: Vector2i, eye: Vector2) -> bool:
	world.call("debug_move_colonist_keep_work", 0, eye)
	return int(view.call("rendered_tree_kind", tree_tile)) >= 1


func _find_mature_tree(streamer: Object, centre: Vector2i, radius: int) -> Vector2i:
	var best: Vector2i = Vector2i(-1, -1)
	var best_distance: int = 0x7fffffff
	for dy in range(-radius, radius + 1, 3):
		for dx in range(-radius, radius + 1, 3):
			var t := Vector2i(centre.x + dx, centre.y + dy)
			var info: Dictionary = streamer.call("tree_cell_anywhere", t)
			if not bool(info.get("mature", false)):
				continue
			var distance: int = maxi(absi(dx), absi(dy))
			if distance < best_distance:
				best_distance = distance
				best = t
	return best


# ------------------------------------------------------- building / vegetation

func _check_building_vegetation(world: Node, state: Object, streamer: Object) -> void:
	var plant_view: Object = world.get_node_or_null("PlantLayer")
	if plant_view == null:
		_check("building_vegetation_layer_present", false, "no PlantLayer")
		return
	var ready: bool = await _wait_until(func():
		return bool(world.call("plant_view_has_chunk", Vector2i(0, 0))), 900)
	_check("plant_layer_chunk_ready_for_occupancy", ready, "origin chunk applied")
	if not ready:
		return
	var tile: Vector2i = _find_visible_vegetation(state, plant_view)
	_check("visible_vegetation_fixture_found", tile != Vector2i(-1, -1), str(tile))
	if tile == Vector2i(-1, -1):
		return
	var before: int = int(plant_view.call("rendered_plant_atlas", tile))
	var before_kind: String = str(plant_view.call("plant_kind", before))
	var plant_before: Dictionary = (streamer.call("get_plant_at", tile) as Dictionary).duplicate(true)
	var fake_colony: Object = ColonyStateScript.new()
	var placed: Dictionary = fake_colony.call("place_blueprint", "wood_door", tile)
	_check("vegetation_blueprint_fixture_created", bool(placed.get("ok", false)), str(placed))
	if not bool(placed.get("ok", false)):
		return
	plant_view.call("set_occupancy_source", fake_colony)
	var masked: int = int(plant_view.call("rendered_plant_atlas", tile))
	_check("building_footprint_masks_vegetation", masked < 0,
		"before=%s/%d after=%d" % [before_kind, before, masked])
	var plant_masked: Dictionary = (streamer.call("get_plant_at", tile) as Dictionary).duplicate(true)
	_check("occupancy_mask_leaves_plant_data_intact", plant_masked == plant_before,
		"before=%s masked=%s" % [str(plant_before), str(plant_masked)])
	fake_colony.call("remove_building", str(placed.get("id", "")))
	plant_view.call("set_occupancy_source", fake_colony)
	var restored: int = int(plant_view.call("rendered_plant_atlas", tile))
	_check("removing_blueprint_restores_vegetation", restored == before,
		"before=%d restored=%d" % [before, restored])
	var plant_after: Dictionary = (streamer.call("get_plant_at", tile) as Dictionary).duplicate(true)
	_check("removed_blueprint_leaves_plant_data_intact", plant_after == plant_before,
		"before=%s after=%s" % [str(plant_before), str(plant_after)])
	plant_view.call("set_occupancy_source", world.get("colony"))


func _find_visible_vegetation(state: Object, plant_view: Object) -> Vector2i:
	for dy in range(-8, 9):
		for dx in range(-8, 9):
			var tile := Vector2i(1 + dx, 1 + dy)
			if int(state.call("get_state", tile)) != 2:
				continue
			var atlas: int = int(plant_view.call("rendered_plant_atlas", tile))
			var kind: String = str(plant_view.call("plant_kind", atlas))
			if kind == "vegetation_young" or kind == "vegetation_mature":
				return tile
	return Vector2i(-1, -1)


func _check_player_reason_localization() -> void:
	var previous_locale: String = TranslationServer.get_locale()
	TranslationServer.set_locale("en")
	_check("tree_felled_reason_is_english",
		PlayerTextScript.reason_label("tree felled") == "Tree felled",
		PlayerTextScript.reason_label("tree felled"))
	_check("manual_move_reason_is_english",
		PlayerTextScript.reason_label("manual move") == "Manual move",
		PlayerTextScript.reason_label("manual move"))
	var automatic_move: Dictionary = {"job": "mine", "state": "moving to work"}
	var manual_move: Dictionary = {"job": "", "state": "manual moving"}
	var idle: Dictionary = {"job": "", "state": "idle"}
	_check("move_labels_are_english",
		PlayerTextScript.job_label(automatic_move) == "Mining ore"
		and PlayerTextScript.job_label(manual_move) == "Walking"
		and PlayerTextScript.colonist_detail(manual_move).contains("on the way")
		and PlayerTextScript.colonist_detail(manual_move).contains("Manual move")
		and PlayerTextScript.job_label(idle) == "Idle",
		"automatic=Mining ore; manual=Walking + Manual move; idle=Idle")
	TranslationServer.set_locale("zh_CN")
	_check("tree_felled_reason_is_chinese",
		PlayerTextScript.reason_label("tree felled") == "树木已砍倒",
		PlayerTextScript.reason_label("tree felled"))
	_check("manual_move_reason_is_chinese",
		PlayerTextScript.reason_label("manual move") == "手动移动",
		PlayerTextScript.reason_label("manual move"))
	var zh_automatic_move: Dictionary = {"job": "mine", "state": "moving to work"}
	var zh_manual_move: Dictionary = {"job": "", "state": "manual moving"}
	var zh_idle: Dictionary = {"job": "", "state": "idle"}
	_check("move_labels_are_chinese",
		PlayerTextScript.job_label(zh_automatic_move) == "正在采矿"
		and PlayerTextScript.job_label(zh_manual_move) == "行走中"
		and PlayerTextScript.colonist_detail(zh_manual_move).contains("手动移动")
		and PlayerTextScript.job_label(zh_idle) == "空闲",
		"automatic=正在采矿; manual=行走中 + 手动移动; idle=空闲")
	TranslationServer.set_locale(previous_locale)


# -------------------------------------------------------------- ground items

func _check_ground_items(world: Node, streamer: Object, state: Object) -> void:
	var item: Object = world.get_node_or_null("ItemLayer")
	if item == null:
		_check("wood_pile_has_icon", false, "no ItemLayer")
		return
	# Park a colonist on the pile tile so visibility cannot race the assertion.
	world.call("debug_move_colonist_keep_work", 0, Vector2(40.0, 40.0))
	var wood_tile := Vector2i(2, 2)
	await _wait_frames(4)
	var added: Dictionary = world.call("debug_add_ground_items", wood_tile,
		ItemTypesScript.ID_WOOD_LOG, 4)
	_check("wood_deposit_ok", bool(added.get("ok", false)), str(added))

	var drawn: bool = await _wait_until(func():
		return str(item.call("item_at", wood_tile)) == ItemTypesScript.ID_WOOD_LOG, 240)
	_check("wood_pile_has_icon", drawn, "item_at(%s)=%s" % [str(wood_tile),
		str(item.call("item_at", wood_tile))])
	_check("wood_icon_is_in_the_atlas",
		(item.call("icon_columns") as Dictionary).has(ItemTypesScript.ID_WOOD_LOG),
		str((item.call("icon_columns") as Dictionary).keys()))
	_check("drawn_count_counts_the_pile", int(item.call("drawn_count")) >= 1,
		"drawn=%d" % int(item.call("drawn_count")))

	# Every drawn icon must be a real stack the chunk agrees with: the layer is a
	# projection, never a second source of truth.
	var streamed: Array = streamer.call("active_ground_stacks", 4096)
	var projected: bool = false
	for entry_v in streamed:
		var entry: Dictionary = entry_v as Dictionary
		if entry.get("tile") == wood_tile \
				and str(entry.get("item_type_id", "")) == ItemTypesScript.ID_WOOD_LOG \
				and int(entry.get("count", 0)) == 4:
			projected = true
	_check("stack_is_projected_from_chunk", projected, "%d stacks resident" % streamed.size())

	# Different item types may coexist at one cell. Both must remain represented
	# instead of the last iterated stack overwriting the first icon.
	var plant_added: Dictionary = world.call("debug_add_ground_items", wood_tile,
		ItemTypesScript.ID_PLANT_MATERIAL, 3)
	_check("second_item_type_deposit_ok", bool(plant_added.get("ok", false)), str(plant_added))
	var mixed_visible: bool = await _wait_until(func():
		var ids: Array = item.call("items_at", wood_tile)
		return ids.has(ItemTypesScript.ID_WOOD_LOG) and ids.has(ItemTypesScript.ID_PLANT_MATERIAL), 240)
	_check("same_tile_mixed_items_both_drawn", mixed_visible,
		"items_at=%s" % str(item.call("items_at", wood_tile)))
	_check("same_tile_mixed_items_have_two_icons", int(item.call("drawn_count")) >= 2,
		"drawn=%d" % int(item.call("drawn_count")))
	_check("unknown_item_fallback_registered",
		(item.call("icon_columns") as Dictionary).has("__unknown__"),
		str((item.call("icon_columns") as Dictionary).keys()))

	# The two icons are a read-only projection, not two independent click
	# targets: a right-click pickup still chooses one type by total count (ties
	# by id). Assert the shipped semantics instead of claiming per-icon picking.
	var chosen: String = str(world.call("pickup_item_type_at", wood_tile))
	_check("mixed_pile_pickup_uses_largest_total",
		chosen == ItemTypesScript.ID_WOOD_LOG,
		"wood=4 plant=3 picked=%s icons=%s" % [chosen, str(item.call("items_at", wood_tile))])
	world.call("debug_add_ground_items", wood_tile, ItemTypesScript.ID_PLANT_MATERIAL, 2)
	var chosen_after: String = str(world.call("pickup_item_type_at", wood_tile))
	_check("mixed_pile_pickup_follows_new_largest_total",
		chosen_after == ItemTypesScript.ID_PLANT_MATERIAL,
		"wood=4 plant=5 picked=%s" % chosen_after)
	var tie_tile := Vector2i(6, 6)
	world.call("debug_add_ground_items", tie_tile, ItemTypesScript.ID_WOOD_LOG, 2)
	world.call("debug_add_ground_items", tie_tile, ItemTypesScript.ID_PLANT_MATERIAL, 2)
	_check("mixed_pile_pickup_tie_breaks_on_item_id",
		str(world.call("pickup_item_type_at", tie_tile)) == ItemTypesScript.ID_PLANT_MATERIAL,
		"wood=2 plant=2 picked=%s" % str(world.call("pickup_item_type_at", tie_tile)))

	# Fog gate. The pile exists in a resident chunk but no colonist has seen it.
	var hidden_added: Dictionary = world.call("debug_add_ground_items", HIDDEN_TILE,
		ItemTypesScript.ID_WOOD_LOG, 2)
	_check("hidden_pile_deposited", bool(hidden_added.get("ok", false)), str(hidden_added))
	_check("hidden_tile_is_unexplored", int(state.call("get_state", HIDDEN_TILE)) == 0,
		"state=%d" % int(state.call("get_state", HIDDEN_TILE)))
	await _wait_frames(20)
	_check("unseen_pile_not_drawn", str(item.call("item_at", HIDDEN_TILE)) == "",
		"item_at(%s)=%s" % [str(HIDDEN_TILE), str(item.call("item_at", HIDDEN_TILE))])

	# Walking a colonist there is what reveals it: the same pile must appear with
	# no data change at all.
	world.call("debug_move_colonist_keep_work", 1, Vector2(HIDDEN_TILE.x * 16 + 8, HIDDEN_TILE.y * 16 + 8))
	var revealed: bool = await _wait_until(func():
		return str(item.call("item_at", HIDDEN_TILE)) == ItemTypesScript.ID_WOOD_LOG, 600)
	_check("revealed_pile_drawn", revealed, "item_at(%s)=%s" % [str(HIDDEN_TILE),
		str(item.call("item_at", HIDDEN_TILE))])

	# Leaving the tile turns it into dimmed fog memory, which has no item channel:
	# showing a remembered pile would claim a stack the save cannot prove.
	world.call("debug_move_colonist_keep_work", 1, Vector2(136.0, 72.0))
	var hidden_again: bool = await _wait_until(func():
		return str(item.call("item_at", HIDDEN_TILE)) == "", 600)
	_check("pile_hidden_again_after_leaving", hidden_again,
		"item_at(%s)=%s" % [str(HIDDEN_TILE), str(item.call("item_at", HIDDEN_TILE))])


# ------------------------------------------------------------- ore ownership

func _check_ore_ownership(world: Node, streamer: Object) -> void:
	var item: Object = world.get_node_or_null("ItemLayer")
	var ore_view: Object = world.get_node_or_null("OreLayer")
	var ore_tile := Vector2i(3, 3)
	var added: Dictionary = world.call("debug_add_ground_items", ore_tile,
		ItemTypesScript.ID_IRON_ORE, 3)
	_check("ore_deposit_ok", bool(added.get("ok", false)), str(added))
	await _wait_frames(20)
	# Two layers painting one cell would read as two piles, so the ore keeps its
	# existing representation and the item layer must stay out of it.
	_check("ore_pile_left_to_ore_view", str(item.call("item_at", ore_tile)) == "",
		"item_at(%s)=%s" % [str(ore_tile), str(item.call("item_at", ore_tile))])
	_check("ore_view_still_owns_the_pile",
		ore_view != null and int(ore_view.call("rendered_ore_atlas", ore_tile)) >= 0,
		"OreView atlas=%d" % (int(ore_view.call("rendered_ore_atlas", ore_tile)) if ore_view != null else -1))


# --------------------------------------------------------------- reload path

func _check_item_reload(world: Node) -> void:
	var item: Object = world.get_node_or_null("ItemLayer")
	var wood_tile := Vector2i(2, 2)
	var eye := Vector2(40.0, 40.0)
	world.call("debug_move_camera", Vector2(16008.0, 16008.0))
	var cleared: bool = await _wait_until(func():
		return str(item.call("item_at", wood_tile)) == "", 900)
	_check("pile_cleared_when_chunk_unloads", cleared, "drawn=%d" % int(item.call("drawn_count")))
	world.call("debug_move_camera", Vector2(8.0, 8.0))
	# The pile is only painted while a colonist can see the tile, and the work
	# scheduler keeps walking the colonist away; pin it for the duration.
	var back: bool = await _wait_until(func():
		world.call("debug_move_colonist_keep_work", 0, eye)
		return str(item.call("item_at", wood_tile)) == ItemTypesScript.ID_WOOD_LOG, 900)
	_check("pile_repainted_when_chunk_returns", back, "drawn=%d" % int(item.call("drawn_count")))
	_check("item_view_is_read_only",
		not item.has_method("serialize") and not item.has_method("save_state"),
		"no write path on the overlay")


# ------------------------------------------------------- bounded visible pass

## The old order (global sort -> truncate -> fog filter) let twelve earlier
## piles consume a limit of three, so this late visible pile never reached the
## layer. The predicate is the same shape ItemView passes through ItemView's
## fog gate; the unfiltered call is the negative control.
func _check_visible_stack_budget(world: Node, streamer: Object) -> void:
	var late_tile := Vector2i(14, 14)
	for x in range(1, 13):
		world.call("debug_add_ground_items", Vector2i(x, 1), ItemTypesScript.ID_WOOD_LOG, 1)
	var seeded: Dictionary = world.call("debug_add_ground_items", late_tile,
		ItemTypesScript.ID_WOOD_LOG, 1)
	_check("visibility_budget_fixture_seeded", bool(seeded.get("ok", false)), str(seeded))
	var filtered: Array = streamer.call("active_ground_stacks", 3,
		Callable(self, "_accept_only_late_tile"))
	_check("visible_filter_precedes_stack_limit", _array_has_tile(filtered, late_tile),
		"filtered=%s" % str(_tiles_of(filtered)))
	var unfiltered: Array = streamer.call("active_ground_stacks", 3)
	_check("unfiltered_limit_drops_late_tile", not _array_has_tile(unfiltered, late_tile),
		"unfiltered=%s" % str(_tiles_of(unfiltered)))
	var again: Array = streamer.call("active_ground_stacks", 3,
		Callable(self, "_accept_only_late_tile"))
	_check("visible_budget_result_is_stable", _tiles_of(filtered) == _tiles_of(again),
		"%s vs %s" % [str(_tiles_of(filtered)), str(_tiles_of(again))])


func _accept_only_late_tile(tile: Vector2i, _item_type_id: String) -> bool:
	return tile == Vector2i(14, 14)


func _array_has_tile(entries: Array, tile: Vector2i) -> bool:
	for entry_v in entries:
		if (entry_v as Dictionary).get("tile") == tile:
			return true
	return false


func _tiles_of(entries: Array) -> Array:
	var out: Array = []
	for entry_v in entries:
		out.append(str((entry_v as Dictionary).get("tile", Vector2i(-1, -1))))
	out.sort()
	return out


# ------------------------------------------------------------------- figure

func _check_colonist_figure(world: Node) -> void:
	var colonists: Node = world.get_node_or_null("Colonists")
	var colonist: Node = colonists.get_child(0) if colonists != null and colonists.get_child_count() > 0 else null
	_check("colonist_present", colonist != null, "Colonists/Colonist0")
	if colonist == null:
		return
	var visual: Dictionary = colonist.call("visual_state")
	_check("colonist_uses_sprite", bool(visual.get("has_sprite", false)), str(visual))
	_check("colonist_sprite_has_two_pose_rows", int(visual.get("frames", 0)) == 2 * ColonistArtScript.FRAMES,
		"%d frames" % int(visual.get("frames", 0)))
	_check("colonist_not_placeholder_polygon",
		not bool(visual.get("placeholder_polygon", true)), "octagon retired")
	_check("colonist_frame_size",
		visual.get("figure_pixels") == Vector2i(ColonistArtScript.FRAME_W, ColonistArtScript.FRAME_H),
		str(visual.get("figure_pixels")))
	_check("colonist_frame_in_range",
		int(visual.get("frame", -1)) >= 0 and int(visual.get("frame", -1)) < ColonistArtScript.FRAMES,
		"frame=%d" % int(visual.get("frame", -1)))

	# The figure must stay the highest-contrast thing on screen: the retired
	# octagon's orange is kept on the tunic on purpose.
	var atlas: Image = ColonistArtScript.build_atlas().get_image()
	_check("colonist_atlas_size",
		atlas.get_size() == Vector2i(ColonistArtScript.FRAME_W * ColonistArtScript.FRAMES,
			ColonistArtScript.FRAME_H),
		str(atlas.get_size()))
	var tunic_px: int = 0
	var body_px: int = 0
	for y in atlas.get_height():
		for x in atlas.get_width():
			var c: Color = atlas.get_pixel(x, y)
			if c.a8 == 0:
				continue
			body_px += 1
			# 8-bit storage: compare the quantised value, not the float.
			if absi(c.r8 - 242) <= 2 and absi(c.g8 - 140) <= 2 and absi(c.b8 - 51) <= 2:
				tunic_px += 1
	_check("colonist_keeps_identity_colour", tunic_px >= 100, "%d tunic pixels" % tunic_px)
	_check("colonist_figure_is_not_a_blob", body_px > 400 and body_px < 700,
		"%d opaque pixels across 4 frames" % body_px)

	# Distinct poses: a walk cycle that paints the same frame four times would
	# pass every check above.
	var regions: Array[PackedByteArray] = []
	var distinct: int = 0
	for i in ColonistArtScript.FRAMES:
		var region: PackedByteArray = atlas.get_region(
			Rect2i(i * ColonistArtScript.FRAME_W, 0, ColonistArtScript.FRAME_W,
				ColonistArtScript.FRAME_H)).get_data()
		var repeated: bool = false
		for previous in regions:
			if previous == region:
				repeated = true
		if not repeated:
			distinct += 1
		regions.append(region)
	_check("colonist_frames_are_distinct", distinct == ColonistArtScript.FRAMES,
		"%d distinct poses" % distinct)

	# Walking advances the cycle and faces the direction of travel.
	colonist.call("command_move", colonist.global_position + Vector2(64.0, 0.0))
	colonist.call("simulate", 0.2)
	colonist.call("simulate", 0.2)
	await _wait_frames(2)
	var moving: Dictionary = colonist.call("visual_state")
	_check("colonist_walks_into_a_step_frame",
		int(moving.get("frame", -1)) == ColonistArtScript.FRAME_STEP_A
		or int(moving.get("frame", -1)) == ColonistArtScript.FRAME_STEP_B,
		"frame=%d" % int(moving.get("frame", -1)))
	colonist.call("command_move", colonist.global_position - Vector2(64.0, 0.0))
	colonist.call("simulate", 0.2)
	_check("colonist_faces_direction_of_travel",
		bool(colonist.call("visual_state").get("facing_left", false)), "flip_h after walking west")
	colonist.call("stop")
	colonist.call("simulate", 0.05)
	_check("colonist_returns_to_idle",
		int(colonist.call("visual_state").get("frame", -1)) == ColonistArtScript.FRAME_IDLE,
		"frame=%d" % int(colonist.call("visual_state").get("frame", -1)))


# -------------------------------------------------------------------- runner

func _check(name: String, condition: bool, detail: String = "") -> void:
	if condition:
		_passed += 1
	else:
		_failed += 1
	print("[READ_CHECK] %s=%s %s" % [name, "true" if condition else "false", detail])


func _finish() -> void:
	var ok: bool = _failed == 0
	print("[READ_RESULT] ok=%s passed=%d failed=%d exit=%d" % [
		"true" if ok else "false", _passed, _failed, 0 if ok else 2])
	get_tree().quit(0 if ok else 2)


func _wait_frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 600) -> bool:
	for i in max_frames:
		await get_tree().process_frame
		if bool(predicate.call()):
			return true
	return false
