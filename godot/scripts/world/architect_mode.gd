class_name ArchitectMode
extends RefCounted

## Player-facing build session: menu -> placing -> blueprint or instant prototype.
##
## This is the player-facing half of building placement. It owns no nodes and
## paints nothing: it answers "which type is selected, where would it land, is
## that spot legal, and what happens when the player clicks". The controller
## forwards input, the preview node paints `preview()`, and ColonyState decides
## legality and stores the result.
##
## Industrial 02C prototypes tagged free are completed immediately; ordinary
## types keep the blueprint/material/construction lifecycle. A refused click
## changes nothing: `commit()` calls ColonyState exactly
##      once and only after `preview()` reported the spot as legal. An illegal
##      spot reports why, and the player can keep moving the cursor.

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ArchitectMenuScript = preload("res://scripts/world/architect_menu.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")
const ItemTypesScript = preload("res://scripts/world/item_types.gd")

const RESEARCH_REQUIRED_MESSAGE := "building type '%s' requires research '%s'"

const STATE_CLOSED: String = "closed"
const STATE_MENU: String = "menu"
const STATE_PLACING: String = "placing"

## Set when the last commit succeeded, so callers (and tests) can read the id
## without having to scan the registry.
var last_placed_id: String = ""
# One ephemeral single-click placement, never saved or carried to another colony.
var last_single_blueprint_id: String = ""
## Human-readable reason for the most recent refusal; "" after a success.
var last_error: String = ""

var _state: String = STATE_CLOSED
var _category: String = "structure"
var _index: int = 0
var _type_id: String = ""
var _origin: Vector2i = Vector2i.ZERO
var _has_hover: bool = false
var _colony: Object = null
var _tile_is_visible: Callable
var _tile_is_explored: Callable
var _remembered_terrain: Callable
var _dragging: bool = false
var _mouse_batch_armed: bool = false
var _drag_start: Vector2i = Vector2i.ZERO
const MAX_FLOOR_SIDE: int = 12
const MAX_WALL_LINE: int = 64


func _init() -> void:
	var categories: Array = ArchitectMenuScript.categories()
	_category = str(categories[0]) if not categories.is_empty() else ""


## The colony the session places into. A slot switch replaces the instance, and
## the session follows it rather than holding a stale one.
func set_colony(colony: Object) -> void:
	if colony != _colony:
		cancel_drag()
		last_single_blueprint_id = ""
	_colony = colony


func set_tile_visibility(query: Callable) -> void:
	_tile_is_visible = query


func set_tile_exploration(query: Callable) -> void:
	_tile_is_explored = query


func set_remembered_terrain(query: Callable) -> void:
	_remembered_terrain = query


func _uses_placement_memory(origin: Vector2i) -> bool:
	if not _remembered_terrain.is_valid() or not _tile_is_visible.is_valid():
		return false
	for tile: Vector2i in BuildingTypesScript.footprint_cells(_type_id, origin):
		if not bool(_tile_is_visible.call(tile)):
			return true
	return false


func _placement_preview(origin: Vector2i) -> Dictionary:
	if _uses_placement_memory(origin):
		return _colony.call("can_place", _type_id, origin, _remembered_terrain)
	return _colony.call("can_place", _type_id, origin)


func _footprint_is_explored(origin: Vector2i) -> bool:
	if not _tile_is_explored.is_valid():
		return true # Standalone architect fixtures have no world information gate.
	for tile: Vector2i in BuildingTypesScript.footprint_cells(_type_id, origin):
		if not bool(_tile_is_explored.call(tile)):
			return false
	return true


func colony() -> Object:
	return _colony


## --- menu ------------------------------------------------------------------

func menu_open() -> bool:
	return _state == STATE_MENU


func placing() -> bool:
	return _state == STATE_PLACING


func active() -> bool:
	return _state != STATE_CLOSED


func state() -> String:
	return _state


## Opens the menu and keeps the previous category when it still has rows, so
## reopening after building a wall does not throw the player back to the top.
func open_menu() -> void:
	cancel_drag()
	var categories: Array = ArchitectMenuScript.categories()
	if categories.is_empty():
		_state = STATE_CLOSED
		return
	if not categories.has(_category):
		_category = str(categories[0])
	_state = STATE_MENU
	_has_hover = false
	if _index < 0 or _index >= rows().size():
		_index = 0


## Fully closes the session. Clears the selected type so a later `placing()`
## cannot silently reuse it.
func close() -> void:
	cancel_drag()
	last_single_blueprint_id = ""
	_state = STATE_CLOSED
	_type_id = ""
	_has_hover = false
	last_error = ""


func toggle_menu() -> void:
	# A second B always closes, including from placing mode: the player asked for
	# the menu away, not for one more layer to escape from.
	if _state == STATE_CLOSED:
		open_menu()
	else:
		close()


