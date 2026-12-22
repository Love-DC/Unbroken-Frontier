extends "res://scripts/dev/test_named_farm_berry_cook_window.gd"

## Optional witness on #1011. Launch with -- --blocked-pantry-fallback.
## Keep the parent harvest, reservation, menu click and actual meal assertions.
var witnessed := false
var geometry_ok := false
var backup_ok := false


func open_site(tile: Vector2i) -> Array:
	if witnessed or not blocked_pantry_mode or game == null:
		return await super.open_site(tile)
	var colony: Object = game.call("colony_object")
	var stores: Array = colony.call("storage_ids") if colony != null else []
	if stores.size() != 1:
		return await super.open_site(tile)
	var stove := str(game.call("building_at", tile).get("id", ""))
	var id := str(game.call("selected_colonist_id"))
	var preview: Dictionary = game.call("preview_selected_meal_trip", stove, id)
	if not bool(preview.get("sample", {}).get("named_farm_berries", false)):
		return await super.open_site(tile)

	witnessed = true
	var actor: Node2D = game.call("_colonist_by_id", id)
	var here: Vector2i = actor.call("world_tile")
	var far_tile: Vector2i = preview.tile
	var goal: Vector2i = colony.call("building_interact_tile", stove)
	var pantry: Vector2i = colony.call("building_interact_tile", str(stores[0]))
	var pantry_leg: Dictionary = game.call("_plan_direct", here, pantry, 1024)
	var delta := (far_tile - goal).abs()
	var radius := maxi(delta.x, delta.y)
	for y in range(1 - radius, radius):
		for x in range(1 - radius, radius):
			var near_tile := goal + Vector2i(x, y)
			if near_tile in [here, goal, far_tile, pantry] or bool(game.call("has_ground_items", near_tile)) \
					or not bool(game.call("_plantable_farm_tile", near_tile)) \
					or game.call("_colonist_on_tile", near_tile) != null:
				continue
			# Keep the nearer pickup tile itself walkable; seal its eight exits.
			var ring: Array[Vector2i] = []
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var n := near_tile + Vector2i(dx, dy)
					if n != near_tile and bool(game.call("is_tile_walkable", n)):
						ring.append(n)
			if ring.has(here) or ring.has(goal) or ring.has(far_tile):
				continue
			for n in ring:
				game.call("debug_block_tile", n)
			# Production's first leg searches from pickup to worker and reverses it.
			var near_leg: Dictionary = game.call("_plan_direct", near_tile, here, 1024)
			var far_in: Dictionary = game.call("_plan_direct", far_tile, here, 1024)
			var far_out: Dictionary = game.call("_plan_direct", far_tile, goal, 1024)
			if str(near_leg.get("reason", "")).get_slice(":", 0) != "no_path" \
					or not bool(far_in.get("ok")) or not bool(far_out.get("ok")):
				for n in ring:
					game.call("debug_unblock_tile", n)
				continue

			game.call("mark_farm_rect", near_tile, near_tile, false)
			var before: Array = await super.open_site(tile)
			hud.call("close_context_menu")
			# Only the count at this already-marked square changes between menus.
			var added: Dictionary = game.call("debug_add_ground_items", near_tile, BERRY, 1)
			var legal := bool(game.call("_named_farm_berry_source_allowed", near_tile))
			var both: Dictionary = game.call("preview_selected_meal_trip", stove, id)
			var during: Array = await super.open_site(tile)
			hud.call("close_context_menu")
			var removed: Dictionary = game.call("debug_remove_ground_items", near_tile, BERRY, 1)
			var restored: Dictionary = game.call("preview_selected_meal_trip", stove, id)
			var after: Array = await super.open_site(tile)
			geometry_ok = str(pantry_leg.get("reason", "")).get_slice(":", 0) == "target_blocked" \
				and row_index(before, COOK) >= 0 and bool(added.get("ok")) and legal \
				and bool(removed.get("ok")) and restored.get("tile") == far_tile and row_index(after, COOK) >= 0
			backup_ok = both.get("tile") == far_tile and row_index(during, COOK) >= 0
			print("UF_TWO_FARMS fixture=%s backup=%s pantry=%s near=%s far_legs=%s/%s rows=%s/%s/%s" % [
				geometry_ok, backup_ok, pantry_leg.get("reason"), near_leg.get("reason"), far_in.get("ok"),
				far_out.get("ok"), row_index(before, COOK), row_index(during, COOK), row_index(after, COOK)])
			if backup_ok:
				# When fixed, run the parent's cook click with the nearer pile still present.
				hud.call("close_context_menu")
				geometry_ok = geometry_ok and bool(game.call("debug_add_ground_items", near_tile, BERRY, 1).get("ok"))
				return await super.open_site(tile)
			return after
	push_error("No sealed nearer field with both farther legs measured reachable")
	return await super.open_site(tile)


func finish() -> void:
	print("UF_TWO_FARMS original=%d/%d witnessed=%s fixture=%s backup=%s" % [
		passed, total, witnessed, geometry_ok, backup_ok])
	quit(0 if total == 10 and passed == 10 and witnessed and geometry_ok and backup_ok else 1)
