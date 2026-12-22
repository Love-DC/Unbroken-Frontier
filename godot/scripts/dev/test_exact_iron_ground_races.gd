extends "res://scripts/dev/test_exact_iron_cargo_window.gd"

## Run with the parent's --uf-exact-iron-ground-eligibility flag and fresh isolated profile.
## World/ledger mutations below are deterministic race injections while paused.
## Orders under test use the original visible row and viewport pointer events.
const Text := preload("res://scripts/ui/player_text.gd")
const INGOT_ID := "metal.iron"

func finish() -> void:
	print("UF_EXACT_IRON_RACES passed=%d total=%d" % [passed, total])
	quit(0 if passed == 14 and total == 14 else 1)

func check_ground_eligibility(colony: Object, founder: String, actor: Node2D) -> void:
	await super.check_ground_eligibility(colony, founder, actor)
	if passed != 8:
		return
	var other := str((game.call("_living_ids") as Array)[1])
	var here: Vector2i = actor.call("world_tile")
	var source := here
	for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var p: Vector2i = here + offset
		if game.call("tile_state", p) == World.VISIBLE and game.call("is_tile_walkable", p) \
				and not game.call("has_ground_items", p) and game.call("_colonist_on_tile", p) == null \
				and (game.call("building_at", p) as Dictionary).is_empty():
			source = p
			break
	if source == here:
		return
	var key := "pickup:%d,%d" % [source.x, source.y]
	var scheduler: Object = game.get("scheduler")
	colony.call("remove_cargo", founder, 2)
	game.call("debug_add_ground_items", source, IRON, 3)
	game.call("debug_add_ground_items", source, INGOT_ID, 2)
	var initial: Dictionary = game.call("ground_items_at", source)
	await open_tile(source)
	colony.call("add_cargo", founder, LOG, 1)
	var log_stack: Dictionary = colony.call("cargo_of", founder)
	var gate: Dictionary = colony.call("can_accept_cargo", founder, INGOT_ID, 1)
	game.call("show_toast", "")
	var clicked := await click_option("pickup_iron_ingots", tr("Pick up iron ingots"))
	if not check(clicked and not hud.call("context_menu_open") and log_stack.get("item_type_id") == LOG \
			and not str(gate.get("error", "")).is_empty() and game.call("toast_text") == Text.feedback(str(gate.error)) \
			and not str(log_stack.get("cargo_id", "")).is_empty() and colony.call("cargo_of", founder) == log_stack \
			and game.call("ground_items_at", source) == initial and game.call("debug_claim_owner", key) == "" \
			and not actor.get("has_work_target"), "old row after acquiring wood does not claim, replace cargo or debit ground"):
		return
	colony.call("remove_cargo", founder, 1)
	await open_tile(source)
	game.call("show_toast", "")
	var reserved := bool(game.call("_claim_manual", other, key))
	clicked = await click_option("pickup_iron_ingots", tr("Pick up iron ingots"))
	if not check(reserved and clicked and not hud.call("context_menu_open") and game.call("toast_text") == Text.feedback("target already ordered by another colonist") \
			and game.call("debug_claim_owner", key) == other \
			and not actor.get("has_work_target") and game.call("ground_items_at", source) == initial \
			and (colony.call("cargo_of", founder) as Dictionary).is_empty(), "old row cannot steal another resident's manual claim"):
		return
	game.call("_release_manual", other)
	await open_tile(source)
	game.call("debug_remove_ground_items", source, INGOT_ID, 2)
	game.call("show_toast", "")
	clicked = await click_option("pickup_iron_ingots", tr("Pick up iron ingots"))
	if not check(clicked and not hud.call("context_menu_open") and game.call("toast_text") == tr("Pickup order changed. Open the menu again.") \
			and game.call("ground_item_count", source, IRON) == 3 \
			and game.call("ground_item_count", source, INGOT_ID) == 0 and not actor.get("has_work_target") \
			and game.call("debug_claim_owner", key) == "" and (colony.call("cargo_of", founder) as Dictionary).is_empty(),
			"old row for removed ingots refuses rather than picking the remaining ore"):
		return
	game.call("debug_add_ground_items", source, INGOT_ID, 2)
	await open_tile(source)
	clicked = await click_option("pickup_iron_ingots", tr("Pick up iron ingots"))
	var sentinel := "pickup:%d,%d" % [here.x, here.y] # Distinct physical pile from the positive case.
	var control := bool(scheduler.call("claim", sentinel, other))
	if not check(clicked and control and game.call("debug_claim_owner", key) == founder \
			and actor.get("work_kind") == "pickup" and actor.get("work_tech") == INGOT_ID \
			and game.call("ground_item_count", source, INGOT_ID) == 2, "accepted order really owns the exact pile before target invalidation"):
		return
	game.call("debug_remove_ground_items", source, INGOT_ID, 2)
	game.call("set_simulation_paused", false)
	for frame in 900:
		if game.call("debug_claim_owner", key) == "":
			break
		await process_frame
	game.call("set_simulation_paused", true)
	if not check(game.call("work_note_contains", founder, "requested ground stack is gone") \
			and not actor.get("has_work_target") and game.call("debug_claim_owner", key) == "" \
			and game.call("debug_claim_owner", sentinel) == other and (colony.call("cargo_of", founder) as Dictionary).is_empty() \
			and (colony.call("cargo_of", other) as Dictionary).is_empty() and game.call("ground_item_count", source, IRON) == 3 \
			and game.call("ground_item_count", source, INGOT_ID) == 0, "arrival reports missing ingots, leaves ore, releases only founder's claim"):
		return
	game.call("debug_add_ground_items", source, INGOT_ID, 1)
	# Arrival may now put the resident over the pile: inspect through an adjacent
	# empty approach by moving the resident before retrying the right click.
	var moved := bool(game.call("command_selected_move", World.tile_center_world(here)))
	game.call("set_simulation_paused", false)
	for frame in 900:
		if actor.call("world_tile") == here and not actor.get("has_move_target"):
			break
		await process_frame
	game.call("set_simulation_paused", true)
	await open_tile(source)
	clicked = await click_option("pickup_iron_ingots", tr("Pick up iron ingots"))
	game.call("set_simulation_paused", false)
	for frame in 900:
		if not (colony.call("cargo_of", founder) as Dictionary).is_empty():
			break
		await process_frame
	game.call("set_simulation_paused", true)
	var retry: Dictionary = colony.call("cargo_of", founder)
	check(moved and clicked and retry.get("item_type_id") == INGOT_ID and int(retry.get("count", 0)) == 1 \
			and game.call("ground_item_count", source, IRON) == 3 and game.call("ground_item_count", source, INGOT_ID) == 0 \
			and game.call("debug_claim_owner", key) == "" and game.call("debug_claim_owner", sentinel) == other,
			"fresh order after replenishment succeeds once without touching the other reservation")