func categories() -> Array:
	return ArchitectMenuScript.categories()


func category() -> String:
	return _category


func category_label() -> String:
	return ArchitectMenuScript.category_label(_category)


## Switches category (wrapping) and resets the row cursor to its first entry.
func cycle_category(step: int) -> String:
	var all: Array = ArchitectMenuScript.categories()
	if all.is_empty():
		return ""
	var at: int = all.find(_category)
	if at < 0:
		at = 0
	else:
		at = posmod(at + step, all.size())
	_category = str(all[at])
	_index = 0
	return _category


## Rows of the current category, in menu order.
func rows() -> Array:
	return ArchitectMenuScript.entries(_category)


func selected_index() -> int:
	return _index


## Moves the row cursor (wrapping) without leaving the menu.
func move_selection(step: int) -> void:
	var count: int = rows().size()
	if count <= 0:
		_index = 0
		return
	_index = posmod(_index + step, count)


## Jumps to a row by index (hotkey 1..9). Out-of-range is refused instead of
## clamped, so a key that has no row cannot silently select the last one.
func select_index(index: int) -> bool:
	if index < 0 or index >= rows().size():
		return false
	_index = index
	return true


## The row under the cursor, or {} when the category is empty.
func selected_row() -> Dictionary:
	var list: Array = rows()
	if list.is_empty():
		return {}
	if _index < 0 or _index >= list.size():
		return {}
	return list[_index] as Dictionary


## Picks the row under the cursor and enters placing mode.
func choose_selected() -> Dictionary:
	var row: Dictionary = selected_row()
	if row.is_empty():
		return {"ok": false, "error": "no building in this category"}
	return choose_type(str(row.get("type_id", "")))


## Picks a type by id (hotkey or direct call) and enters placing mode.
func choose_type(type_id: String) -> Dictionary:
	cancel_drag()
	if not BuildingTypesScript.is_placeable(type_id):
		last_error = "building type '%s' cannot be placed" % type_id
		return {"ok": false, "error": last_error}
	var row_category: String = BuildingTypesScript.category(type_id)
	if row_category != "":
		_category = row_category
	_state = STATE_PLACING
	_type_id = type_id
	_has_hover = false
	last_error = ""
	return {"ok": true, "type_id": type_id, "error": ""}


## Right-click during placement: back to the menu, type still known so the next
## click resumes where the player was.
func back_to_menu() -> void:
	cancel_drag()
	if _state == STATE_PLACING:
		_state = STATE_MENU
		_has_hover = false
		last_error = ""


## --- placing ---------------------------------------------------------------

func type_id() -> String:
	return _type_id


func has_hover() -> bool:
	return _has_hover


func origin() -> Vector2i:
	return _origin


func set_origin(tile: Vector2i) -> void:
	_origin = tile
	_has_hover = true


## Shift-drag builds rectangular floors or an axis-aligned line of walls.
## Keeping the normal click path unchanged preserves precision placement.
func supports_drag() -> bool:
	return placing() and _type_id in [BuildingTypesScript.TYPE_WOOD_FLOOR, BuildingTypesScript.TYPE_WOOD_WALL,
		BuildingTypesScript.TYPE_WOOD_ROOF, BuildingTypesScript.TYPE_THATCH_ROOF, BuildingTypesScript.TYPE_POWER_CONDUIT]


func dragging() -> bool:
	return _dragging


func mouse_batch_armed() -> bool:
	return _mouse_batch_armed


func disarm_mouse_batch() -> void:
	_mouse_batch_armed = false


func toggle_mouse_batch() -> bool:
	if not supports_drag() or _dragging:
		return false
	_mouse_batch_armed = not _mouse_batch_armed
	return true


func begin_drag(tile: Vector2i) -> bool:
	if not supports_drag():
		return false
	_mouse_batch_armed = false
	_dragging = true
	_drag_start = tile
	set_origin(tile)
	return true


func cancel_drag() -> void:
	_dragging = false
	_mouse_batch_armed = false


func drag_cells() -> Array:
	if not _dragging:
		return []
	# Clamp components before enumerating: a large camera pan never allocates
	# a huge rectangular preview or millions of blueprint records.
	var delta: Vector2i = _origin - _drag_start
	var out: Array = []
	if _type_id in [BuildingTypesScript.TYPE_WOOD_WALL, BuildingTypesScript.TYPE_POWER_CONDUIT]:
		var horizontal: bool = absi(delta.x) >= absi(delta.y)
		var length: int = mini(absi(delta.x if horizontal else delta.y), MAX_WALL_LINE - 1)
		var step := Vector2i(1 if delta.x >= 0 else -1, 0) if horizontal else Vector2i(0, 1 if delta.y >= 0 else -1)
		for i in range(length + 1):
			out.append(_drag_start + step * i)
	else:
		var end := _drag_start + Vector2i(clampi(delta.x, 1 - MAX_FLOOR_SIDE, MAX_FLOOR_SIDE - 1), clampi(delta.y, 1 - MAX_FLOOR_SIDE, MAX_FLOOR_SIDE - 1))
		for y in range(mini(_drag_start.y, end.y), maxi(_drag_start.y, end.y) + 1):
			for x in range(mini(_drag_start.x, end.x), maxi(_drag_start.x, end.x) + 1):
				out.append(Vector2i(x, y))
	return out


