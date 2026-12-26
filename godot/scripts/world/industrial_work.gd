extends RefCounted

## Work at a powered device. The colony's underground ledger owns discovery
## and extraction. A one-load order ends only after successful placement.
const Cycle := preload("res://scripts/world/work_cycle.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Ore := preload("res://scripts/world/surface_ore.gd")
const Grid := preload("res://scripts/world/exploration_state.gd")
const Buildings := preload("res://scripts/world/building_types.gd")

var _state: Callable
var _stockpile_rejects: Callable
var _open_cell: Callable
var _stacks: Callable
var _add: Callable


func _init(state: Callable, stockpile_rejects: Callable, open_cell: Callable,
		stacks: Callable, add: Callable) -> void:
	_state = state
	_stockpile_rejects = stockpile_rejects
	_open_cell = open_cell
	_stacks = stacks
	_add = add


static func scan_ore(item: String) -> int:
	match item:
		Items.ID_IRON_ORE:
			return Ore.ORE_IRON
		Items.ID_COPPER_ORE:
			return Ore.ORE_COPPER
	return Ore.ORE_NONE


static func ready(cycle: Cycle, powered: Callable) -> bool:
	var device := str(cycle.worker.get("work_building_id"))
	if cycle.colony == null or not cycle.colony.call("is_complete", device):
		cycle.fail("Industrial device was removed")
		return false
	if cycle.colony.call("building_interact_tile", device) != cycle.tile or cycle.worker.call("world_tile") != cycle.tile:
		cycle.fail("Operator is not at the device")
		return false
	return powered.call(device)


static func _owns_order(cycle: Cycle, device: String) -> bool:
	return cycle.manual() and str(cycle.jobs.manual_claims.get(cycle.id, "")) == "industrial:" + device


## General scans repeat. A targeted scan consumes a single powered cycle
## and returns the requested item only when no matching deposit was found.
static func scan(cycle: Cycle, bounds: Object, discovered: Callable) -> String:
	var device := str(cycle.worker.get("work_building_id"))
	var item := str(cycle.worker.get("work_tech"))
	var ore := scan_ore(item)
	if ore != Ore.ORE_NONE and not _owns_order(cycle, device):
		cycle.fail(cycle.tr("Scanner or selected resident changed. Open the menu again."), false)
		return ""
	var row: Dictionary = cycle.colony.call("discover_underground", device, bounds, ore)
	if not row.is_empty():
		discovered.call(row["cells"][0])
	if ore != Ore.ORE_NONE:
		cycle.worker.call("cancel_work")
		cycle.release_manual()
		if row.is_empty():
			return item
	return ""


static func drill(cycle: Cycle, writer: Callable, redraw: Callable) -> void:
	var device := str(cycle.worker.get("work_building_id"))
	# The ledger calls the writer only for a discovered, nonempty target.
	var attempt := {"started": false}
	var write_output := func(item: String, count: int) -> bool:
		attempt.started = true
		return writer.call(item, count, device)
	var result: Dictionary = cycle.colony.call("extract_underground", device, write_output)
	if result.is_empty():
		if attempt.started:
			cycle.note("drill output blocked")
		else:
			if _owns_order(cycle, device):
				cycle.worker.call("cancel_work")
				cycle.release_manual()
			cycle.note("drill no discovered ore")
		return
	if str(cycle.jobs.notes.get(cycle.id, "")) in ["drill output blocked", "drill no discovered ore"]:
		cycle.note("")
		cycle.worker.set("auto_note", "")
	redraw.call()
	if str(cycle.worker.get("work_tech")) == "drill_once" and _owns_order(cycle, device):
		cycle.worker.call("cancel_work")
		cycle.release_manual()


func write_output(colony: Object, settings: Object, scheduler: Object, item: String,
		count: int, building_id: String) -> bool:
	var origin: Vector2i = colony.call("building_origin", building_id)
	var marked: Array[Vector2i] = []
	var neighbour_cells: Array[Vector2i] = []
	var unmarked: Array[Vector2i] = []
	for offset in [Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(2, 0), Vector2i(2, 1), Vector2i(0, 2), Vector2i(1, 2)]:
		var tile: Vector2i = origin + offset
		neighbour_cells.append(tile)
		if settings != null and settings.stockpile_tiles.has(tile):
			# Do not disturb a player's pickup claim or inspect an unseen marked cell.
			if not _stockpile_rejects.call(tile, item) \
					and _state.call(tile) == Grid.VISIBLE and (scheduler == null \
					or str(scheduler.call("owner_of", Cycle.pickup_key(tile))) == ""):
				marked.append(tile)
		else:
			unmarked.append(tile)
	# Keep a player's valid marked discharge position ahead of any implicit
	# depot; storage is an option only in the same original output footprint.
	if _ground_output(item, count, marked):
		return true
	if _depot_output(colony, item, count, neighbour_cells):
		return true
	return _ground_output(item, count, unmarked)


func _depot_output(colony: Object, item: String, count: int, cells: Array[Vector2i]) -> bool:
	if item not in [Items.ID_IRON_ORE, Items.ID_COPPER_ORE]:
		return false
	var checked: Dictionary = {}
	for tile: Vector2i in cells:
		if _state.call(tile) != Grid.VISIBLE:
			continue
		var building: Dictionary = colony.call("building_at_tile", tile)
		if str(building.get("type", "")) != Buildings.TYPE_MINERAL_DEPOT:
			continue
		var depot := str(building.get("id", ""))
		if depot.is_empty() or checked.has(depot):
			continue
		checked[depot] = true
		# Preflight the full load because the shared storage API can accept
		# only part of a transfer. The commit is synchronous with this check.
		var gate: Dictionary = colony.call("can_accept_storage", depot, item, count)
		if not bool(gate.get("ok", false)) or int(gate.get("accepted", 0)) != count:
			continue
		var result: Dictionary = colony.call("add_storage", depot, item, count)
		if bool(result.get("ok", false)) and int(result.get("accepted", 0)) == count:
			return true
	return false


func _ground_output(item: String, count: int, cells: Array[Vector2i]) -> bool:
	for tile: Vector2i in cells:
		if not _open_cell.call(tile):
			continue
		var info: Dictionary = _stacks.call(tile)
		if not bool(info.get("available", false)):
			continue
		var total: int = 0
		var compatible: bool = true
		for stack in info.get("items", []):
			if str(stack.get("item_type_id", "")) != item:
				compatible = false
				break
			total += int(stack.get("count", 0))
		if not compatible or total + count > Items.MAX_STACK_COUNT:
			continue
		var result: Dictionary = _add.call(tile, item, count)
		if bool(result.get("ok", false)):
			return true
	return false