func finish_drag(tile: Vector2i) -> Dictionary:
	if not _dragging or not supports_drag() or _colony == null:
		cancel_drag()
		return {"placed": 0, "skipped": 0}
	set_origin(tile)
	var targets: Array = drag_cells()
	cancel_drag()
	var count := 0
	for target: Vector2i in targets:
		if not _can_preview_drag_tile(target):
			continue
		set_origin(target)
		var result: Dictionary = commit()
		if bool(result.get("ok", false)):
			count += 1
	set_origin(tile)
	if count > 0:
		last_single_blueprint_id = ""
	return {"placed": count, "skipped": targets.size() - count}


## Footprint cells of the current origin, in the fixed row-major order.
func cells() -> Array:
	if _type_id == "":
		return []
	return BuildingTypesScript.footprint_cells(_type_id, _origin)


## The registry and colony still own research gating. This only replaces their
## internal ids in player feedback and can name a locked prerequisite before
## the pointer reaches a tile. Do not replace an unrelated placement error.
func _research_prerequisite_hint(placement_error: String = "") -> String:
	if _colony == null or not _colony.has_method("is_unlocked"):
		return placement_error
	var tech_id := BuildingTypesScript.required_tech(_type_id)
	if tech_id.is_empty() or bool(_colony.call("is_unlocked", tech_id)):
		return placement_error
	var format := tr(RESEARCH_REQUIRED_MESSAGE)
	if not placement_error.is_empty() and placement_error != format % [_type_id, tech_id]:
		return placement_error
	return format % [PlayerTextScript.building_name(_type_id), PlayerTextScript.tech_name(tech_id)]


## What the preview needs, and what `commit()` will obey.
##
## `valid` is false whenever anything would refuse the click -- no session, no
## colony, an illegal overlap -- and `error` says which. A preview with no hover
## yet is reported as `valid=false` with a plain reason instead of pretending the
## cursor is at (0,0).
## Only new conduit batches constrain the route preview/commit to visible cells.
## Ordinary single placement and all existing building kinds keep their rules.
func _can_preview_drag_tile(tile: Vector2i) -> bool:
	return _type_id != BuildingTypesScript.TYPE_POWER_CONDUIT \
		or (_tile_is_visible.is_valid() and bool(_tile_is_visible.call(tile)))


func preview() -> Dictionary:
	var result: Dictionary = {
		"active": _state == STATE_PLACING,
		"type_id": _type_id,
		"origin": _origin,
		"cells": cells(),
		"footprint": BuildingTypesScript.footprint(_type_id) if _type_id != "" else Vector2i.ZERO,
		"valid": false,
		"error": "",
	}
	if _state != STATE_PLACING:
		result["error"] = tr("no building selected")
		return result
	if not _has_hover:
		var prerequisite := _research_prerequisite_hint()
		result["error"] = prerequisite if not prerequisite.is_empty() else tr("move the cursor to choose a spot")
		return result
	if _colony == null:
		result["error"] = tr("no colony loaded")
		return result
	if _dragging:
		var targets: Array = drag_cells()
		var explored: Array = targets.filter(_footprint_is_explored)
		var allowed: Array = []
		if explored.any(_uses_placement_memory):
			for tile: Vector2i in explored:
				if _can_preview_drag_tile(tile) and bool(_placement_preview(tile).get("ok", false)):
					allowed.append(tile)
		elif explored.is_empty():
			pass # No live placement query for an entirely unknown selection.
		elif _type_id == BuildingTypesScript.TYPE_WOOD_WALL and targets.size() > 1 \
				and _colony.has_method("preview_buildable_wall_tiles"):
			allowed = _colony.call("preview_buildable_wall_tiles", explored)
		elif BuildingTypesScript.is_roof(_type_id) and targets.size() > 1 \
				and _colony.has_method("preview_buildable_roof_tiles"):
			allowed = _colony.call("preview_buildable_roof_tiles", explored, _type_id)
		elif _type_id == BuildingTypesScript.TYPE_WOOD_FLOOR and targets.size() > 1 \
				and _colony.has_method("preview_buildable_floor_tiles"):
			allowed = _colony.call("preview_buildable_floor_tiles", explored)
		else:
			for tile: Vector2i in explored:
				if _can_preview_drag_tile(tile) \
						and bool(_colony.call("can_place", _type_id, tile).get("ok", false)):
					allowed.append(tile)
		result["cells"] = targets
		result["allowed_cells"] = allowed
		result["dragging"] = true
		result["valid"] = not allowed.is_empty()
		result["error"] = tr("Buildable tiles: %d / %d") % [allowed.size(), targets.size()]
		return result
	if not _footprint_is_explored(_origin):
		result["error"] = tr("Explore the entire building site first")
		return result
	var gate: Dictionary = _placement_preview(_origin)
	result["valid"] = bool(gate.get("ok", false))
	result["error"] = str(gate.get("error", ""))
	if not bool(result["valid"]):
		result["error"] = _research_prerequisite_hint(result["error"])
	return result


## Places the selected building at the current origin. MVP-02C industrial
## devices are temporary free prototypes and are completed immediately; all
## other types keep the regular blueprint/material/construction lifecycle.
##
## Refuses when the preview is invalid, and returns the same reason, so the HUD
## and the click path never disagree. On success the session stays in placing
## mode: chaining walls is the common case, and Esc / right-click ends it.
func commit() -> Dictionary:
	var view: Dictionary = preview()
	if not bool(view.get("valid", false)):
		last_error = str(view.get("error", "spot is not buildable"))
		return {"ok": false, "id": "", "error": last_error}
	var placed: Dictionary
	if _uses_placement_memory(_origin):
		placed = _colony.call("place_blueprint", _type_id, _origin, _remembered_terrain)
	else:
		placed = _colony.call(
			"place_building" if BuildingTypesScript.is_prototype_free(_type_id) else "place_blueprint",
			_type_id, _origin)
	last_error = str(placed.get("error", ""))
	if bool(placed.get("ok", false)):
		last_placed_id = str(placed.get("id", ""))
		return {"ok": true, "id": last_placed_id, "error": ""}
	return {"ok": false, "id": "", "error": last_error}


## A status for the HUD: what is selected, where, and why it cannot be built
## here. Only buildable drill previews include the optional ore-range hint.
func status_text() -> String:
	if _state == STATE_MENU:
		var row: Dictionary = selected_row()
		if row.is_empty():
			return tr("%s: (empty)") % category_label()
		return tr("%s > %s   [%s / ↑↓]  Tab: category  %s: close") % [
			category_label(), str(row.get("label", "")),
			PlayerTextScript._digit_range_hint(1, mini(rows().size(), 9)),
			PlayerTextScript._shortcut("open_architect", "B")]
	if _state != STATE_PLACING:
		return ""
	var view: Dictionary = preview()
	var head: String = tr("Placing %s at (%d,%d)") % [
		PlayerTextScript.building_name(str(view.get("type_id", ""))), _origin.x, _origin.y]
	if _dragging:
		var count := (view.get("allowed_cells", []) as Array).size()
		var bill := ArchitectMenuScript.batch_material_cost_text(_type_id, count)
		var batch_status := head + "   " + str(view.get("error", ""))
		if not bill.is_empty():
			batch_status += "\n%d × %s → %s" % [count, PlayerTextScript.building_name(_type_id), bill]
		return batch_status
	if supports_drag() and not mouse_batch_armed():
		head += "   " + tr("Shift+drag: batch build")
	if bool(view.get("valid", false)):
		if not mouse_batch_armed():
			head += "   " + tr("[LMB: place  RMB/Esc: back]")
		if _type_id == BuildingTypesScript.TYPE_DEEP_DRILLER:
			head += "\n" + _drill_range_hint()
		return head
	return head + "   " + tr("blocked: %s") % str(view.get("error", ""))


## The placement origin is also the drill's extraction origin. This bounded
## ledger query only considers deposits already revealed by a scanner.
## It is advice, not a placement condition.
func _drill_range_hint() -> String:
	if int(_colony.call("deposit_count")) == 0:
		return tr("No deposits discovered. Operate a scanner first.")
	var target: Dictionary = _colony.call("underground_target", _origin)
	if target.is_empty():
		return tr("No discovered ore in range. Try a deposit with ore left.")
	# Keep previously revealed range feedback, but only name the actual
	# selected tile while it and the preview origin are currently visible.
	if _tile_is_visible.is_valid() and bool(_tile_is_visible.call(_origin)) and bool(_tile_is_visible.call(target["tile"])):
		var item := ItemTypesScript.ore_item_id(int(target["ore_id"]))
		if not item.is_empty():
			return tr("Next ore: %s. Power and operate the drill.") % PlayerTextScript.item_name(item)
	return tr("Discovered ore in range. Power and operate the drill.")
